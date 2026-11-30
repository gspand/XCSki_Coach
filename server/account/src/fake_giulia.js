// A small stand-in for the GIULIA gateway, for tests only. It speaks the
// same contract as server/giulia (POST /install, /account/*, the account's
// trainings) and mounts XcSyncService the way the gateway does.
import crypto from "node:crypto";
import http from "node:http";

import { XcSyncService } from "./xc_sync_service.js";

const sha = v => crypto.createHash("sha256").update(v).digest("hex");

function send(res, status, body, headers = {}) {
  res.writeHead(status, { "Content-Type": "application/json", ...headers });
  res.end(JSON.stringify(body));
}

async function json(req) {
  const parts = [];
  for await (const c of req) parts.push(c);
  return JSON.parse(Buffer.concat(parts).toString() || "{}");
}

export function fakeGiulia({ dataDir, key }) {
  const installations = new Map(); // id -> {secretHash, user}
  const users = new Map(); // id -> {id, email, password, trainings: []}
  const byEmail = new Map();
  const installationOf = req => {
    const m = /^Bearer (gi_[A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)$/.exec(req.headers.authorization || "");
    const inst = m && installations.get(m[1]);
    return inst && inst.secretHash === sha(m[2]) ? { id: m[1], ...inst } : null;
  };
  const userOf = req => {
    const inst = installationOf(req);
    return inst?.user ? users.get(inst.user) ?? null : null;
  };
  const sync = new XcSyncService({ dataDir, key, diskReserve: 0, authenticate: req => userOf(req)?.id ?? null });
  const pub = u => ({ id: u.id, email: u.email, display_name: null, has_password: true, providers: [] });

  const fake = {
    sync,
    users,
    /** Seeds a training as if a GIULIA installation of [email] had uploaded it. */
    addTraining(email, { sessionId, gzip }) {
      const u = byEmail.get(email.toLowerCase());
      const upload = "s_" + sessionId.replace(/[^A-Za-z0-9_-]/g, "_");
      u.trainings.push({ installation_id: "gi_giuliaipad", upload_id: upload, session_id: sessionId,
        started_at_utc_us: 0, ended_at_utc_us: 0, strokes: 0, bytes: gzip.length, sha256: sha(gzip), gzip });
    },
    async handle(req, res) {
      const p = new URL(req.url, "http://x").pathname.replace(/^\/giulia\/api/, "");
      if (await sync.handle(req, res, p)) return;
      if (req.method === "POST" && p === "/install") {
        const id = "gi_" + crypto.randomBytes(18).toString("base64url");
        const secret = crypto.randomBytes(32).toString("base64url");
        installations.set(id, { secretHash: sha(secret), user: null });
        return send(res, 201, { installation_id: id, token: `${id}.${secret}` });
      }
      if (!p.startsWith("/account/")) return send(res, 404, { error: "not_found" });
      const inst = installationOf(req);
      if (!inst) return send(res, 401, { error: "invalid_installation" });
      const link = id => { installations.get(inst.id).user = id; };
      if (req.method === "POST" && p === "/account/register") {
        const b = await json(req);
        const email = String(b.email || "").trim().toLowerCase();
        if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return send(res, 422, { error: "invalid_email" });
        if (String(b.password || "").length < 8) return send(res, 422, { error: "password_too_short" });
        if (byEmail.has(email)) return send(res, 409, { error: "email_taken" });
        const u = { id: "gu_" + crypto.randomBytes(12).toString("base64url"), email, password: b.password, trainings: [] };
        users.set(u.id, u); byEmail.set(email, u); link(u.id);
        return send(res, 201, { user: pub(u) });
      }
      if (req.method === "POST" && p === "/account/login") {
        const b = await json(req);
        const u = byEmail.get(String(b.email || "").trim().toLowerCase());
        if (!u || u.password !== b.password) return send(res, 401, { error: "invalid_credentials" });
        link(u.id);
        return send(res, 200, { user: pub(u) });
      }
      if (req.method === "POST" && p === "/account/logout") {
        const was = !!inst.user; link(null);
        return send(res, 200, { signed_out: was });
      }
      const u = inst.user ? users.get(inst.user) : null;
      if (!u) return send(res, 401, { error: "not_signed_in" });
      if (req.method === "GET" && p === "/account/me") return send(res, 200, { user: pub(u) });
      if (req.method === "POST" && p === "/account/delete") {
        const b = await json(req);
        if (b.password !== u.password) return send(res, 401, { error: "invalid_credentials" });
        users.delete(u.id); byEmail.delete(u.email);
        let n = 0;
        for (const i of installations.values()) if (i.user === u.id) { i.user = null; n++; }
        await sync.removeAccount(u.id);
        return send(res, 200, { deleted: true, unlinked_installations: n });
      }
      if (req.method === "GET" && p === "/account/trainings") {
        return send(res, 200, { trainings: u.trainings.map(({ gzip, ...t }) => t) });
      }
      const d = /^\/account\/trainings\/([^/]+)\/([^/]+)\/data$/.exec(p);
      if (req.method === "GET" && d) {
        const t = u.trainings.find(t => t.installation_id === d[1] && t.upload_id === d[2]);
        if (!t) return send(res, 404, { error: "not_found" });
        res.writeHead(200, { "Content-Type": "application/gzip" });
        return res.end(t.gzip);
      }
      return send(res, 404, { error: "not_found" });
    },
  };
  return fake;
}

export function serveFake({ dataDir, key, port = 0 }) {
  const fake = fakeGiulia({ dataDir, key });
  const server = http.createServer((req, res) => fake.handle(req, res).catch(e => {
    console.error(e); if (!res.headersSent) send(res, 500, { error: "internal" });
  }));
  return new Promise(r => server.listen(port, "127.0.0.1", () => r({ fake, server })));
}
