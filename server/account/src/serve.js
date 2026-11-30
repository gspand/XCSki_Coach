// Local test server: `XC_ACCOUNT_KEY=<64 hex> node src/serve.js [dataDir] [port]`.
// In production the GIULIA gateway mounts AccountService under /giulia/api.
import http from "node:http";
import { AccountService } from "./account_service.js";

const key = Buffer.from(process.env.XC_ACCOUNT_KEY || "", "hex");
const service = new AccountService({ dataDir: process.argv[2] || "./data", key });
const port = Number(process.argv[3] || 8787);
http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://local");
  const apiPath = url.pathname.replace(/^\/giulia\/api/, "");
  if (!(await service.handle(req, res, apiPath))) { res.writeHead(404); res.end(); }
}).listen(port, "127.0.0.1", () => console.log(`account service on http://127.0.0.1:${port}/giulia/api`));
