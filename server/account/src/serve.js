// Local test gateway: `XC_ACCOUNT_KEY=<64 hex> node src/serve.js [dataDir] [port]`.
// It speaks the GIULIA contract (install, account, trainings) and mounts
// XcSyncService. Seed a training with
// `POST /test/training?email=…&session=…` and the gzip package as body.
import fs from "node:fs";
import { serveFake } from "./fake_giulia.js";

const key = Buffer.from(process.env.XC_ACCOUNT_KEY || "", "hex");
const dataDir = process.argv[2] || "./data";
fs.mkdirSync(dataDir, { recursive: true });
const { fake, server } = await serveFake({ dataDir, key, port: Number(process.argv[3] || 8787) });
const handle = fake.handle;
server.removeAllListeners("request");
server.on("request", async (req, res) => {
  const url = new URL(req.url, "http://x");
  if (req.method === "POST" && url.pathname === "/test/training") {
    const parts = [];
    for await (const c of req) parts.push(c);
    fake.addTraining(url.searchParams.get("email"), { sessionId: url.searchParams.get("session"), gzip: Buffer.concat(parts) });
    res.writeHead(204); return res.end();
  }
  handle(req, res).catch(e => { console.error(e); res.writeHead(500); res.end(); });
});
console.log(`giulia fake on http://127.0.0.1:${server.address().port}/giulia/api`);
