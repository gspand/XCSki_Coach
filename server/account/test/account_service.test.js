import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

import { AccountService } from "../src/account_service.js";
import { decryptStream, encryptStream } from "../src/blob_crypto.js";

const key = crypto.randomBytes(32);
const sha = b => crypto.createHash("sha256").update(b).digest("hex");

async function start() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "xc-account-"));
  const service = new AccountService({ dataDir: dir, key });
  const server = http.createServer(async (req, res) => {
    const p = new URL(req.url, "http://x").pathname.replace(/^\/giulia\/api/, "");
    if (!(await service.handle(req, res, p))) { res.writeHead(404); res.end(); }
  });
  await new Promise(r => server.listen(0, "127.0.0.1", r));
  const base = `http://127.0.0.1:${server.address().port}/giulia/api`;
  const call = async (method, p, { token, json, body, headers = {} } = {}) => {
    const h = { ...headers };
    if (token) h.Authorization = `Bearer ${token}`;
    if (json) h["Content-Type"] = "application/json";
    const res = await fetch(base + p, { method, headers: h, body: json ? JSON.stringify(json) : body, duplex: "half" });
    const buf = Buffer.from(await res.arrayBuffer());
    let data = null;
    try { data = JSON.parse(buf.toString()); } catch { data = buf; }
    return { status: res.status, data, headers: res.headers };
  };
  const stop = async () => { await new Promise(r => server.close(r)); service.close(); fs.rmSync(dir, { recursive: true, force: true }); };
  return { service, call, stop, dir };
}

test("blob crypto round trip, tamper and truncation fail", async () => {
  const plain = crypto.randomBytes(2.5 * 1024 * 1024);
  const enc = [];
  await pipeline(Readable.from([plain.subarray(0, 100), plain.subarray(100)]), encryptStream(key), async function* (s) { for await (const c of s) enc.push(c); });
  const sealed = Buffer.concat(enc);
  assert.ok(!sealed.includes(plain.subarray(0, 64)));
  const dec = async b => { const out = []; await pipeline(Readable.from([b]), decryptStream(key), async function* (s) { for await (const c of s) out.push(c); }); return Buffer.concat(out); };
  assert.deepEqual(await dec(sealed), plain);
  await assert.rejects(dec(sealed.subarray(0, sealed.length - 40)));
  const bad = Buffer.from(sealed); bad[100] ^= 1;
  await assert.rejects(dec(bad));
  const empty = [];
  await pipeline(Readable.from([]), encryptStream(key), async function* (s) { for await (const c of s) empty.push(c); });
  assert.equal((await dec(Buffer.concat(empty))).length, 0);
});

test("register, login, wrong password, one account for both apps", async () => {
  const s = await start();
  try {
    const r = await s.call("POST", "/account/register", { json: { email: " Jan@Example.com ", password: "geheim123", product: "xc", device: "Mac" } });
    assert.equal(r.status, 201);
    assert.equal(r.data.account.email, "jan@example.com");
    assert.equal((await s.call("POST", "/account/register", { json: { email: "jan@example.com", password: "anders1234" } })).status, 409);
    assert.equal((await s.call("POST", "/account/register", { json: { email: "x@y.at", password: "kurz" } })).status, 400);
    assert.equal((await s.call("POST", "/account/login", { json: { email: "jan@example.com", password: "falsch!!" } })).status, 401);
    assert.equal((await s.call("POST", "/account/login", { json: { email: "nobody@example.com", password: "geheim123" } })).status, 401);
    const g = await s.call("POST", "/account/login", { json: { email: "JAN@example.com", password: "geheim123", product: "giulia", device: "iPad" } });
    assert.equal(g.status, 200);
    assert.equal(g.data.account.id, r.data.account.id);
    assert.equal((await s.call("GET", "/account", { token: g.data.token })).data.account.email, "jan@example.com");
    assert.equal((await s.call("GET", "/account", { token: "xa_" + "A".repeat(43) })).status, 401);
    // Only hashes are stored.
    const stored = s.service.db.prepare("SELECT token_hash FROM device_session").all().map(x => x.token_hash);
    assert.ok(!stored.includes(g.data.token));
    assert.ok(!s.service.db.prepare("SELECT password FROM account").get().password.includes("geheim123"));
    assert.equal((await s.call("POST", "/account/logout", { token: g.data.token })).status, 204);
    assert.equal((await s.call("GET", "/account", { token: g.data.token })).status, 401);
    assert.equal((await s.call("GET", "/account", { token: r.data.token })).status, 200);
  } finally { await s.stop(); }
});

test("login is throttled after ten attempts", async () => {
  const s = await start();
  try {
    await s.call("POST", "/account/register", { json: { email: "a@b.at", password: "geheim123" } });
    for (let i = 0; i < 10; i++) await s.call("POST", "/account/login", { json: { email: "a@b.at", password: "falsch!!" } });
    assert.equal((await s.call("POST", "/account/login", { json: { email: "a@b.at", password: "geheim123" } })).status, 429);
  } finally { await s.stop(); }
});

test("snapshot, ordered batches, stale and epoch guards, replace, isolation, delete", async () => {
  const s = await start();
  try {
    const mac = (await s.call("POST", "/account/register", { json: { email: "jan@example.com", password: "geheim123", device: "Mac" } })).data.token;
    const other = (await s.call("POST", "/account/register", { json: { email: "eve@example.com", password: "geheim123" } })).data.token;
    let st = (await s.call("GET", "/xc/sync/state", { token: mac })).data;
    assert.equal(st.snapshot, null);
    const batch = (token, base, epoch, body, extra = {}) => s.call("POST", "/xc/sync/batches", { token, body,
      headers: { "x-xc-base-seq": String(base), "x-xc-epoch": String(epoch), "x-xc-schema": "40", "x-xc-sha256": sha(body), ...extra } });
    assert.equal((await batch(mac, 0, 0, Buffer.from("x"))).status, 409);

    const snap = crypto.randomBytes(3 * 1024 * 1024 + 7);
    const put = (token, body, covers, extra = {}) => s.call("PUT", "/xc/sync/snapshot", { token, body,
      headers: { "x-xc-covers-seq": String(covers), "x-xc-schema": "40", "x-xc-sha256": sha(body), "x-xc-device": "Mac", ...extra } });
    assert.equal((await put(mac, snap, 0, { "x-xc-sha256": sha("no") })).status, 422);
    const first = await put(mac, snap, 0);
    assert.equal(first.status, 200);
    assert.deepEqual(first.data, { epoch: 1, generation: 1, seq: 0, sha256: sha(snap), bytes: snap.length });
    // Encrypted at rest.
    const onDisk = fs.readFileSync(path.join(s.dir, "xc-sync", s.service.db.prepare("SELECT id FROM account WHERE email='jan@example.com'").get().id, "snapshot.xce"));
    assert.ok(!onDisk.includes(snap.subarray(1000, 1064)));

    const iphone = (await s.call("POST", "/account/login", { json: { email: "jan@example.com", password: "geheim123", device: "iPhone" } })).data.token;
    const down = await s.call("GET", "/xc/sync/snapshot", { token: iphone });
    assert.equal(down.status, 200);
    assert.deepEqual(down.data, snap);
    assert.equal(down.headers.get("x-xc-sha256"), sha(snap));

    const b1 = Buffer.from("eins");
    assert.equal((await batch(iphone, 0, 1, b1)).data.seq, 1);
    assert.equal((await batch(mac, 0, 1, Buffer.from("zwei"))).status, 409);
    assert.equal((await batch(mac, 1, 1, Buffer.from("zwei"))).data.seq, 2);
    assert.deepEqual((await s.call("GET", "/xc/sync/batches/1", { token: mac })).data, b1);
    st = (await s.call("GET", "/xc/sync/state", { token: iphone })).data;
    assert.equal(st.head_seq, 2);
    assert.deepEqual(st.batches.map(b => b.seq), [1, 2]);

    // Other accounts see nothing of Jan's.
    assert.equal((await s.call("GET", "/xc/sync/state", { token: other })).data.snapshot, null);
    assert.equal((await s.call("GET", "/xc/sync/batches/1", { token: other })).status, 404);

    // Compaction must cover the head, a replace always wins and bumps the epoch.
    assert.equal((await put(mac, snap, 1)).status, 409);
    const compact = await put(mac, snap, 2);
    assert.equal(compact.data.generation, 2);
    assert.equal(compact.data.seq, 2);
    // Streamed upload without a hash header: the server reports its hash.
    const replaced = await put(iphone, Buffer.from("neu"), 0, { "x-xc-replace": "1", "x-xc-sha256": "" });
    assert.deepEqual(replaced.data, { epoch: 2, generation: 3, seq: 2, sha256: sha("neu"), bytes: 3 });
    st = (await s.call("GET", "/xc/sync/state", { token: mac })).data;
    assert.equal(st.batches.length, 0);
    assert.equal((await batch(mac, 2, 1, Buffer.from("alt"))).data.error, "epoch_changed");
    assert.equal((await batch(mac, 2, 2, Buffer.from("drei"))).data.seq, 3);

    assert.equal((await s.call("POST", "/account/delete", { token: mac, json: { password: "falsch!!" } })).status, 401);
    assert.equal((await s.call("POST", "/account/delete", { token: mac, json: { password: "geheim123" } })).status, 204);
    assert.equal((await s.call("GET", "/xc/sync/state", { token: iphone })).status, 401);
    assert.equal((await s.call("POST", "/account/login", { json: { email: "jan@example.com", password: "geheim123" } })).status, 401);
    assert.equal(fs.readdirSync(path.join(s.dir, "xc-sync")).length, 0);
  } finally { await s.stop(); }
});

test("password change signs out the other devices", async () => {
  const s = await start();
  try {
    const a = (await s.call("POST", "/account/register", { json: { email: "a@b.at", password: "geheim123" } })).data.token;
    const b = (await s.call("POST", "/account/login", { json: { email: "a@b.at", password: "geheim123" } })).data.token;
    assert.equal((await s.call("POST", "/account/password", { token: a, json: { password: "geheim123", new_password: "neuesPasswort" } })).status, 204);
    assert.equal((await s.call("GET", "/account", { token: a })).status, 200);
    assert.equal((await s.call("GET", "/account", { token: b })).status, 401);
    assert.equal((await s.call("POST", "/account/login", { json: { email: "a@b.at", password: "neuesPasswort" } })).status, 200);
  } finally { await s.stop(); }
});
