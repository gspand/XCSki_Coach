// XC Ski Coach data sync between the devices of one GIULIA account.
//
// Accounts belong to GIULIA (accounts.js): an installation token signs in to
// an account, and [authenticate] maps a request to that account's id. This
// service only keeps the XC data of each account:
//   snapshot  the whole archive as the app's backup file (gzip SQLite), the
//             starting point for a new device. `seq` says which change batches
//             it already contains; `epoch` changes only when a device replaced
//             the account data, which tells every other device to reload.
//   parts     a large snapshot comes in parts of a few MB (PUT /xc/sync/snapshot
//             with X-XC-Upload and X-XC-Part), each retried on its own; a commit
//             (POST /xc/sync/snapshot) joins them. Same path as the one-piece
//             upload, so the proxy's size and time limits for it apply.
//   batches   small, ordered change sets (gzip JSON lines). A device may only
//             append when it has applied everything before (base == head), so
//             the order on the server is the order every device applies.
// Files are encrypted at rest (blob_crypto.js) with the gateway's key.
import crypto from "node:crypto";
import fs from "node:fs";
import fsp from "node:fs/promises";
import path from "node:path";
import { pipeline } from "node:stream/promises";
import { Readable, Transform } from "node:stream";
import { DatabaseSync } from "node:sqlite";

import { decryptStream, encryptStream } from "./blob_crypto.js";

const MAX_SNAPSHOT = 8 * 1024 ** 3;
const MAX_BATCH = 64 * 1024 ** 2;
const BATCH_KEEP_S = 90 * 24 * 3600;
// Die Platte teilt sich das Gateway mit anderen Diensten: Uploads nur, wenn
// danach noch so viel frei bleibt, und je Konto höchstens so viele
// Änderungsdateien auf einmal.
const DISK_RESERVE = 10 * 1024 ** 3;
const MAX_ACCOUNT_BATCH_BYTES = 2 * 1024 ** 3;
const MAX_ACCOUNT_BATCHES = 20000;
const ACCOUNT_ID = /^[A-Za-z0-9_-]{1,64}$/;
const UPLOAD_ID = /^[0-9a-f]{32}$/;
const MAX_PART = 32 * 1024 ** 2;
const MAX_PARTS = 4096;
const PART_KEEP_S = 24 * 3600;

const now = () => Math.floor(Date.now() / 1000);

class HttpError extends Error {
  constructor(status, code, extra = {}) { super(code); this.status = status; this.code = code; this.extra = extra; }
}

function send(res, status, body, headers = {}) {
  if (body === undefined) { res.writeHead(status, headers); res.end(); return; }
  const text = JSON.stringify(body);
  res.writeHead(status, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...headers });
  res.end(text);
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

export class XcSyncService {
  /**
   * @param {{dataDir: string, key: Buffer,
   *   authenticate: (req: import("node:http").IncomingMessage) => (string|null|Promise<string|null>),
   *   clock?: () => number, diskReserve?: number}} options
   */
  constructor({ dataDir, key, authenticate, clock = now, diskReserve = DISK_RESERVE }) {
    if (!Buffer.isBuffer(key) || key.length !== 32) throw new Error("sync key must be 32 bytes");
    if (typeof authenticate !== "function") throw new Error("authenticate is required");
    this.key = key;
    this.authenticate = authenticate;
    this.clock = clock;
    this.diskReserve = diskReserve;
    this.files = path.join(dataDir, "xc-sync");
    fs.mkdirSync(this.files, { recursive: true, mode: 0o700 });
    const file = path.join(dataDir, "xc-sync.sqlite");
    this.db = new DatabaseSync(file);
    fs.chmodSync(file, 0o600);
    this.db.exec(`
      PRAGMA journal_mode=WAL;
      PRAGMA synchronous=FULL;
      CREATE TABLE IF NOT EXISTS xc_sync_head (
        account_id TEXT PRIMARY KEY,
        head_seq INTEGER NOT NULL DEFAULT 0, epoch INTEGER NOT NULL DEFAULT 0,
        generation INTEGER NOT NULL DEFAULT 0, snap_seq INTEGER, snap_schema INTEGER,
        snap_bytes INTEGER, snap_sha256 TEXT, snap_device TEXT, snap_s INTEGER
      );
      CREATE TABLE IF NOT EXISTS xc_sync_part (
        account_id TEXT NOT NULL, upload_id TEXT NOT NULL, part INTEGER NOT NULL,
        bytes INTEGER NOT NULL, sha256 TEXT NOT NULL, created_s INTEGER NOT NULL,
        PRIMARY KEY (account_id, upload_id, part)
      );
      CREATE TABLE IF NOT EXISTS xc_sync_batch (
        account_id TEXT NOT NULL,
        seq INTEGER NOT NULL, schema INTEGER NOT NULL, bytes INTEGER NOT NULL,
        sha256 TEXT NOT NULL, device TEXT NOT NULL, created_s INTEGER NOT NULL,
        PRIMARY KEY (account_id, seq)
      );
    `);
    // Reste abgebrochener Uploads (Absturz, Neustart) wegräumen.
    for (const account of fs.readdirSync(this.files)) {
      const dir = path.join(this.files, account);
      let names = [];
      try { names = fs.readdirSync(dir); } catch { continue; }
      for (const name of names) if (name.endsWith(".partial")) fs.rmSync(path.join(dir, name), { force: true });
    }
  }

  close() { this.db.close(); }

  partFile(accountId, uploadId, part) { return path.join(this.dir(accountId), `part-${uploadId}-${part}.xce`); }

  /** Teile, die seit [PART_KEEP_S] liegen, gehören zu aufgegebenen Uploads. */
  async dropStaleParts(accountId) {
    const old = this.db.prepare("SELECT upload_id, part FROM xc_sync_part WHERE account_id=? AND created_s<?")
      .all(accountId, this.clock() - PART_KEEP_S);
    for (const r of old) {
      this.db.prepare("DELETE FROM xc_sync_part WHERE account_id=? AND upload_id=? AND part=?").run(accountId, r.upload_id, r.part);
      await fsp.rm(this.partFile(accountId, r.upload_id, r.part), { force: true });
    }
  }

  async dropUpload(accountId, uploadId) {
    const parts = this.db.prepare("SELECT part FROM xc_sync_part WHERE account_id=? AND upload_id=?").all(accountId, uploadId);
    this.db.prepare("DELETE FROM xc_sync_part WHERE account_id=? AND upload_id=?").run(accountId, uploadId);
    for (const { part } of parts) await fsp.rm(this.partFile(accountId, uploadId, part), { force: true });
  }

  /** Ein Teil eines großen Schnappschusses. Gleicher Teil nochmals (nach
   * einem Abbruch wiederholt) ersetzt den vorigen. */
  async putPart(accountId, req) {
    const uploadId = String(req.headers["x-xc-upload"] || "");
    const part = Number(req.headers["x-xc-part"]);
    const want = String(req.headers["x-xc-sha256"] || "");
    if (!UPLOAD_ID.test(uploadId) || !Number.isInteger(part) || part < 0 || part >= MAX_PARTS || !/^[0-9a-f]{64}$/.test(want)) {
      throw new HttpError(400, "invalid_headers");
    }
    await this.dropStaleParts(accountId);
    const used = this.db.prepare("SELECT COALESCE(SUM(bytes),0) AS b FROM xc_sync_part WHERE account_id=?").get(accountId);
    if (used.b >= MAX_SNAPSHOT) throw new HttpError(413, "too_large");
    const target = this.partFile(accountId, uploadId, part);
    const up = await this.store(req, target, MAX_PART);
    if (up.sha256 !== want) { await fsp.rm(up.partial, { force: true }); throw new HttpError(422, "checksum_mismatch"); }
    try {
      this.tx(() => {
        this.db.prepare("INSERT OR REPLACE INTO xc_sync_part VALUES (?,?,?,?,?,?)")
          .run(accountId, uploadId, part, up.bytes, up.sha256, this.clock());
        fs.renameSync(up.partial, target);
      });
    } catch (e) { await fsp.rm(up.partial, { force: true }); throw e; }
    return { part, bytes: up.bytes };
  }

  /** Fügt die Teile 0..n-1 zum Schnappschuss zusammen (wie ein PUT in einem Stück). */
  async commitParts(accountId, req) {
    const uploadId = String(req.headers["x-xc-upload"] || "");
    const count = Number(req.headers["x-xc-parts"]);
    if (!UPLOAD_ID.test(uploadId) || !Number.isInteger(count) || count < 1 || count > MAX_PARTS) {
      throw new HttpError(400, "invalid_headers");
    }
    const rows = this.db.prepare("SELECT part, bytes FROM xc_sync_part WHERE account_id=? AND upload_id=? ORDER BY part")
      .all(accountId, uploadId);
    const parts = rows.map((r) => r.part);
    if (parts.length !== count || parts.some((p, i) => p !== i)) {
      throw new HttpError(409, "parts_missing", { parts });
    }
    const self = this;
    async function* joined() {
      for (let i = 0; i < count; i++) {
        const plain = fs.createReadStream(self.partFile(accountId, uploadId, i)).pipe(decryptStream(self.key));
        for await (const chunk of plain) yield chunk;
      }
    }
    const body = Readable.from(joined());
    body.headers = { ...req.headers, "content-length": String(rows.reduce((n, r) => n + r.bytes, 0)) };
    req.resume();
    const result = await this.putSnapshot(accountId, body);
    await this.dropUpload(accountId, uploadId);
    return result;
  }

  /** 507, wenn nach [incoming] Bytes weniger als die Reserve frei bliebe. */
  async ensureSpace(incoming) {
    const st = await fsp.statfs(this.files);
    if (Number(st.bavail) * Number(st.bsize) - incoming < this.diskReserve) {
      throw new HttpError(507, "insufficient_storage");
    }
  }

  tx(fn) {
    this.db.exec("BEGIN IMMEDIATE");
    try { const r = fn(); this.db.exec("COMMIT"); return r; }
    catch (e) { this.db.exec("ROLLBACK"); throw e; }
  }

  /** Removes everything synced for [accountId]; call it when GIULIA deletes the account. */
  async removeAccount(accountId) {
    if (!ACCOUNT_ID.test(String(accountId))) return;
    this.tx(() => {
      this.db.prepare("DELETE FROM xc_sync_batch WHERE account_id=?").run(accountId);
      this.db.prepare("DELETE FROM xc_sync_head WHERE account_id=?").run(accountId);
      this.db.prepare("DELETE FROM xc_sync_part WHERE account_id=?").run(accountId);
    });
    await fsp.rm(this.dir(accountId), { recursive: true, force: true });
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
    const declared = Number(req.headers["content-length"]);
    // Ohne Längenangabe (gestreamt) gilt nur die Reserve.
    await this.ensureSpace(Number.isInteger(declared) && declared >= 0 ? Math.min(declared, limit) : 0);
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

  async putSnapshot(accountId, req) {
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
    const before = this.head(accountId);
    if (!replace && before.generation && covers !== before.head_seq) {
      throw new HttpError(409, "stale", { head_seq: before.head_seq });
    }
    const target = path.join(this.dir(accountId), "snapshot.xce");
    const up = await this.store(req, target, MAX_SNAPSHOT);
    if (want && up.sha256 !== want) { await fsp.rm(up.partial, { force: true }); throw new HttpError(422, "checksum_mismatch"); }
    let result;
    let dropped = [];
    try {
      result = this.tx(() => {
        const h = this.head(accountId);
        if (!replace && h.generation && covers !== h.head_seq) throw new HttpError(409, "stale", { head_seq: h.head_seq });
        // Ein anderes Gerät hat inzwischen einen Schnappschuss abgelegt.
        if (!replace && h.generation !== before.generation) throw new HttpError(409, "stale", { head_seq: h.head_seq });
        // A replace makes this snapshot the whole truth: earlier batches no
        // longer apply on top of it, and every other device reloads.
        const epoch = replace || !h.generation ? h.epoch + 1 : h.epoch;
        const seq = replace || !h.generation ? h.head_seq : covers;
        if (replace) {
          dropped = this.db.prepare("SELECT seq FROM xc_sync_batch WHERE account_id=?").all(accountId).map((r) => r.seq);
          this.db.prepare("DELETE FROM xc_sync_batch WHERE account_id=?").run(accountId);
        }
        this.db.prepare(`UPDATE xc_sync_head SET epoch=?, generation=generation+1, snap_seq=?, snap_schema=?,
          snap_bytes=?, snap_sha256=?, snap_device=?, snap_s=? WHERE account_id=?`)
          .run(epoch, seq, schema, up.bytes, up.sha256, device, this.clock(), accountId);
        fs.renameSync(up.partial, target);
        return { epoch, generation: h.generation + 1, seq, sha256: up.sha256, bytes: up.bytes };
      });
    } catch (e) { await fsp.rm(up.partial, { force: true }); throw e; }
    for (const seq of dropped) await fsp.rm(path.join(this.dir(accountId), `batch-${seq}.xce`), { force: true });
    this.prune(accountId);
    return result;
  }

  async postBatch(accountId, req) {
    const base = Number(req.headers["x-xc-base-seq"]);
    const epoch = Number(req.headers["x-xc-epoch"]);
    const schema = Number(req.headers["x-xc-schema"]);
    const want = String(req.headers["x-xc-sha256"] || "");
    const device = String(req.headers["x-xc-device"] || "Gerät").slice(0, 80);
    if (!Number.isInteger(base) || !Number.isInteger(epoch) || !Number.isInteger(schema) || !/^[0-9a-f]{64}$/.test(want)) {
      throw new HttpError(400, "invalid_headers");
    }
    const h = this.head(accountId);
    if (!h.generation) throw new HttpError(409, "no_snapshot");
    if (epoch !== h.epoch) throw new HttpError(409, "epoch_changed", { epoch: h.epoch });
    if (base !== h.head_seq) throw new HttpError(409, "stale", { head_seq: h.head_seq });
    const used = this.db.prepare("SELECT COUNT(*) AS n, COALESCE(SUM(bytes),0) AS b FROM xc_sync_batch WHERE account_id=?").get(accountId);
    if (used.n >= MAX_ACCOUNT_BATCHES || used.b >= MAX_ACCOUNT_BATCH_BYTES) {
      // Ein neuer Schnappschuss fasst die Änderungen zusammen und räumt auf.
      throw new HttpError(413, "quota_exceeded");
    }
    const seq = h.head_seq + 1;
    const target = path.join(this.dir(accountId), `batch-${seq}.xce`);
    const up = await this.store(req, target, MAX_BATCH);
    if (up.sha256 !== want) { await fsp.rm(up.partial, { force: true }); throw new HttpError(422, "checksum_mismatch"); }
    try {
      this.tx(() => {
        const now = this.head(accountId);
        if (now.epoch !== epoch) throw new HttpError(409, "epoch_changed", { epoch: now.epoch });
        if (now.head_seq !== base) throw new HttpError(409, "stale", { head_seq: now.head_seq });
        this.db.prepare("INSERT INTO xc_sync_batch VALUES (?,?,?,?,?,?,?)")
          .run(accountId, seq, schema, up.bytes, up.sha256, device, this.clock());
        this.db.prepare("UPDATE xc_sync_head SET head_seq=? WHERE account_id=?").run(seq, accountId);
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

  async download(accountId, res, kind, seq) {
    let file, meta;
    if (kind === "snapshot") {
      const h = this.head(accountId);
      if (!h.generation) throw new HttpError(404, "no_snapshot");
      file = path.join(this.dir(accountId), "snapshot.xce");
      meta = { "X-XC-Sha256": h.snap_sha256, "X-XC-Generation": String(h.generation), "X-XC-Seq": String(h.snap_seq),
        "X-XC-Epoch": String(h.epoch), "X-XC-Schema": String(h.snap_schema), "X-XC-Bytes": String(h.snap_bytes) };
    } else {
      const b = this.db.prepare("SELECT * FROM xc_sync_batch WHERE account_id=? AND seq=?").get(accountId, seq);
      if (!b) throw new HttpError(404, "no_batch");
      file = path.join(this.dir(accountId), `batch-${seq}.xce`);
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

  /** Handles /xc/sync/*. Returns false for other paths. */
  async handle(req, res, apiPath) {
    if (apiPath !== "/xc/sync" && !apiPath.startsWith("/xc/sync/")) return false;
    try {
      const accountId = await this.authenticate(req);
      if (!accountId || !ACCOUNT_ID.test(String(accountId))) throw new HttpError(401, "not_signed_in");
      const m = req.method;
      if (m === "GET" && apiPath === "/xc/sync/state") return send(res, 200, this.state(accountId)), true;
      if (m === "PUT" && apiPath === "/xc/sync/snapshot" && req.headers["x-xc-upload"]) return send(res, 200, await this.putPart(accountId, req)), true;
      if (m === "POST" && apiPath === "/xc/sync/snapshot" && req.headers["x-xc-upload"]) return send(res, 200, await this.commitParts(accountId, req)), true;
      if (m === "PUT" && apiPath === "/xc/sync/snapshot") return send(res, 200, await this.putSnapshot(accountId, req)), true;
      if (m === "GET" && apiPath === "/xc/sync/snapshot") return await this.download(accountId, res, "snapshot"), true;
      if (m === "POST" && apiPath === "/xc/sync/batches") return send(res, 200, await this.postBatch(accountId, req)), true;
      const b = /^\/xc\/sync\/batches\/(\d{1,12})$/.exec(apiPath);
      if (m === "GET" && b) return await this.download(accountId, res, "batch", Number(b[1])), true;
      throw new HttpError(404, "not_found");
    } catch (e) {
      if (res.headersSent) { res.destroy(e); return true; }
      if (e instanceof HttpError) send(res, e.status, { error: e.code, ...e.extra });
      else if (Number.isInteger(e?.status) && typeof e?.code === "string") send(res, e.status, { error: e.code });
      else { console.error("xc sync error"); send(res, 500, { error: "internal" }); }
      req.resume();
      return true;
    }
  }
}
