// One tiny key/value interface with two backends.
//
// * Upstash Redis (Vercel KV) over its REST API, used as soon as
//   UPSTASH_REDIS_REST_URL and UPSTASH_REDIS_REST_TOKEN are present. This is
//   what a real deployment needs: serverless functions are short lived, so
//   anything kept in the process disappears between invocations.
// * An in-process map otherwise, so `vercel dev`, `node --test` and a single
//   warm instance all behave the same way without provisioning anything.
//
// Values are always JSON documents. TTLs are used for presence only; accounts
// and their undelivered mail are durable.

const memory = new Map();

function redisUrl() {
  return String(process.env.UPSTASH_REDIS_REST_URL || "").replace(/\/+$/, "");
}

function redisToken() {
  return String(process.env.UPSTASH_REDIS_REST_TOKEN || "");
}

export function backendName() {
  return redisUrl() && redisToken() ? "redis" : "memory";
}

async function redis(command) {
  const response = await fetch(redisUrl(), {
    method: "POST",
    headers: {
      authorization: `Bearer ${redisToken()}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(command),
  });
  if (!response.ok) {
    throw new Error(`redis ${command[0]} failed with ${response.status}`);
  }
  const body = await response.json();
  if (body && body.error) throw new Error(`redis ${command[0]}: ${body.error}`);
  return body ? body.result : null;
}

function alive(entry, now) {
  return entry.expiresAt === 0 || entry.expiresAt > now;
}

export async function kvGet(key) {
  if (backendName() === "redis") {
    const raw = await redis(["GET", key]);
    if (raw === null || raw === undefined) return null;
    try {
      return JSON.parse(raw);
    } catch {
      return null;
    }
  }
  const entry = memory.get(key);
  if (!entry) return null;
  if (!alive(entry, Date.now())) {
    memory.delete(key);
    return null;
  }
  return entry.value;
}

export async function kvSet(key, value, ttlSeconds = 0) {
  const encoded = JSON.stringify(value);
  if (backendName() === "redis") {
    if (ttlSeconds > 0) await redis(["SET", key, encoded, "EX", String(Math.round(ttlSeconds))]);
    else await redis(["SET", key, encoded]);
    return;
  }
  memory.set(key, {
    value,
    expiresAt: ttlSeconds > 0 ? Date.now() + Math.round(ttlSeconds) * 1000 : 0,
  });
}

export async function kvDel(key) {
  if (backendName() === "redis") {
    await redis(["DEL", key]);
    return;
  }
  memory.delete(key);
}

/// Test helper: drop everything the in-process backend holds.
export function kvReset() {
  memory.clear();
}
