# OpenNOW chat relay

A serverless backend for OpenNOW's friend chat. It does four jobs and nothing
else:

1. **Accounts and search** — every install registers a display name and gets an
   account id back, so typing a name in the app finds the person.
2. **Friend requests** — send, accept, decline, remove.
3. **Presence** — who is online, and what they are doing right now: *in the
   app*, *starting a session*, *in queue at position 7*, *streaming Cyberpunk
   2077*.
4. **Undelivered mail** — messages posted while the other person's OpenNOW is
   closed wait here until their next poll collects them.

**Transcripts are not stored here.** Each PC keeps its own history in its
profile folder (`chat.json`), and the relay drops a message as soon as the
recipient acknowledges it. Presence expires after 45 seconds, so a crash reads
as "offline" instead of a stuck "online".

## Deploying to Vercel

No build step and no dependencies — plain Node 20+ ESM.

```bash
cd server
npm i -g vercel        # once
vercel                 # first run links/creates the project, then deploy
vercel --prod          # publish it
```

Or, if you would rather use the whole repository as the Vercel project: set the
project's **Root Directory** to `server` in Vercel → Project → Settings →
General, and deploy from the repo root.

The endpoint is then:

```
https://<your-project>.vercel.app/api/chat
```

Paste exactly that into OpenNOW → **Friends** → **Chat server** (on both PCs)
and press **Save**. The same value can also be supplied without the UI through
the `OPENNOW_CHAT_URL` environment variable.

### Storage

Out of the box the functions keep state in process memory, which is enough to
try it and to run the tests, but a serverless container is recycled at Vercel's
discretion — accounts and undelivered messages can vanish. For anything you want
to rely on, add a free [Upstash Redis](https://upstash.com) database and set the
two variables Vercel gives you (Vercel → Project → Settings → Environment
Variables):

| Variable | Purpose |
| --- | --- |
| `UPSTASH_REDIS_REST_URL` | Upstash REST endpoint. Enables durable storage. |
| `UPSTASH_REDIS_REST_TOKEN` | Upstash REST token. |
| `OPENNOW_CHAT_SECRET` | Optional. Signs account tokens deterministically, so a token cannot be guessed and an install cannot claim somebody else's account. |
| `OPENNOW_CHAT_DEADLINE_MS` | Optional. How long one call may wait on storage before it answers `chat_store` instead of hanging (default 12000). |

With those set, `GET /api/chat?action=ping` reports `"store":"redis"`.

### Local development

```bash
cd server
npm test          # node --test tests/chat.test.mjs  (12 relay scenarios)
vercel dev        # serves the function on http://localhost:3000/api/chat
```

Point the app at `http://localhost:3000/api/chat` to develop against it.

## Protocol

Every call is `POST /api/chat` with a JSON body carrying `action`. Responses are
`{"ok":true,...}` or `{"ok":false,"error":{"code","message"}}` with a matching
HTTP status. `GET /api/chat?action=ping` is a health check, and CORS is open
because the desktop client is not a browser.

| Action | Body | Returns |
| --- | --- | --- |
| `ping` | – | `store`, `time` |
| `register` | `name`, optional `accountId`+`token` | `accountId`, `token`, `name` |
| `search` | `accountId`, `token`, `query` | `results[]` with `id`, `name`, `presence` |
| `request` | `accountId`, `token`, `peerId` | `state`: `pending` or `friends` |
| `respond` | `accountId`, `token`, `peerId`, `accept` | `state`: `friends` or `declined` |
| `post` | `accountId`, `token`, `to`, `text`, `messageId`, `tsMs` | `queued`, `online` |
| `poll` | `accountId`, `token`, `presence{kind,title,queuePosition}` | `inbox[]`, `friends[]` + presence, `pending[]` |
| `ack` | `accountId`, `token`, `ids[]` | `remaining` |
| `remove` | `accountId`, `token`, `peerId` | `state`: `removed` |

The client polls about every four seconds and piggybacks its presence on that
poll, so one round trip both announces "I am here, in queue at 7" and collects
anything waiting. `poll` never deletes mail; the client sends `ack` once the
message is on disk, which is what makes a lost response harmless — the next poll
simply returns the same message again and the client dedupes by `messageId`.

Error codes: `chat_unregistered`, `chat_unknown_account`, `chat_forbidden`,
`chat_bad_name`, `chat_query_short`, `chat_bad_peer`, `chat_self`,
`chat_no_request`, `chat_not_friends`, `chat_empty`, `chat_unknown_action`,
`chat_store`.

### Limits

Text is capped at 2000 characters and display names at 48; control characters
and repeated whitespace are collapsed. An inbox holds at most 200 undelivered
messages, a friend list 400, pending requests 100, and the search index 4000
accounts. Presence TTL is 45 seconds against a 15 second heartbeat.

### Known trade-off

An account is one document, so two simultaneous writes to the *same* account can
lose one of them (last write wins). At friend scale, with one client per account
polling every few seconds, that only shows up as a request needing a second tap.
If you outgrow it, move `friends`/`pending`/`inbox` to their own Redis
structures; `lib/store.js` is the only place that knows how keys are addressed.

### Quick check with curl

```bash
curl -s https://<your-project>.vercel.app/api/chat?action=ping
curl -s -X POST https://<your-project>.vercel.app/api/chat \
  -H 'content-type: application/json' \
  -d '{"action":"register","name":"Asha"}'
```
