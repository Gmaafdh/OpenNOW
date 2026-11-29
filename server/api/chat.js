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

// A storage backend that stops answering must not eat the whole invocation:
// past the deadline the caller gets a plain chat_store error instead of a
// severed connection, which on the client reads as "server unreachable".
const DEADLINE_MS = Number(process.env.OPENNOW_CHAT_DEADLINE_MS || 12000);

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

  let timer;
  const deadline = new Promise((_, reject) => {
    timer = setTimeout(() => {
      reject(new Error(`the chat storage did not answer in ${DEADLINE_MS} ms`));
    }, DEADLINE_MS);
  });
  let result;
  try {
    result = await Promise.race([handle(body), deadline]);
  } catch (error) {
    const message = String((error && error.message) || error);
    result = { status: 504, body: { ok: false, error: { code: "chat_store", message } } };
  } finally {
    clearTimeout(timer);
  }
  return res.status(result.status).json(result.body);
}
