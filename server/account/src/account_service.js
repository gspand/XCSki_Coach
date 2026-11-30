// One account for GIULIA and XC Ski Coach, plus the XC Ski Coach data sync.
//
// Accounts: e-mail and password (scrypt). A sign-in returns a bearer token for
// that one device; the server keeps only its SHA-256. Deleting the account
// removes the account, every device session and all synced data.
//
// XC sync, per account:
//   snapshot  the whole archive as the app's backup file (gzip SQLite), the
//             starting point for a new device. `seq` says which change batches
//             it already contains; `epoch` changes only when a device replaced
//             the account data, which tells every other device to reload.
//   batches   small, ordered change sets (gzip JSON lines). A device may only
//             append when it has applied everything before (base == head), so
//             the order on the server is the order every device applies.
// Files are encrypted at rest (blob_crypto.js) with the gateway's key.
import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { pipeline } from "node:stream/promises";
import { Transform } from "node:stream";
import { DatabaseSync } from "node:sqlite";

import { decryptStream, encryptStream } from "./blob_crypto.js";

const SCRYPT = { N: 1 << 15, r: 8, p: 1, maxmem: 96 * 1024 * 1024 };
const SESSION_IDLE_S = 180 * 24 * 3600;
const MAX_SNAPSHOT = 8 * 1024 ** 3;
const MAX_BATCH = 64 * 1024 ** 2;
const BATCH_KEEP_S = 90 * 24 * 3600;
const EMAIL = /^[^\s@]{1,64}@[^\s@]{1,255}\.[^\s@]{2,}$/;

const sha256 = v => crypto.createHash("sha256").update(v).digest("hex");
const now = () => Math.floor(Date.now() / 1000);

function scrypt(password, salt) {
  return new Promise((resolve, reject) =>
    crypto.scrypt(password, salt, 32, SCRYPT, (e, k) => (e ? reject(e) : resolve(k))));
}

export async function hashPassword(password) {
  const salt = crypto.randomBytes(16);
  const key = await scrypt(password, salt);
  return `scrypt$${SCRYPT.N}$${SCRYPT.r}$${SCRYPT.p}$${salt.toString("base64url")}$${key.toString("base64url")}`;
}

export async function verifyPassword(password, stored) {
  const [kind, n, r, p, salt, hash] = String(stored).split("$");
  if (kind !== "scrypt" || +n !== SCRYPT.N || +r !== SCRYPT.r || +p !== SCRYPT.p) return false;
  const key = await scrypt(password, Buffer.from(salt, "base64url"));
  const want = Buffer.from(hash, "base64url");
  return want.length === key.length && crypto.timingSafeEqual(want, key);
}

class HttpError extends Error {
  constructor(status, code, extra = {}) { super(code); this.status = status; this.code = code; this.extra = extra; }
}

function send(res, status, body, headers = {}) {
  if (body === undefined) { res.writeHead(status, headers); res.end(); return; }
  const text = JSON.stringify(body);
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...headers });
  res.end(text);
}

async function readJson(req, limit = 16 * 1024) {
  let size = 0;
  const parts = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw new HttpError(413, "too_large");
    parts.push(chunk);
  }
  try {
    const value = JSON.parse(Buffer.concat(parts).toString("utf8") || "{}");
    if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error();
    return value;
  } catch { throw new HttpError(400, "invalid_json"); }
}

/** Counts bytes and hashes the plaintext while it streams through. */
function meter(limit) {
  const hash = crypto.createHash("sha256");
  const t = new Transform({
    transform(chunk, _e, done) {
      t.bytes += chunk.length;
      if (t.bytes > limit) return done(new HttpError(413, "too_large"));
      hash.update(chunk);
      done(null, chunk);
    },
  });
  t.bytes = 0;
  t.digest = () => hash.digest("hex");
  return t;
}

/** Behind nginx the socket is loopback; nginx sets X-Real-IP. */
function clientIp(req) {
  const socket = req.socket?.remoteAddress || "";
  const loopback = socket === "127.0.0.1" || socket === "::1" || socket === "::ffff:127.0.0.1";
  return loopback && req.headers["x-real-ip"] ? String(req.headers["x-real-ip"]) : socket;
}

export class AccountService {
  /** @param {{dataDir: string, key: Buffer, clock?: () => number}} options */
  constructor({ dataDir, key, clock = now }) {
    if (!Buffer.isBuffer(key) || key.length !== 32) throw new Error("account key must be 32 bytes");
    this.key = key;
    this.clock = clock;
    this.files = path.join(dataDir, "xc-sync");
    fs.mkdirSync(this.files, { recursive: true, mode: 0o700 });
    const file = path.join(dataDir, "accounts.sqlite");
    this.db = new DatabaseSync(file);
    if (fs.existsSync(file)) fs.chmodSync(file, 0o600);
    this.db.exec(`
      PRAGMA journal_mode=WAL;
      PRAGMA foreign_keys=ON;
      PRAGMA synchronous=FULL;
      CREATE TABLE IF NOT EXISTS account (
        id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, password TEXT NOT NULL,
        created_s INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS device_session (
        token_hash TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
        product TEXT NOT NULL, device TEXT NOT NULL,
        created_s INTEGER NOT NULL, last_s INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS xc_sync_head (
        account_id TEXT PRIMARY KEY REFERENCES account(id) ON DELETE CASCADE,
        head_seq INTEGER NOT NULL DEFAULT 0, epoch INTEGER NOT NULL DEFAULT 0,
        generation INTEGER NOT NULL DEFAULT 0, snap_seq INTEGER, snap_schema INTEGER,
        snap_bytes INTEGER, snap_sha256 TEXT, snap_device TEXT, snap_s INTEGER
      );
      CREATE TABLE IF NOT EXISTS xc_sync_batch (
        account_id TEXT NOT NULL REFERENCES account(id) ON DELETE CASCADE,
        seq INTEGER NOT NULL, schema INTEGER NOT NULL, bytes INTEGER NOT NULL,
        sha256 TEXT NOT NULL, device TEXT NOT NULL, created_s INTEGER NOT NULL,
        PRIMARY KEY (account_id, seq)
      );
    `);
    this.attempts = new Map();
  }

  close() { this.db.close(); }

  tx(fn) {
    this.db.exec("BEGIN IMMEDIATE");
    try { const r = fn(); this.db.exec("COMMIT"); return r; }
    catch (e) { this.db.exec("ROLLBACK"); throw e; }
  }

  // ------------------------------------------------------------ accounts

  throttle(key) {
    const t = this.clock();
    const list = (this.attempts.get(key) || []).filter(s => s > t - 900);
    if (list.length >= 10) throw new HttpError(429, "too_many_attempts", { retry_after_s: 900 });
    list.push(t);
    this.attempts.set(key, list);
    if (this.attempts.size > 10000) this.attempts.clear();
  }

  issue(accountId, product, device) {
    const token = "xa_" + crypto.randomBytes(32).toString("base64url");
    const t = this.clock();
    this.db.prepare("INSERT INTO device_session VALUES (?,?,?,?,?,?)")
      .run(sha256(token), accountId, product, device, t, t);
    return token;
  }

  static credentials(body) {
    const email = String(body.email || "").trim().toLowerCase();
    const password = String(body.password || "");
    const product = /^(xc|giulia)$/.test(body.product) ? body.product : "xc";
    const device = String(body.device || "Gerät").slice(0, 80);
    if (!EMAIL.test(email) || email.length > 254) throw new HttpError(400, "invalid_email");
    if (password.length < 8 || password.length > 256) throw new HttpError(400, "weak_password");
    return { email, password, product, device };
  }

  async register(body, ip) {
    const c = AccountService.credentials(body);
    this.throttle(`register:${ip}`);
    const hash = await hashPassword(c.password);
    const id = crypto.randomUUID();
    try {
      this.db.prepare("INSERT INTO account VALUES (?,?,?,?)").run(id, c.email, hash, this.clock());
    } catch (e) {
      if (String(e.message).includes("UNIQUE")) throw new HttpError(409, "email_taken");
      throw e;
    }
    return { token: this.issue(id, c.product, c.device), account: { id, email: c.email } };
  }

  async login(body, ip) {
    const c = { ...AccountService.credentials({ ...body, password: "x".repeat(8) }), password: String(body.password || "") };
    this.throttle(`login:${c.email}`);
    this.throttle(`ip:${ip}`);
    const row = this.db.prepare("SELECT id, email, password FROM account WHERE email=?").get(c.email);
    // Hash anyway so a missing account takes as long as a wrong password.
    const ok = row ? await verifyPassword(c.password, row.password)
      : (await hashPassword(c.password || "timing"), false);
    if (!ok) throw new HttpError(401, "invalid_credentials");
    return { token: this.issue(row.id, c.product, c.device), account: { id: row.id, email: row.email } };
  }

  /** The account behind a bearer token, or a 401. */
  authenticate(req) {
    const m = /^Bearer (xa_[A-Za-z0-9_-]{43})$/.exec(req.headers.authorization || "");
    if (!m) throw new HttpError(401, "unauthorized");
    const hash = sha256(m[1]);
    const t = this.clock();
    const row = this.db.prepare(`SELECT a.id, a.email, s.last_s FROM device_session s
      JOIN account a ON a.id = s.account_id WHERE s.token_hash=?`).get(hash);
    if (!row || row.last_s < t - SESSION_IDLE_S) {
      if (row) this.db.prepare("DELETE FROM device_session WHERE token_hash=?").run(hash);
      throw new HttpError(401, "unauthorized");
    }
    if (row.last_s < t - 3600) this.db.prepare("UPDATE device_session SET last_s=? WHERE token_hash=?").run(t, hash);
    return { id: row.id, email: row.email, tokenHash: hash };
  }

  async changePassword(account, body) {
    const row = this.db.prepare("SELECT password FROM account WHERE id=?").get(account.id);
    if (!(await verifyPassword(String(body.password || ""), row.password))) throw new HttpError(401, "invalid_credentials");
    const next = String(body.new_password || "");
    if (next.length < 8 || next.length > 256) throw new HttpError(400, "weak_password");
    const hash = await hashPassword(next);
    this.tx(() => {
      this.db.prepare("UPDATE account SET password=? WHERE id=?").run(hash, account.id);
      this.db.prepare("DELETE FROM device_session WHERE account_id=? AND token_hash<>?").run(account.id, account.tokenHash);
    });
  }

  async deleteAccount(account, body) {
    const row = this.db.prepare("SELECT password FROM account WHERE id=?").get(account.id);
    if (!(await verifyPassword(String(body.password || ""), row.password))) throw new HttpError(401, "invalid_credentials");
    this.db.prepare("DELETE FROM account WHERE id=?").run(account.id);
    await fsp.rm(this.dir(account.id), { recursive: true, force: true });
  }

  // ------------------------------------------------------------ xc sync

  dir(accountId) { return path.join(this.files, accountId); }

  head(accountId) {
    this.db.prepare("INSERT OR IGNORE INTO xc_sync_head(account_id) VALUES (?)").run(accountId);
    return this.db.prepare("SELECT * FROM xc_sync_head WHERE account_id=?").get(accountId);
  }

  state(accountId) {
    const h = this.head(accountId);
    const batches = this.db.prepare(`SELECT seq, schema, bytes, sha256, device, created_s
      FROM xc_sync_batch WHERE account_id=? ORDER BY seq`).all(accountId);
    return {
      head_seq: h.head_seq,
      epoch: h.epoch,
      snapshot: h.generation ? {
        generation: h.generation, seq: h.snap_seq, schema: h.snap_schema, bytes: h.snap_bytes,
        sha256: h.snap_sha256, device: h.snap_device, created_s: h.snap_s,
      } : null,
      oldest_seq: batches.length ? batches[0].seq : h.head_seq + 1,
      batches,
    };
  }

  /** Streams [req] (plaintext) into an encrypted file; returns size and hash. */
  async store(req, file, limit) {
    await fsp.mkdir(path.dirname(file), { recursive: true, mode: 0o700 });
    const partial = `${file}.${crypto.randomBytes(6).toString("hex")}.partial`;
    const m = meter(limit);
    try {
      await pipeline(req, m, encryptStream(this.key), fs.createWriteStream(partial, { mode: 0o600 }));
      const fh = await fsp.open(partial, "r");
      try { await fh.sync(); } finally { await fh.close(); }
      return { partial, bytes: m.bytes, sha256: m.digest() };
    } catch (e) {
      await fsp.rm(partial, { force: true });
      throw e;
    }
  }

  async putSnapshot(account, req) {
    const covers = Number(req.headers["x-xc-covers-seq"]);
    const schema = Number(req.headers["x-xc-schema"]);
    const replace = req.headers["x-xc-replace"] === "1";
    const want = String(req.headers["x-xc-sha256"] || "");
    const device = String(req.headers["x-xc-device"] || "Gerät").slice(0, 80);
    // The hash is optional for a streamed upload (the app compresses while
    // it sends); the response carries the server's hash for the app to check.
    if (!Number.isInteger(covers) || covers < 0 || !Number.isInteger(schema) || schema < 1 || (want && !/^[0-9a-f]{64}$/.test(want))) {
      throw new HttpError(400, "invalid_headers");
    }
    const before = this.head(account.id);
    if (!replace && before.generation && covers !== before.head_seq) {
      throw new HttpError(409, "stale", { head_seq: before.head_seq });
    }
    const target = path.join(this.dir(account.id), "snapshot.xce");
    const up = await this.store(req, target, MAX_SNAPSHOT);
    if (want && up.sha256 !== want) { await fsp.rm(up.partial, { force: true }); throw new HttpError(422, "checksum_mismatch"); }
    let result;
    try {
      result = this.tx(() => {
        const h = this.head(account.id);
        if (!replace && h.generation && covers !== h.head_seq) throw new HttpError(409, "stale", { head_seq: h.head_seq });
        // A replace makes this snapshot the whole truth: earlier batches no
        // longer apply on top of it, and every other device reloads.
        const epoch = replace || !h.generation ? h.epoch + 1 : h.epoch;
        const seq = replace || !h.generation ? h.head_seq : covers;
        if (replace) this.db.prepare("DELETE FROM xc_sync_batch WHERE account_id=?").run(account.id);
        this.db.prepare(`UPDATE xc_sync_head SET epoch=?, generation=generation+1, snap_seq=?, snap_schema=?,
          snap_bytes=?, snap_sha256=?, snap_device=?, snap_s=? WHERE account_id=?`)
          .run(epoch, seq, schema, up.bytes, up.sha256, device, this.clock(), account.id);
        fs.renameSync(up.partial, target);
        return { epoch, generation: h.generation + 1, seq, sha256: up.sha256, bytes: up.bytes };
      });
    } catch (e) { await fsp.rm(up.partial, { force: true }); throw e; }
    this.prune(account.id);
    return result;
  }

  async postBatch(account, req) {
    const base = Number(req.headers["x-xc-base-seq"]);
    const epoch = Number(req.headers["x-xc-epoch"]);
    const schema = Number(req.headers["x-xc-schema"]);
    const want = String(req.headers["x-xc-sha256"] || "");
    const device = String(req.headers["x-xc-device"] || "Gerät").slice(0, 80);
    if (!Number.isInteger(base) || !Number.isInteger(epoch) || !Number.isInteger(schema) || !/^[0-9a-f]{64}$/.test(want)) {
      throw new HttpError(400, "invalid_headers");
    }
    const h = this.head(account.id);
    if (!h.generation) throw new HttpError(409, "no_snapshot");
    if (epoch !== h.epoch) throw new HttpError(409, "epoch_changed", { epoch: h.epoch });
    if (base !== h.head_seq) throw new HttpError(409, "stale", { head_seq: h.head_seq });
    const seq = h.head_seq + 1;
    const target = path.join(this.dir(account.id), `batch-${seq}.xce`);
    const up = await this.store(req, target, MAX_BATCH);
    if (up.sha256 !== want) { await fsp.rm(up.partial, { force: true }); throw new HttpError(422, "checksum_mismatch"); }
    try {
      this.tx(() => {
        const now = this.head(account.id);
        if (now.epoch !== epoch) throw new HttpError(409, "epoch_changed", { epoch: now.epoch });
        if (now.head_seq !== base) throw new HttpError(409, "stale", { head_seq: now.head_seq });
        this.db.prepare("INSERT INTO xc_sync_batch VALUES (?,?,?,?,?,?,?)")
          .run(account.id, seq, schema, up.bytes, up.sha256, device, this.clock());
        this.db.prepare("UPDATE xc_sync_head SET head_seq=? WHERE account_id=?").run(seq, account.id);
        fs.renameSync(up.partial, target);
      });
    } catch (e) { await fsp.rm(up.partial, { force: true }); throw e; }
    return { seq };
  }

  /** Drops batches the snapshot already contains once they are old enough
   * that every device that still has a cursor before them will reload. */
  prune(accountId) {
    const h = this.head(accountId);
    if (!h.generation) return;
    const old = this.db.prepare(`SELECT seq FROM xc_sync_batch WHERE account_id=? AND seq<=? AND created_s<?`)
      .all(accountId, h.snap_seq, this.clock() - BATCH_KEEP_S);
    for (const { seq } of old) {
      this.db.prepare("DELETE FROM xc_sync_batch WHERE account_id=? AND seq=?").run(accountId, seq);
      fs.rmSync(path.join(this.dir(accountId), `batch-${seq}.xce`), { force: true });
    }
  }

  async download(account, res, kind, seq) {
    let file, meta;
    if (kind === "snapshot") {
      const h = this.head(account.id);
      if (!h.generation) throw new HttpError(404, "no_snapshot");
      file = path.join(this.dir(account.id), "snapshot.xce");
      meta = { "X-XC-Sha256": h.snap_sha256, "X-XC-Generation": String(h.generation), "X-XC-Seq": String(h.snap_seq),
        "X-XC-Epoch": String(h.epoch), "X-XC-Schema": String(h.snap_schema), "X-XC-Bytes": String(h.snap_bytes) };
    } else {
      const b = this.db.prepare("SELECT * FROM xc_sync_batch WHERE account_id=? AND seq=?").get(account.id, seq);
      if (!b) throw new HttpError(404, "no_batch");
      file = path.join(this.dir(account.id), `batch-${seq}.xce`);
      meta = { "X-XC-Sha256": b.sha256, "X-XC-Schema": String(b.schema), "X-XC-Bytes": String(b.bytes), "X-XC-Device": encodeURIComponent(b.device) };
    }
    // Opened before the headers go out: a snapshot replaced meanwhile keeps
    // streaming from the open file; the client checks the hash.
    const stream = fs.createReadStream(file);
    await new Promise((resolve, reject) => { stream.once("open", resolve); stream.once("error", reject); });
    res.writeHead(200, { "Content-Type": "application/octet-stream", "Cache-Control": "no-store", ...meta });
    await pipeline(stream, decryptStream(this.key), res);
  }

  // ------------------------------------------------------------ http

  /** Handles /account/* and /xc/sync/*. Returns false for other paths. */
  async handle(req, res, apiPath, ip = clientIp(req)) {
    if (!apiPath.startsWith("/account") && !apiPath.startsWith("/xc/sync")) return false;
    try {
      const m = req.method;
      if (m === "POST" && apiPath === "/account/register") return send(res, 201, await this.register(await readJson(req), ip)), true;
      if (m === "POST" && apiPath === "/account/login") return send(res, 200, await this.login(await readJson(req), ip)), true;
      const account = this.authenticate(req);
      if (m === "GET" && apiPath === "/account") return send(res, 200, { account: { id: account.id, email: account.email } }), true;
      if (m === "POST" && apiPath === "/account/logout") {
        this.db.prepare("DELETE FROM device_session WHERE token_hash=?").run(account.tokenHash);
        return send(res, 204), true;
      }
      if (m === "POST" && apiPath === "/account/password") return await this.changePassword(account, await readJson(req)), send(res, 204), true;
      if (m === "POST" && apiPath === "/account/delete") return await this.deleteAccount(account, await readJson(req)), send(res, 204), true;
      if (m === "GET" && apiPath === "/xc/sync/state") return send(res, 200, this.state(account.id)), true;
      if (m === "PUT" && apiPath === "/xc/sync/snapshot") return send(res, 200, await this.putSnapshot(account, req)), true;
      if (m === "GET" && apiPath === "/xc/sync/snapshot") return await this.download(account, res, "snapshot"), true;
      if (m === "POST" && apiPath === "/xc/sync/batches") return send(res, 200, await this.postBatch(account, req)), true;
      const b = /^\/xc\/sync\/batches\/(\d{1,12})$/.exec(apiPath);
      if (m === "GET" && b) return await this.download(account, res, "batch", Number(b[1])), true;
      throw new HttpError(404, "not_found");
    } catch (e) {
      if (res.headersSent) { res.destroy(e); return true; }
      if (e instanceof HttpError) send(res, e.status, { error: e.code, ...e.extra });
      else { console.error("account service error"); send(res, 500, { error: "internal" }); }
      req.resume();
      return true;
    }
  }
}
