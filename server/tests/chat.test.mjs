// End-to-end relay behaviour, run against the in-process store:
//   node --test server/tests/chat.test.mjs
import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";

import { handle, limits } from "../lib/handlers.js";
import { kvReset } from "../lib/store.js";

async function call(body) {
  const result = await handle(body);
  return result;
}

async function register(name) {
  const result = await call({ action: "register", name });
  assert.equal(result.status, 200, JSON.stringify(result.body));
  return { accountId: result.body.accountId, token: result.body.token, name: result.body.name };
}

beforeEach(() => kvReset());

test("the relay answers a health check without any configuration", async () => {
  const result = await call({ action: "ping" });
  assert.equal(result.status, 200);
  assert.equal(result.body.ok, true);
  assert.equal(result.body.store, "memory");
});

test("registering keeps one account per install and renames it later", async () => {
  const first = await register("Asha");
  assert.ok(first.accountId.length >= 16);
  const again = await call({
    action: "register",
    name: "Asha On The Couch",
    accountId: first.accountId,
    token: first.token,
  });
  assert.equal(again.status, 200);
  assert.equal(again.body.accountId, first.accountId);
  assert.equal(again.body.name, "Asha On The Couch");
  assert.equal(again.body.token, first.token);

  const stolen = await call({ action: "register", name: "Impostor", accountId: first.accountId, token: "nope" });
  assert.equal(stolen.status, 403);
  assert.equal(stolen.body.error.code, "chat_forbidden");
});

test("searching by account name finds people and skips yourself", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno Verdi");
  await register("bruno two");

  const found = await call({ action: "search", query: "bru", accountId: asha.accountId, token: asha.token });
  assert.equal(found.status, 200);
  const names = found.body.results.map((row) => row.name).sort();
  assert.deepEqual(names, ["Bruno Verdi", "bruno two"]);
  assert.ok(found.body.results.every((row) => row.id !== asha.accountId));
  assert.ok(found.body.results.every((row) => row.presence.online === false));

  const self = await call({ action: "search", query: "asha", accountId: asha.accountId, token: asha.token });
  assert.deepEqual(self.body.results, []);

  const short = await call({ action: "search", query: "b", accountId: asha.accountId, token: asha.token });
  assert.equal(short.status, 400);
  assert.equal(short.body.error.code, "chat_query_short");

  const unauthenticated = await call({ action: "search", query: "bru" });
  assert.equal(unauthenticated.status, 401);

});

test("a request stays pending until the other side accepts, then both are friends", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");

  const sent = await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.state, "pending");

  const ashaPoll = await call({ action: "poll", accountId: asha.accountId, token: asha.token });
  assert.deepEqual(ashaPoll.body.friends, []);
  assert.equal(ashaPoll.body.pending.length, 1);
  assert.equal(ashaPoll.body.pending[0].dir, "outgoing");

  const brunoPoll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(brunoPoll.body.pending.length, 1);
  assert.equal(brunoPoll.body.pending[0].dir, "incoming");
  assert.equal(brunoPoll.body.pending[0].name, "Asha");

  const accepted = await call({
    action: "respond",
    peerId: asha.accountId,
    accept: true,
    accountId: bruno.accountId,
    token: bruno.token,
  });
  assert.equal(accepted.status, 200);
  assert.equal(accepted.body.state, "friends");

  const afterAsha = await call({ action: "poll", accountId: asha.accountId, token: asha.token });
  const afterBruno = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(afterAsha.body.friends.length, 1);
  assert.equal(afterAsha.body.friends[0].name, "Bruno");
  assert.deepEqual(afterAsha.body.pending, []);
  assert.equal(afterBruno.body.friends.length, 1);
  assert.equal(afterBruno.body.friends[0].name, "Asha");

  const twice = await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  assert.equal(twice.body.state, "friends");
});

test("a request answered by the other side first becomes a friendship immediately", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: asha.accountId, accountId: bruno.accountId, token: bruno.token });
  const crossed = await call({
    action: "request",
    peerId: bruno.accountId,
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(crossed.body.state, "friends");
  const poll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(poll.body.friends.length, 1);
  assert.deepEqual(poll.body.pending, []);
});

test("declining clears the request on both sides without a friendship", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  const declined = await call({
    action: "respond",
    peerId: asha.accountId,
    accept: false,
    accountId: bruno.accountId,
    token: bruno.token,
  });
  assert.equal(declined.body.state, "declined");
  const brunoPoll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.deepEqual(brunoPoll.body.friends, []);
  assert.deepEqual(brunoPoll.body.pending, []);
  const missing = await call({
    action: "respond",
    peerId: asha.accountId,
    accept: true,
    accountId: bruno.accountId,
    token: bruno.token,
  });
  assert.equal(missing.status, 404);
  assert.equal(missing.body.error.code, "chat_no_request");
});

test("messages land in the other inbox until they are collected", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  await call({ action: "respond", peerId: asha.accountId, accept: true, accountId: bruno.accountId, token: bruno.token });

  const posted = await call({
    action: "post",
    to: bruno.accountId,
    text: "  Ready to   queue? ",
    messageId: "msg-1",
    tsMs: 1700000000000,
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(posted.status, 200);
  assert.equal(posted.body.queued, true);
  assert.equal(posted.body.online, false);

  // The same message id twice is one message: clients retry when a send times
  // out, and a retry must not duplicate the line in the transcript.
  await call({
    action: "post",
    to: bruno.accountId,
    text: "Ready to queue?",
    messageId: "msg-1",
    accountId: asha.accountId,
    token: asha.token,
  });

  const poll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(poll.body.inbox.length, 1);
  assert.equal(poll.body.inbox[0].text, "Ready to queue?");
  assert.equal(poll.body.inbox[0].fromName, "Asha");
  assert.equal(poll.body.inbox[0].tsMs, 1700000000000);

  const acked = await call({
    action: "ack",
    ids: ["msg-1"],
    accountId: bruno.accountId,
    token: bruno.token,
  });
  assert.equal(acked.body.remaining, 0);
  const after = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.deepEqual(after.body.inbox, []);
});

test("only friends can message, and text is capped and cleaned", async () => {
  const asha = await register("Asha");
  const stranger = await register("Stranger");
  const blocked = await call({
    action: "post",
    to: stranger.accountId,
    text: "hi",
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(blocked.status, 403);
  assert.equal(blocked.body.error.code, "chat_not_friends");

  const empty = await call({ action: "post", to: stranger.accountId, text: "   ", accountId: asha.accountId, token: asha.token });
  assert.equal(empty.status, 403, "friendship is checked before the text");
});

test("presence rides along with the poll and expires with its key", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  await call({ action: "respond", peerId: asha.accountId, accept: true, accountId: bruno.accountId, token: bruno.token });

  await call({
    action: "poll",
    presence: { kind: "queued", title: "Cyberpunk 2077", queuePosition: 7 },
    accountId: asha.accountId,
    token: asha.token,
  });
  const seen = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(seen.body.friends[0].presence.online, true);
  assert.equal(seen.body.friends[0].presence.kind, "queued");
  assert.equal(seen.body.friends[0].presence.title, "Cyberpunk 2077");
  assert.equal(seen.body.friends[0].presence.queuePosition, 7);

  await call({ action: "poll", presence: null, accountId: asha.accountId, token: asha.token });
  const gone = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(gone.body.friends[0].presence.online, false);
  assert.equal(gone.body.friends[0].presence.kind, "offline");
  assert.ok(limits.PRESENCE_TTL_SECONDS <= 60, "presence must lapse quickly after a crash");
});

test("the inbox is capped so an idle install cannot grow without limit", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  await call({ action: "respond", peerId: asha.accountId, accept: true, accountId: bruno.accountId, token: bruno.token });
  for (let index = 0; index < limits.INBOX_CAP + 10; index += 1) {
    await call({
      action: "post",
      to: bruno.accountId,
      text: `line ${index}`,
      messageId: `msg-${index}`,
      accountId: asha.accountId,
      token: asha.token,
    });
  }
  const poll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.equal(poll.body.inbox.length, limits.INBOX_CAP);
  assert.equal(poll.body.inbox.at(-1).text, `line ${limits.INBOX_CAP + 9}`);
});

test("unknown actions and unknown accounts are refused cleanly", async () => {
  const unknownAction = await call({ action: "delete-everything" });
  assert.equal(unknownAction.status, 400);
  assert.equal(unknownAction.body.error.code, "chat_unknown_action");

  const unknownAccount = await call({ action: "poll", accountId: "ghost", token: "ghost" });
  assert.equal(unknownAccount.status, 404);
  assert.equal(unknownAccount.body.error.code, "chat_unknown_account");

  const asha = await register("Asha");
  const wrongToken = await call({ action: "poll", accountId: asha.accountId, token: "wrong" });
  assert.equal(wrongToken.status, 403);
});

test("removing a friend clears them on both sides", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  await call({ action: "respond", peerId: asha.accountId, accept: true, accountId: bruno.accountId, token: bruno.token });
  const removed = await call({
    action: "remove",
    peerId: bruno.accountId,
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(removed.body.state, "removed");
  const ashaPoll = await call({ action: "poll", accountId: asha.accountId, token: asha.token });
  const brunoPoll = await call({ action: "poll", accountId: bruno.accountId, token: bruno.token });
  assert.deepEqual(ashaPoll.body.friends, []);
  assert.deepEqual(brunoPoll.body.friends, []);
});

test("a storage backend that hangs yields chat_store before the invocation dies", async () => {
  const saved = {
    url: process.env.UPSTASH_REDIS_REST_URL,
    token: process.env.UPSTASH_REDIS_REST_TOKEN,
    deadline: process.env.OPENNOW_CHAT_DEADLINE_MS,
    fetch: global.fetch,
  };
  process.env.UPSTASH_REDIS_REST_URL = "https://storage.example";
  process.env.UPSTASH_REDIS_REST_TOKEN = "token";
  process.env.OPENNOW_CHAT_DEADLINE_MS = "120";
  global.fetch = () => new Promise(() => {});
  const responses = [];
  const res = {
    status(code) {
      responses.push(code);
      return this;
    },
    json(body) {
      responses.push(body);
      return this;
    },
    setHeader() {},
    end() {},
  };
  try {
    const { default: handler } = await import("../api/chat.js");
    await handler({ method: "POST", body: { action: "register", name: "Hang" } }, res);
    assert.equal(responses[0], 504);
    assert.equal(responses[1].ok, false);
    assert.equal(responses[1].error.code, "chat_store");
  } finally {
    global.fetch = saved.fetch;
    const restore = {
      UPSTASH_REDIS_REST_URL: saved.url,
      UPSTASH_REDIS_REST_TOKEN: saved.token,
      OPENNOW_CHAT_DEADLINE_MS: saved.deadline,
    };
    for (const [key, value] of Object.entries(restore)) {
      if (value === undefined) delete process.env[key];
      else process.env[key] = value;
    }
  }
});

test("renaming overwrites the name everywhere and refuses duplicates", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  const renamed = await call({ action: "rename", name: "ash", accountId: asha.accountId, token: asha.token });
  assert.equal(renamed.status, 200, JSON.stringify(renamed.body));
  assert.equal(renamed.body.name, "ash");
  const found = await call({ action: "search", query: "ash", accountId: bruno.accountId, token: bruno.token });
  assert.equal(found.body.results[0].name, "ash");
  const taken = await call({ action: "rename", name: "ASH", accountId: bruno.accountId, token: bruno.token });
  assert.equal(taken.status, 409);
  assert.equal(taken.body.error.code, "chat_name_taken");
  const fresh = await call({ action: "register", name: "ash" });
  assert.equal(fresh.status, 409);
  assert.equal(fresh.body.error.code, "chat_name_taken");
});

test("bios and playtime stats ride on the account and merge by title", async () => {
  const asha = await register("Asha");
  const set = await call({
    action: "setProfile",
    bio: "Speedrunner, couch co-op enthusiast.".repeat(4),
    stats: { Astroneer: 3600, "Final Fantasy VIII": 7200, nope: -5 },
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(set.status, 200, JSON.stringify(set.body));
  assert.ok(set.body.bio.length <= 240);
  assert.equal(set.body.stats.Astroneer, 3600);
  assert.equal(set.body.stats.nope, undefined);
  const poll = await call({ action: "poll", accountId: asha.accountId, token: asha.token });
  assert.equal(poll.body.account.bio, set.body.bio);
  assert.equal(poll.body.account.stats["Final Fantasy VIII"], 7200);
});

test("profile pictures live in their own key and travel by revision", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  const picture = "data:image/png;base64," + "A".repeat(64);
  const set = await call({ action: "setAvatar", dataUrl: picture, accountId: asha.accountId, token: asha.token });
  assert.equal(set.status, 200, JSON.stringify(set.body));
  assert.equal(set.body.rev, 1);
  const fetched = await call({ action: "avatar", peerId: asha.accountId, accountId: bruno.accountId, token: bruno.token });
  assert.equal(fetched.body.rev, 1);
  assert.equal(fetched.body.dataUrl, picture);
  const poll = await call({
    action: "poll",
    presence: { kind: "idle", avatarRev: 1 },
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(poll.body.account.avatarRev, 1);
  const huge = await call({
    action: "setAvatar",
    dataUrl: "data:image/png;base64," + "A".repeat(300000),
    accountId: asha.accountId,
    token: asha.token,
  });
  assert.equal(huge.status, 400);
  assert.equal(huge.body.error.code, "chat_bad_avatar");
});

test("the profile page bundles bio, stats, friends and presence", async () => {
  const asha = await register("Asha");
  const bruno = await register("Bruno");
  await call({ action: "request", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  await call({ action: "respond", peerId: asha.accountId, accept: true, accountId: bruno.accountId, token: bruno.token });
  await call({ action: "setProfile", bio: "Hi", stats: { Astroneer: 60 }, accountId: bruno.accountId, token: bruno.token });
  const view = await call({ action: "profile", peerId: bruno.accountId, accountId: asha.accountId, token: asha.token });
  assert.equal(view.status, 200, JSON.stringify(view.body));
  assert.equal(view.body.profile.name, "Bruno");
  assert.equal(view.body.profile.bio, "Hi");
  assert.equal(view.body.profile.stats.Astroneer, 60);
  assert.deepEqual(view.body.profile.friends.map((row) => row.name), ["Asha"]);
  assert.equal(view.body.profile.presence.online, false);
});
