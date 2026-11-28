// Vercel serverless entry point: POST a JSON body with an `action`, or GET for
// a health check. Every response is JSON and carries CORS headers so a browser
// client can use the same relay the desktop app uses.

import { handle } from "../lib/handlers.js";

const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "content-type, authorization",
  "access-control-allow-methods": "POST, GET, OPTIONS",
  "access-control-max-age": "86400",
};

export default async function handler(req, res) {
  for (const [header, value] of Object.entries(CORS)) res.setHeader(header, value);
  if (req.method === "OPTIONS") return res.status(204).end();

  let body = req.body;
  if (typeof body === "string") {
    try {
      body = JSON.parse(body);
    } catch {
      body = {};
    }
  }
  if (!body || typeof body !== "object") body = {};
  if (req.method === "GET") body = { action: String((req.query && req.query.action) || "ping") };

  const result = await handle(body);
  return res.status(result.status).json(result.body);
}
