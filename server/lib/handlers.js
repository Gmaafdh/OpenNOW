// The whole relay: accounts, friend requests, presence and undelivered mail.
//
// Storage is one document per account plus one presence key per account with a
// short TTL, which keeps a serverless invocation to a couple of round trips:
//
//   opennow:chat:acct:<id>  {id, name, token, friends[], pending[], inbox[]}
//   opennow:chat:pres:<id>  {status, kind, title, queuePosition, tsMs}  (45s)
//   opennow:chat:index      {entries:[{n, d, i}]}   search index by name
//
// Message history is NOT kept here. The inbox only holds mail nobody has
// collected yet; both clients keep their own transcript on their own PC and
// acknowledge what they pulled, which is what removes it from the relay.

import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";
import { backendName, kvDel, kvGet, kvSet } from "./store.js";

const ACCOUNT = (id) => `opennow:chat:acct:${id}`;
const PRESENCE = (id) => `opennow:chat:pres:${id}`;
const INDEX = "opennow:chat:index";

const PRESENCE_TTL_SECONDS = 45;
const INBOX_CAP = 200;
const FRIENDS_CAP = 400;
const PENDING_CAP = 100;
const INDEX_CAP = 4000;
const SEARCH_LIMIT = 20;
const MAX_TEXT_CHARS = 2000;
const MAX_NAME_CHARS = 48;
const PRESENCE_JOIN_CAP = 200;

export class ChatError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const ok = (extra) => ({ status: 200, body: { ok: true, ...extra } });
const fail = (status, code, message) => ({ status, body: { ok: false, error: { code, message } } });

function randomId() {
  return randomBytes(12).toString("hex");
}

function secret() {
  return String(process.env.OPENNOW_CHAT_SECRET || "");
}

function issueToken(accountId) {
  if (secret()) return createHmac("sha256", secret()).update(accountId).digest("hex");
  return randomBytes(24).toString("hex");
}

function tokenMatches(account, provided) {
  const expected = Buffer.from(String(account.token || ""));
  const actual = Buffer.from(String(provided || ""));
  if (expected.length === 0 || expected.length !== actual.length) return false;
  return timingSafeEqual(expected, actual);
}

export function cleanName(value) {
  return String(value || "")
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, MAX_NAME_CHARS);
}

export function cleanText(value) {
  return String(value || "")
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, MAX_TEXT_CHARS);
}

function blankAccount(id, name) {
  return { id, name, token: issueToken(id), createdAtMs: Date.now(), friends: [], pending: [], inbox: [] };
}

function rows(value) {
  return Array.isArray(value) ? value : [];
}

function hasRow(list, id) {
  return rows(list).some((row) => row && String(row.id) === String(id));
}

function dropRow(list, id) {
  return rows(list).filter((row) => row && String(row.id) !== String(id));
}

async function presenceOf(id) {
  const presence = await kvGet(PRESENCE(id));
  if (!presence) return { online: false, kind: "offline", title: "", queuePosition: 0, tsMs: 0 };
  return {
    online: true,
    kind: String(presence.kind || "idle"),
    title: String(presence.title || ""),
    queuePosition: Number(presence.queuePosition || 0),
    tsMs: Number(presence.tsMs || 0),
  };
}

async function withPresence(list) {
  const capped = rows(list).slice(0, PRESENCE_JOIN_CAP);
  const joined = await Promise.all(
    capped.map(async (row) => ({ ...row, presence: await presenceOf(row.id) })),
  );
  return joined;
}

async function authorize(body) {
  const id = String((body && body.accountId) || "");
  if (!id) throw new ChatError(401, "chat_unregistered", "Register this install first");
  const account = await kvGet(ACCOUNT(id));
  if (!account) throw new ChatError(404, "chat_unknown_account", "That OpenNOW account is unknown here");
  if (!tokenMatches(account, body && body.token)) {
    throw new ChatError(403, "chat_forbidden", "That account belongs to another install");
  }
  account.friends = rows(account.friends);
  account.pending = rows(account.pending);
  account.inbox = rows(account.inbox);
  return account;
}

async function indexAccount(account) {
  const index = (await kvGet(INDEX)) || { entries: [] };
  const entries = rows(index.entries).filter((entry) => entry && String(entry.i) !== String(account.id));
  entries.push({ n: account.name.toLowerCase(), d: account.name, i: account.id });
  if (entries.length > INDEX_CAP) entries.splice(0, entries.length - INDEX_CAP);
  await kvSet(INDEX, { entries });
}

async function register(body) {
  const name = cleanName(body.name);
  if (!name) throw new ChatError(400, "chat_bad_name", "A display name is required");
  const requestedId = String(body.accountId || "");
  let account = null;
  if (requestedId) {
    account = await kvGet(ACCOUNT(requestedId));
    if (account && !tokenMatches(account, body.token)) {
      throw new ChatError(403, "chat_forbidden", "That account belongs to another install");
    }
  }
  if (!account) {
    account = blankAccount(requestedId || randomId(), name);
  } else if (account.name !== name) {
    account.name = name;
  }
  await kvSet(ACCOUNT(account.id), account);
  await indexAccount(account);
  return ok({ accountId: account.id, token: account.token, name: account.name, store: backendName() });
}

async function search(body) {
  const account = await authorize(body);
  const query = cleanName(body.query).toLowerCase();
  if (query.length < 2) throw new ChatError(400, "chat_query_short", "Type at least two letters of a name");
  const index = (await kvGet(INDEX)) || { entries: [] };
  const skip = new Set([String(account.id)]);
  for (const row of [...account.friends, ...account.pending]) skip.add(String(row.id));
  const matches = rows(index.entries)
    .filter((entry) => entry && String(entry.n || "").includes(query) && !skip.has(String(entry.i)))
    .slice(0, SEARCH_LIMIT);
  const results = await Promise.all(
    matches.map(async (entry) => ({
      id: String(entry.i),
      name: String(entry.d || entry.n || "OpenNOW player"),
      presence: await presenceOf(entry.i),
    })),
  );
  return ok({ query, results });
}

async function becomeFriends(first, second) {
  const stamp = Date.now();
  for (const [mine, theirs] of [
    [first, second],
    [second, first],
  ]) {
    mine.pending = dropRow(mine.pending, theirs.id);
    if (!hasRow(mine.friends, theirs.id)) {
      mine.friends.push({ id: theirs.id, name: theirs.name, addedMs: stamp });
      if (mine.friends.length > FRIENDS_CAP) mine.friends.splice(0, mine.friends.length - FRIENDS_CAP);
    }
    await kvSet(ACCOUNT(mine.id), mine);
  }
}

async function request(body) {
  const account = await authorize(body);
  const peerId = String(body.peerId || "");
  if (!peerId) throw new ChatError(400, "chat_bad_peer", "Pick an account to add");
  if (peerId === account.id) throw new ChatError(400, "chat_self", "You cannot add yourself");
  const peer = await kvGet(ACCOUNT(peerId));
  if (!peer) throw new ChatError(404, "chat_unknown_account", "That OpenNOW account is unknown here");
  peer.friends = rows(peer.friends);
  peer.pending = rows(peer.pending);
  if (hasRow(account.friends, peerId)) return ok({ state: "friends", peerId });
  // They already asked us, so both sides meant it: skip the queue.
  if (hasRow(account.pending, peerId) && rows(account.pending).some((row) => row.id === peerId && row.dir === "incoming")) {
    await becomeFriends(account, peer);
    return ok({ state: "friends", peerId });
  }
  if (!hasRow(account.pending, peerId)) {
    account.pending.push({ id: peerId, name: peer.name, dir: "outgoing", tsMs: Date.now() });
    if (account.pending.length > PENDING_CAP) account.pending.splice(0, account.pending.length - PENDING_CAP);
    await kvSet(ACCOUNT(account.id), account);
  }
  if (!hasRow(peer.pending, account.id)) {
    peer.pending.push({ id: account.id, name: account.name, dir: "incoming", tsMs: Date.now() });
    if (peer.pending.length > PENDING_CAP) peer.pending.splice(0, peer.pending.length - PENDING_CAP);
    await kvSet(ACCOUNT(peer.id), peer);
  }
  return ok({ state: "pending", peerId });
}

async function respond(body) {
  const account = await authorize(body);
  const peerId = String(body.peerId || "");
  const entry = account.pending.find((row) => String(row.id) === peerId);
  if (!entry) throw new ChatError(404, "chat_no_request", "That friend request is gone");
  account.pending = dropRow(account.pending, peerId);
  if (body.accept !== true) {
    await kvSet(ACCOUNT(account.id), account);
    return ok({ state: "declined", peerId });
  }
  const peer = await kvGet(ACCOUNT(peerId));
  if (!peer) {
    await kvSet(ACCOUNT(account.id), account);
    throw new ChatError(404, "chat_unknown_account", "That OpenNOW account is unknown here");
  }
  peer.friends = rows(peer.friends);
  peer.pending = rows(peer.pending);
  await becomeFriends(account, peer);
  return ok({ state: "friends", peerId });
}

async function post(body) {
  const account = await authorize(body);
  const peerId = String(body.to || "");
  if (!hasRow(account.friends, peerId)) {
    throw new ChatError(403, "chat_not_friends", "You can only message someone on your friends list");
  }
  const text = cleanText(body.text);
  if (!text) throw new ChatError(400, "chat_empty", "Nothing to send");
  const target = await kvGet(ACCOUNT(peerId));
  if (!target) throw new ChatError(404, "chat_unknown_account", "That OpenNOW account is unknown here");
  target.inbox = rows(target.inbox);
  const messageId = String(body.messageId || randomId());
  if (!target.inbox.some((message) => String(message.id) === messageId)) {
    target.inbox.push({
      id: messageId,
      from: account.id,
      fromName: account.name,
      text,
      tsMs: Number(body.tsMs) || Date.now(),
    });
    if (target.inbox.length > INBOX_CAP) target.inbox.splice(0, target.inbox.length - INBOX_CAP);
    await kvSet(ACCOUNT(peerId), target);
  }
  return ok({ queued: true, messageId, online: (await kvGet(PRESENCE(peerId))) !== null });
}

async function poll(body) {
  const account = await authorize(body);
  const presence = body.presence && typeof body.presence === "object" ? body.presence : null;
  if (presence) {
    await kvSet(
      PRESENCE(account.id),
      {
        status: "online",
        kind: String(presence.kind || "idle"),
        title: String(presence.title || "").slice(0, 120),
        queuePosition: Number(presence.queuePosition || 0),
        tsMs: Date.now(),
      },
      PRESENCE_TTL_SECONDS,
    );
  } else {
    await kvDel(PRESENCE(account.id));
  }
  return ok({
    account: { id: account.id, name: account.name },
    inbox: account.inbox,
    friends: await withPresence(account.friends),
    pending: await withPresence(account.pending),
    serverTimeMs: Date.now(),
  });
}

async function ack(body) {
  const account = await authorize(body);
  const ids = new Set((Array.isArray(body.ids) ? body.ids : []).map(String));
  account.inbox = account.inbox.filter((message) => !ids.has(String(message.id)));
  await kvSet(ACCOUNT(account.id), account);
  return ok({ remaining: account.inbox.length });
}

async function remove(body) {
  const account = await authorize(body);
  const peerId = String(body.peerId || "");
  account.friends = dropRow(account.friends, peerId);
  account.pending = dropRow(account.pending, peerId);
  await kvSet(ACCOUNT(account.id), account);
  const peer = await kvGet(ACCOUNT(peerId));
  if (peer) {
    peer.friends = dropRow(rows(peer.friends), account.id);
    peer.pending = dropRow(rows(peer.pending), account.id);
    await kvSet(ACCOUNT(peer.id), peer);
  }
  return ok({ state: "removed", peerId });
}

export async function handle(body) {
  const action = String((body && body.action) || "ping");
  try {
    switch (action) {
      case "ping":
        return ok({ store: backendName(), time: Date.now() });
      case "register":
        return await register(body);
      case "search":
        return await search(body);
      case "request":
        return await request(body);
      case "respond":
        return await respond(body);
      case "post":
        return await post(body);
      case "poll":
        return await poll(body);
      case "ack":
        return await ack(body);
      case "remove":
        return await remove(body);
      default:
        return fail(400, "chat_unknown_action", `Unknown action: ${action}`);
    }
  } catch (error) {
    if (error instanceof ChatError) return fail(error.status, error.code, error.message);
    return fail(500, "chat_store", String((error && error.message) || error));
  }
}

export const limits = {
  PRESENCE_TTL_SECONDS,
  INBOX_CAP,
  MAX_TEXT_CHARS,
  MAX_NAME_CHARS,
  SEARCH_LIMIT,
};
