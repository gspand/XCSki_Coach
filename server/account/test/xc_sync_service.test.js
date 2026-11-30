import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";

import { decryptStream, encryptStream } from "../src/blob_crypto.js";
import { serveFake } from "../src/fake_giulia.js";

const key = crypto.randomBytes(32);
const sha = b => crypto.createHash("sha256").update(b).digest("hex");

async function start() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "xc-sync-"));
  const { fake, server } = await serveFake({ dataDir: dir, key });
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
  /** A new installation signed in to [email] (registered on first use). */
  const device = async (email, password = "geheim123") => {
    const token = (await call("POST", "/install")).data.token;
    const r = await call("POST", "/account/login", { token, json: { email, password } });
    if (r.status === 401) await call("POST", "/account/register", { token, json: { email, password } });
    return token;
  };
  const stop = async () => { await new Promise(r => server.close(r)); fake.sync.close(); fs.rmSync(dir, { recursive: true, force: true }); };
  return { fake, call, device, stop, dir };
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

test("sync needs a signed-in GIULIA installation", async () => {
  const s = await start();
  try {
    assert.equal((await s.call("GET", "/xc/sync/state")).status, 401);
    const token = (await s.call("POST", "/install")).data.token;
    assert.equal((await s.call("GET", "/xc/sync/state", { token })).status, 401);
    await s.call("POST", "/account/register", { token, json: { email: "a@b.at", password: "geheim123" } });
    assert.equal((await s.call("GET", "/xc/sync/state", { token })).status, 200);
    await s.call("POST", "/account/logout", { token });
    assert.equal((await s.call("GET", "/xc/sync/state", { token })).status, 401);
    assert.equal((await s.call("GET", "/xc/sync/elsewhere", { token })).status, 401);
  } finally { await s.stop(); }
});

test("snapshot, ordered batches, stale and epoch guards, replace, isolation, delete", async () => {
  const s = await start();
  try {
    const mac = await s.device("jan@example.com");
    const other = await s.device("eve@example.com");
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
    const jan = [...s.fake.users.values()].find(u => u.email === "jan@example.com").id;
    const onDisk = fs.readFileSync(path.join(s.dir, "xc-sync", jan, "snapshot.xce"));
    assert.ok(!onDisk.includes(snap.subarray(1000, 1064)));

    const iphone = await s.device("jan@example.com");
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

    // Deleting the GIULIA account removes the synced data through the hook.
    assert.equal((await s.call("POST", "/account/delete", { token: mac, json: { password: "geheim123" } })).status, 200);
    assert.equal((await s.call("GET", "/xc/sync/state", { token: iphone })).status, 401);
    assert.deepEqual(fs.readdirSync(path.join(s.dir, "xc-sync")), []);
    assert.equal(s.fake.sync.db.prepare("SELECT COUNT(*) n FROM xc_sync_batch").get().n, 0);
  } finally { await s.stop(); }
});

test("snapshot in parts: retried part, missing part, commit, cleanup", async () => {
  const s = await start();
  try {
    const mac = await s.device("jan@example.com");
    const other = await s.device("eve@example.com");
    const whole = crypto.randomBytes(5 * 1024 * 1024 + 3);
    const parts = [whole.subarray(0, 2 * 1024 * 1024), whole.subarray(2 * 1024 * 1024, 4 * 1024 * 1024), whole.subarray(4 * 1024 * 1024)];
    const id = crypto.randomBytes(16).toString("hex");
    const part = (token, n, body, extra = {}) => s.call("PUT", "/xc/sync/snapshot", { token, body,
      headers: { "x-xc-upload": id, "x-xc-part": String(n), "x-xc-sha256": sha(body), ...extra } });
    const commit = (token, n, extra = {}) => s.call("POST", "/xc/sync/snapshot", { token,
      headers: { "x-xc-upload": id, "x-xc-parts": String(n), "x-xc-covers-seq": "0", "x-xc-schema": "100040", "x-xc-device": "Mac", ...extra } });

    assert.equal((await part(mac, 0, parts[0], { "x-xc-sha256": sha("x") })).status, 422);
    assert.deepEqual((await part(mac, 0, parts[0])).data, { part: 0, bytes: parts[0].length });
    // Wiederholt (Antwort ging verloren): ersetzt, nicht doppelt.
    assert.equal((await part(mac, 0, parts[0])).status, 200);
    assert.equal((await part(mac, 2, parts[2])).status, 200);
    const gap = await commit(mac, 3);
    assert.equal(gap.status, 409);
    assert.deepEqual(gap.data, { error: "parts_missing", parts: [0, 2] });
    // Ein anderes Konto sieht die Teile nicht.
    assert.equal((await commit(other, 3)).status, 409);
    assert.equal((await part(mac, 1, parts[1])).status, 200);
    const done = await commit(mac, 3);
    assert.equal(done.status, 200);
    assert.equal(done.data.sha256, sha(whole));
    assert.equal(done.data.bytes, whole.length);
    const down = await s.call("GET", "/xc/sync/snapshot", { token: mac });
    assert.deepEqual(down.data, whole);
    assert.equal(down.headers.get("x-xc-schema"), "100040");
    const jan = [...s.fake.users.values()].find(u => u.email === "jan@example.com").id;
    assert.deepEqual(fs.readdirSync(path.join(s.dir, "xc-sync", jan)), ["snapshot.xce"]);
    assert.equal(s.fake.sync.db.prepare("SELECT COUNT(*) n FROM xc_sync_part").get().n, 0);
    // Ohne Teile-Header bleibt der alte Weg unverändert.
    assert.equal((await s.call("PUT", "/xc/sync/snapshot", { token: mac, body: Buffer.from("x") })).status, 400);
  } finally { await s.stop(); }
});
