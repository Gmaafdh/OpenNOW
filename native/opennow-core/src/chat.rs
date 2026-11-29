//! OpenNOW chat: friends, presence and messages through a relay you host.
//!
//! The relay is the small serverless backend in `server/` at the root of this
//! repository. It owns accounts, the friend graph, who is online, what they are
//! playing right now, and messages nobody has collected yet. Transcripts are not
//! its business: every message is written to this profile's `chat.json` before it
//! is offered to the relay, and inbound mail is only acknowledged once it is on
//! disk, so both PCs keep their own history and a lost response is harmless.
//!
//! Nothing here blocks the request thread. The public methods validate, write the
//! local store and wake a worker; the worker owns the network. That keeps a slow
//! or unreachable relay from stalling session and queue traffic, which shares the
//! same dispatch path.

use rand::RngCore;
use reqwest::blocking::Client;
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, mpsc};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const POLL_INTERVAL_MS: u64 = 4_000;
const WAKE_SLICE_MS: u64 = 200;
const MAX_TEXT_CHARS: usize = 2_000;
const MAX_NAME_CHARS: usize = 48;
const HISTORY_CAP: usize = 400;
const FLUSH_CAP: usize = 12;
const INTENT_CAP: usize = 8;
const CONNECT_TIMEOUT_SECS: u64 = 8;
const REQUEST_TIMEOUT_SECS: u64 = 20;
const URL_ENV: &str = "OPENNOW_CHAT_URL";

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_millis() as u64)
        .unwrap_or(0)
}

fn new_id(prefix: &str) -> String {
    let mut rng = rand::rng();
    format!("{prefix}-{:08x}{:08x}", rng.next_u32(), rng.next_u32())
}

/// Collapses whitespace and caps the length, so a pasted wall of text cannot be
/// used to flood a relay or a friend's transcript.
fn sanitize_text(text: &str) -> String {
    let joined = text.split_whitespace().collect::<Vec<&str>>().join(" ");
    joined.chars().take(MAX_TEXT_CHARS).collect()
}

fn sanitize_name(name: &str) -> String {
    let joined = name.split_whitespace().collect::<Vec<&str>>().join(" ");
    joined.chars().take(MAX_NAME_CHARS).collect()
}

/// Accepts either the origin (`https://x.vercel.app`) or the function itself
/// (`https://x.vercel.app/api/chat`), because both get pasted in practice.
fn endpoint(server_url: &str) -> String {
    let trimmed = server_url.trim().trim_end_matches('/');
    if trimmed.ends_with("/api/chat") {
        trimmed.to_owned()
    } else {
        format!("{trimmed}/api/chat")
    }
}

fn usable_url(url: &str) -> bool {
    let lower = url.trim().to_ascii_lowercase();
    lower.is_empty() || lower.starts_with("http://") || lower.starts_with("https://")
}

#[derive(Default)]
struct Store {
    account_id: String,
    token: String,
    self_name: String,
    registered_name: String,
    /// One relay account per OpenNOW login seen on this profile, so signing
    /// in as somebody else never renames the previous person's account.
    credentials: BTreeMap<String, (String, String)>,
    account_owner: String,
    server_url: String,
    friends: Vec<Value>,
    pending: Vec<Value>,
    threads: BTreeMap<String, Vec<Value>>,
    last_incoming: Value,
    activity: Value,
    search: Value,
    intents: Vec<Value>,
    connected: bool,
    error: String,
    dirty: bool,
}

#[derive(Clone, Default)]
struct Snapshot {
    server_url: String,
    account_id: String,
    token: String,
    self_name: String,
    registered_name: String,
    activity: Value,
}

impl Store {
    fn load(path: &Path) -> Store {
        let mut store = Store::default();
        let Ok(bytes) = std::fs::read(path) else {
            return store;
        };
        let Ok(raw) = serde_json::from_slice::<Value>(&bytes) else {
            return store;
        };
        store.account_id = raw["accountId"].as_str().unwrap_or("").to_owned();
        store.token = raw["token"].as_str().unwrap_or("").to_owned();
        store.self_name = raw["selfName"].as_str().unwrap_or("").to_owned();
        store.server_url = raw["serverUrl"].as_str().unwrap_or("").to_owned();
        if let Some(friends) = raw["friends"].as_array() {
            store.friends = friends
                .iter()
                .filter(|row| !row["id"].as_str().unwrap_or("").is_empty())
                .cloned()
                .collect();
        }
        if let Some(pending) = raw["pending"].as_array() {
            store.pending = pending
                .iter()
                .filter(|row| !row["id"].as_str().unwrap_or("").is_empty())
                .cloned()
                .collect();
        }
        if let Some(threads) = raw["threads"].as_object() {
            for (peer, messages) in threads {
                let kept = messages
                    .as_array()
                    .map(|list| {
                        list.iter()
                            .filter(|message| message["text"].is_string())
                            .cloned()
                            .collect::<Vec<Value>>()
                    })
                    .unwrap_or_default();
                if !kept.is_empty() {
                    store.threads.insert(peer.clone(), kept);
                }
            }
        }
        if let Some(credentials) = raw["credentials"].as_object() {
            for (name, entry) in credentials {
                let account = entry["accountId"].as_str().unwrap_or("");
                let token = entry["token"].as_str().unwrap_or("");
                if account.is_empty() || token.is_empty() {
                    continue;
                }
                let saved = (account.to_owned(), token.to_owned());
                store.credentials.insert(name.clone(), saved);
            }
        }
        store.account_owner = raw["accountOwner"].as_str().unwrap_or("").to_owned();
        store.last_incoming = raw["lastIncoming"].clone();
        store
    }

    fn save(&self, path: &Path) {
        let friends = self
            .friends
            .iter()
            .map(|friend| {
                // Presence is a live fact about the other install, not history.
                let mut row = friend.clone();
                if let Some(object) = row.as_object_mut() {
                    object.remove("presence");
                }
                row
            })
            .collect::<Vec<Value>>();
        let threads = self
            .threads
            .iter()
            .map(|(peer, messages)| (peer.clone(), Value::Array(messages.clone())))
            .collect::<Map<String, Value>>();
        let credentials = self
            .credentials
            .iter()
            .map(|(name, saved)| {
                let entry = json!({"accountId": saved.0, "token": saved.1});
                (name.clone(), entry)
            })
            .collect::<Map<String, Value>>();
        let payload = json!({
            "version": 2,
            "accountId": self.account_id,
            "token": self.token,
            "selfName": self.self_name,
            "accountOwner": self.account_owner.clone(),
            "credentials": credentials,
            "serverUrl": self.server_url,
            "friends": friends,
            "pending": self.pending.clone(),
            "threads": threads,
            "lastIncoming": self.last_incoming.clone(),
        });
        let temp = path.with_extension("json.tmp");
        if let Ok(bytes) = serde_json::to_vec(&payload) {
            if std::fs::write(&temp, bytes).is_ok() {
                let _ = std::fs::rename(&temp, path);
            }
        }
    }

    fn mark_dirty(&mut self) {
        self.dirty = true;
    }

    fn take_dirty(&mut self) -> bool {
        std::mem::take(&mut self.dirty)
    }

    fn friend_index(&self, peer_id: &str) -> Option<usize> {
        self.friends
            .iter()
            .position(|friend| friend["id"].as_str() == Some(peer_id))
    }

    fn pending_index(&self, peer_id: &str) -> Option<usize> {
        self.pending
            .iter()
            .position(|entry| entry["id"].as_str() == Some(peer_id))
    }

    fn unread_total(&self) -> u64 {
        self.friends
            .iter()
            .map(|friend| friend["unread"].as_u64().unwrap_or(0))
            .sum()
    }
}

pub struct ChatService {
    store: Arc<Mutex<Store>>,
    path: PathBuf,
    events: mpsc::Sender<Value>,
    stopped: Arc<AtomicBool>,
    wake: Arc<AtomicBool>,
}

impl ChatService {
    pub fn new(data_dir: &Path, events: mpsc::Sender<Value>) -> Result<Self, String> {
        let path = data_dir.join("chat.json");
        let mut loaded = Store::load(&path);
        if loaded.server_url.trim().is_empty() {
            loaded.server_url = std::env::var(URL_ENV).unwrap_or_default();
        }
        let client = Client::builder()
            .connect_timeout(Duration::from_secs(CONNECT_TIMEOUT_SECS))
            .timeout(Duration::from_secs(REQUEST_TIMEOUT_SECS))
            .user_agent("opennow-core")
            .build()
            .unwrap_or_else(|_| Client::new());
        // The worker owns the only HTTP client: nothing on the dispatch thread
        // may block on the relay.
        let service = Self {
            store: Arc::new(Mutex::new(loaded)),
            path,
            events,
            stopped: Arc::new(AtomicBool::new(false)),
            wake: Arc::new(AtomicBool::new(true)),
        };
        service.spawn_worker(client);
        Ok(service)
    }

    pub fn state(&self) -> Value {
        let store = self.store.lock().expect("chat store poisoned");
        Self::state_value(&store)
    }

    fn state_value(store: &Store) -> Value {
        let threads = store
            .threads
            .iter()
            .filter(|(peer, _)| store.friend_index(peer).is_some())
            .map(|(peer, messages)| (peer.clone(), Value::Array(messages.clone())))
            .collect::<Map<String, Value>>();
        json!({
            "configured": !store.server_url.trim().is_empty(),
            "serverUrl": store.server_url,
            "connected": store.connected,
            "error": store.error,
            "accountId": store.account_id,
            "selfName": store.self_name,
            "friends": store.friends.clone(),
            "pending": store.pending.clone(),
            "threads": threads,
            "unreadTotal": store.unread_total(),
            "lastIncoming": store.last_incoming.clone(),
            "activity": store.activity.clone(),
            "search": store.search.clone(),
        })
    }

    fn emit(&self) {
        let _ = self
            .events
            .send(json!({"type":"event", "name":"chat.changed", "payload": self.state()}));
    }

    fn persist(&self) {
        let mut store = self.store.lock().expect("chat store poisoned");
        store.take_dirty();
        store.save(&self.path);
    }

    fn require_server(&self) -> Result<(), (String, String)> {
        let configured = {
            let store = self.store.lock().expect("chat store poisoned");
            !store.server_url.trim().is_empty()
        };
        if configured {
            Ok(())
        } else {
            Err((
                "chat_no_server".to_owned(),
                "Add your chat server address first".to_owned(),
            ))
        }
    }

    fn push_intent(&self, intent: Value) {
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            store.intents.push(intent);
            if store.intents.len() > INTENT_CAP * 4 {
                let overflow = store.intents.len() - INTENT_CAP;
                store.intents.drain(0..overflow);
            }
        }
        self.wake.store(true, Ordering::Relaxed);
        self.emit();
    }

    pub fn set_name(&self, name: &str) {
        let cleaned = sanitize_name(name);
        if cleaned.is_empty() {
            return;
        }
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            if store.self_name == cleaned {
                return;
            }
            store.self_name = cleaned;
            store.mark_dirty();
        }
        self.wake.store(true, Ordering::Relaxed);
        self.persist();
        self.emit();
    }

    pub fn configure(&self, url: &str, name: &str) -> Result<Value, (String, String)> {
        let cleaned = url.trim().trim_end_matches('/').to_owned();
        if !usable_url(&cleaned) {
            return Err((
                "chat_bad_url".to_owned(),
                "Use the https address of your chat server".to_owned(),
            ));
        }
        let cleaned_name = sanitize_name(name);
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            store.server_url = cleaned;
            store.connected = false;
            store.error = String::new();
            if !cleaned_name.is_empty() {
                store.self_name = cleaned_name;
            }
            store.mark_dirty();
        }
        self.wake.store(true, Ordering::Relaxed);
        self.persist();
        self.emit();
        Ok(self.state())
    }

    pub fn search(&self, query: &str) -> Result<Value, (String, String)> {
        let cleaned = sanitize_name(query);
        if cleaned.chars().count() < 2 {
            return Err((
                "chat_query_short".to_owned(),
                "Type at least two letters of a name".to_owned(),
            ));
        }
        self.require_server()?;
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            store.search = json!({"query": cleaned, "results": [], "busy": true, "error": ""});
        }
        self.push_intent(json!({"action": "search", "query": cleaned}));
        Ok(self.state())
    }

    pub fn request(&self, peer_id: &str, name: &str) -> Result<Value, (String, String)> {
        if peer_id.trim().is_empty() {
            return Err((
                "chat_bad_peer".to_owned(),
                "Pick the account you want to add".to_owned(),
            ));
        }
        self.require_server()?;
        self.push_intent(json!({"action": "request", "peerId": peer_id, "name": name}));
        Ok(self.state())
    }

    pub fn respond(&self, peer_id: &str, accept: bool) -> Result<Value, (String, String)> {
        let known = {
            let store = self.store.lock().expect("chat store poisoned");
            store.pending_index(peer_id).is_some()
        };
        if !known {
            return Err((
                "chat_no_request".to_owned(),
                "That friend request is gone".to_owned(),
            ));
        }
        self.require_server()?;
        self.push_intent(json!({"action": "respond", "peerId": peer_id, "accept": accept}));
        Ok(self.state())
    }

    pub fn remove(&self, peer_id: &str) -> Result<Value, (String, String)> {
        let known = {
            let store = self.store.lock().expect("chat store poisoned");
            store.friend_index(peer_id).is_some()
        };
        if !known {
            return Err((
                "chat_unknown_peer".to_owned(),
                "That person is not on your friends list".to_owned(),
            ));
        }
        self.require_server()?;
        self.push_intent(json!({"action": "remove", "peerId": peer_id}));
        Ok(self.state())
    }

    /// Writes the message to the local transcript first. Delivery to the relay
    /// happens on the worker, so an offline friend still sees it later and an
    /// unreachable relay never loses what you typed.
    pub fn send(&self, peer_id: &str, text: &str) -> Result<Value, (String, String)> {
        let cleaned = sanitize_text(text);
        if cleaned.is_empty() {
            return Err(("chat_empty".to_owned(), "Nothing to send".to_owned()));
        }
        let message = json!({
            "id": new_id("msg"),
            "peerId": peer_id,
            "mine": true,
            "text": cleaned,
            "tsMs": now_ms(),
            "delivered": false,
        });
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            if store.friend_index(peer_id).is_none() {
                return Err((
                    "chat_not_friends".to_owned(),
                    "Add this person as a friend before messaging them".to_owned(),
                ));
            }
            let list = store.threads.entry(peer_id.to_owned()).or_default();
            list.push(message.clone());
            if list.len() > HISTORY_CAP {
                let overflow = list.len() - HISTORY_CAP;
                list.drain(0..overflow);
            }
            store.mark_dirty();
        }
        self.wake.store(true, Ordering::Relaxed);
        self.persist();
        self.emit();
        Ok(message)
    }

    pub fn mark_read(&self, peer_id: &str) -> Result<Value, (String, String)> {
        {
            let mut store = self.store.lock().expect("chat store poisoned");
            if let Some(index) = store.friend_index(peer_id) {
                store.friends[index]["unread"] = json!(0);
                store.mark_dirty();
            }
        }
        self.persist();
        self.emit();
        Ok(self.state())
    }

    /// What this install is doing right now, published to friends on the next
    /// poll. Queue positions jitter, so only a change of kind or title is worth
    /// waking the worker for.
    pub fn presence(&self, params: &Value) -> Value {
        let kind = params["kind"].as_str().unwrap_or("idle");
        let title = params["title"].as_str().unwrap_or("");
        let queue_position = params["queuePosition"].as_u64().unwrap_or(0);
        let cleaned = match kind {
            "streaming" | "queued" | "starting" => kind.to_owned(),
            _ => "idle".to_owned(),
        };
        let activity = json!({
            "kind": cleaned,
            "title": sanitize_name(title),
            "queuePosition": queue_position,
            "tsMs": now_ms(),
        });
        let moved = {
            let mut store = self.store.lock().expect("chat store poisoned");
            let moved = store.activity["kind"] != activity["kind"]
                || store.activity["title"] != activity["title"];
            store.activity = activity;
            moved
        };
        if moved {
            self.wake.store(true, Ordering::Relaxed);
        }
        self.state()
    }

    fn spawn_worker(&self, client: Client) {
        let store = Arc::clone(&self.store);
        let path = self.path.clone();
        let events = self.events.clone();
        let stopped = Arc::clone(&self.stopped);
        let wake = Arc::clone(&self.wake);
        let _ = thread::Builder::new()
            .name("opennow-chat-relay".to_owned())
            .spawn(move || {
                let mut signature = String::new();
                while !stopped.load(Ordering::Relaxed) {
                    let mut waited = 0_u64;
                    while waited < POLL_INTERVAL_MS && !stopped.load(Ordering::Relaxed) {
                        if wake.swap(false, Ordering::Relaxed) {
                            break;
                        }
                        thread::sleep(Duration::from_millis(WAKE_SLICE_MS));
                        waited += WAKE_SLICE_MS;
                    }
                    if stopped.load(Ordering::Relaxed) {
                        break;
                    }
                    let next = tick(&client, &store, &path);
                    if next != signature {
                        signature = next;
                        emit_state(&store, &events);
                    }
                }
            });
    }
}

impl Drop for ChatService {
    fn drop(&mut self) {
        self.stopped.store(true, Ordering::Relaxed);
    }
}

fn emit_state(store: &Arc<Mutex<Store>>, events: &mpsc::Sender<Value>) {
    let payload = {
        let guard = store.lock().expect("chat store poisoned");
        ChatService::state_value(&guard)
    };
    let _ = events.send(json!({"type":"event", "name":"chat.changed", "payload": payload}));
}

fn offline(message: String) -> (String, String) {
    ("chat_offline".to_owned(), message)
}

fn call(client: &Client, url: &str, payload: &Value) -> Result<Value, (String, String)> {
    let sent = client.post(url).json(payload).send();
    let response = sent.map_err(|error| offline(format!("Chat server unreachable: {error}")))?;
    let status = response.status();
    let text = response
        .text()
        .map_err(|error| offline(error.to_string()))?;
    let value: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
    if !status.is_success() || value["ok"] != json!(true) {
        let code = value["error"]["code"].as_str().unwrap_or("chat_relay");
        let message = value["error"]["message"]
            .as_str()
            .unwrap_or("The chat server refused the call");
        return Err((code.to_owned(), message.to_owned()));
    }
    Ok(value)
}

fn register(
    client: &Client,
    url: &str,
    snapshot: &Snapshot,
) -> Result<(String, String, String), (String, String)> {
    let mut payload = json!({"action": "register", "name": snapshot.self_name});
    if !snapshot.account_id.is_empty() {
        payload["accountId"] = json!(snapshot.account_id);
        payload["token"] = json!(snapshot.token);
    }
    let reply = call(client, url, &payload)?;
    let account_id = reply["accountId"].as_str().unwrap_or("").to_owned();
    if account_id.is_empty() {
        return Err((
            "chat_bad_reply".to_owned(),
            "The chat server sent no account".to_owned(),
        ));
    }
    let token = reply["token"].as_str().unwrap_or("").to_owned();
    let name = reply["name"].as_str().unwrap_or("").to_owned();
    Ok((account_id, token, name))
}

/// Intents are the actions the shell asked for. They run here rather than on the
/// dispatch thread, so a slow relay can never hold up session or queue traffic.
fn drain_intents(client: &Client, url: &str, snapshot: &Snapshot, store: &Arc<Mutex<Store>>) {
    let intents = {
        let mut guard = store.lock().expect("chat store poisoned");
        guard.intents.drain(..).collect::<Vec<Value>>()
    };
    for intent in intents.iter().take(INTENT_CAP) {
        let action = intent["action"].as_str().unwrap_or("");
        let mut payload = intent.clone();
        payload["action"] = json!(action);
        payload["accountId"] = json!(snapshot.account_id);
        payload["token"] = json!(snapshot.token);
        let outcome = call(client, url, &payload);
        apply_intent(store, action, &outcome);
    }
}

fn apply_intent(
    store: &Arc<Mutex<Store>>,
    action: &str,
    outcome: &Result<Value, (String, String)>,
) {
    if let Err((code, _)) = outcome {
        forget_if_rejected(store, code);
    }
    let mut guard = store.lock().expect("chat store poisoned");
    match (action, outcome) {
        ("search", Ok(reply)) => {
            let query = guard.search["query"].clone();
            let results = reply["results"].clone();
            guard.search = json!({"query": query, "results": results, "busy": false, "error": ""});
        }
        ("search", Err((_, message))) => {
            guard.search["busy"] = json!(false);
            guard.search["results"] = json!([]);
            guard.search["error"] = json!(message);
        }
        (_, Err((_, message))) => {
            guard.connected = false;
            guard.error = message.clone();
        }
        _ => {}
    }
    guard.mark_dirty();
}

/// Offers every message that is on disk but not yet accepted by the relay. A
/// failure stops the pass instead of hammering a server that is already unhappy.
fn flush_messages(client: &Client, url: &str, snapshot: &Snapshot, store: &Arc<Mutex<Store>>) {
    let jobs = {
        let guard = store.lock().expect("chat store poisoned");
        let mut jobs = Vec::new();
        for (peer_id, messages) in &guard.threads {
            let is_friend = guard
                .friends
                .iter()
                .any(|friend| friend["id"].as_str() == Some(peer_id.as_str()));
            if !is_friend {
                continue;
            }
            for message in messages {
                if message["mine"] != json!(true) || message["delivered"] == json!(true) {
                    continue;
                }
                jobs.push((peer_id.clone(), message.clone()));
                if jobs.len() >= FLUSH_CAP {
                    break;
                }
            }
            if jobs.len() >= FLUSH_CAP {
                break;
            }
        }
        jobs
    };
    let mut delivered = Vec::new();
    for (peer_id, message) in &jobs {
        let payload = json!({
            "action": "post",
            "accountId": snapshot.account_id,
            "token": snapshot.token,
            "to": peer_id,
            "text": message["text"],
            "messageId": message["id"],
            "tsMs": message["tsMs"],
        });
        match call(client, url, &payload) {
            Err((code, _)) => {
                forget_if_rejected(store, &code);
                break;
            }
            Ok(_) => delivered.push((peer_id.clone(), message["id"].clone())),
        }
    }
    if delivered.is_empty() {
        return;
    }
    let mut guard = store.lock().expect("chat store poisoned");
    for (peer_id, id) in &delivered {
        let Some(list) = guard.threads.get_mut(peer_id) else {
            continue;
        };
        let found = list
            .iter_mut()
            .position(|entry| entry["id"].as_str() == id.as_str());
        if let Some(index) = found {
            list[index]["delivered"] = json!(true);
        }
    }
    guard.mark_dirty();
}

fn poll_relay(client: &Client, url: &str, snapshot: &Snapshot) -> Result<Value, (String, String)> {
    let presence = json!({
        "kind": snapshot.activity["kind"].as_str().unwrap_or("idle"),
        "title": snapshot.activity["title"].as_str().unwrap_or(""),
        "queuePosition": snapshot.activity["queuePosition"].as_u64().unwrap_or(0),
    });
    let payload = json!({
        "action": "poll",
        "accountId": snapshot.account_id,
        "token": snapshot.token,
        "presence": presence,
    });
    call(client, url, &payload)
}

fn apply_poll(store: &Arc<Mutex<Store>>, reply: &Value) -> Vec<String> {
    let remote_friends = reply["friends"].as_array().cloned().unwrap_or_default();
    let remote_pending = reply["pending"].as_array().cloned().unwrap_or_default();
    let inbox = reply["inbox"].as_array().cloned().unwrap_or_default();
    let mut guard = store.lock().expect("chat store poisoned");
    let friends = merge_friends(&guard.friends, &remote_friends);
    guard.friends = friends;
    guard.pending = remote_pending;
    let acknowledged = accept_inbox(&mut guard, &inbox);
    guard.connected = true;
    guard.error = String::new();
    guard.mark_dirty();
    acknowledged
}

fn ack_relay(client: &Client, url: &str, snapshot: &Snapshot, ids: &[String]) {
    if ids.is_empty() {
        return;
    }
    let payload = json!({
        "action": "ack",
        "accountId": snapshot.account_id,
        "token": snapshot.token,
        "ids": ids,
    });
    let _ = call(client, url, &payload);
}

/// The relay owns the friend graph; unread counts and join times are ours.
fn merge_friends(local: &[Value], remote: &[Value]) -> Vec<Value> {
    remote
        .iter()
        .map(|row| {
            let id = row["id"].as_str().unwrap_or("");
            let mut merged = row.clone();
            if let Some(previous) = local.iter().find(|entry| entry["id"].as_str() == Some(id)) {
                let unread = previous["unread"].clone();
                let added = previous["addedMs"].clone();
                merged["unread"] = unread;
                if merged["addedMs"].is_null() {
                    merged["addedMs"] = added;
                }
            }
            if merged["unread"].is_null() {
                merged["unread"] = json!(0);
            }
            merged
        })
        .collect()
}

/// Writes collected mail to the transcript and returns what the relay may drop.
/// A message that is already on disk is acknowledged again without being added,
/// which is what makes a lost acknowledgement harmless.
fn accept_inbox(store: &mut Store, inbox: &[Value]) -> Vec<String> {
    let mut acknowledged = Vec::new();
    for message in inbox {
        let id = message["id"].as_str().unwrap_or("").to_owned();
        let peer_id = message["from"].as_str().unwrap_or("").to_owned();
        if id.is_empty() || peer_id.is_empty() {
            continue;
        }
        let text = sanitize_text(message["text"].as_str().unwrap_or(""));
        let stamp = message["tsMs"].as_u64().unwrap_or_else(now_ms);
        let name = message["fromName"]
            .as_str()
            .unwrap_or("A friend")
            .to_owned();
        let duplicate = {
            let list = store.threads.entry(peer_id.clone()).or_default();
            let seen = list
                .iter()
                .any(|entry| entry["id"].as_str() == Some(id.as_str()));
            if !seen {
                list.push(json!({
                    "id": id,
                    "peerId": peer_id,
                    "mine": false,
                    "text": text,
                    "tsMs": stamp,
                    "delivered": true,
                }));
                if list.len() > HISTORY_CAP {
                    let overflow = list.len() - HISTORY_CAP;
                    list.drain(0..overflow);
                }
            }
            seen
        };
        acknowledged.push(id.clone());
        if duplicate {
            continue;
        }
        if let Some(index) = store.friend_index(&peer_id) {
            let unread = store.friends[index]["unread"].as_u64().unwrap_or(0) + 1;
            store.friends[index]["unread"] = json!(unread);
        }
        store.last_incoming = json!({
            "peerId": peer_id,
            "peerName": name,
            "text": text,
            "tsMs": stamp,
        });
    }
    acknowledged
}

fn settle(store: &Arc<Mutex<Store>>, path: &Path) -> String {
    let mut guard = store.lock().expect("chat store poisoned");
    if guard.take_dirty() {
        guard.save(path);
    }
    visible_signature(&guard)
}

fn fail(store: &Arc<Mutex<Store>>, path: &Path, message: &str) -> String {
    {
        let mut guard = store.lock().expect("chat store poisoned");
        if !guard.connected && guard.error == message {
            return visible_signature(&guard);
        }
        guard.connected = false;
        guard.error = message.to_owned();
        guard.mark_dirty();
    }
    settle(store, path)
}

/// Everything the shell renders, as one string. The worker compares it between
/// passes so a friend starting a game is an event, and an unchanged poll is not.
fn visible_signature(store: &Store) -> String {
    let mut parts = Vec::new();
    parts.push(format!("url={}", store.server_url));
    parts.push(format!("connected={}", store.connected));
    parts.push(format!("error={}", store.error));
    parts.push(format!("account={}", store.account_id));
    parts.push(format!("name={}", store.self_name));
    parts.push(format!("activity={}", store.activity));
    parts.push(format!("search={}", store.search));
    parts.push(format!("incoming={}", store.last_incoming));
    parts.push(format!("unread={}", store.unread_total()));
    for friend in &store.friends {
        parts.push(format!("friend={friend}"));
    }
    for entry in &store.pending {
        parts.push(format!("pending={entry}"));
    }
    for (peer, messages) in &store.threads {
        if store.friend_index(peer).is_none() {
            continue;
        }
        let delivered = messages
            .iter()
            .filter(|message| message["delivered"] == json!(true))
            .count();
        parts.push(format!("thread={peer}:{}:{delivered}", messages.len()));
    }
    parts.join("|")
}

/// A relay that does not know this account, or refuses its token, is a relay
/// whose storage started over: a redeploy that lost the database, a switch to a
/// fresh one, a different project altogether. Keeping the dead credentials
/// means every later call is refused too, so drop them and let the next tick
/// register this install again under a new id.
fn forget_if_rejected(store: &Arc<Mutex<Store>>, code: &str) -> bool {
    if code != "chat_unknown_account" && code != "chat_forbidden" {
        return false;
    }
    let mut guard = store.lock().expect("chat store poisoned");
    guard.account_id.clear();
    guard.token.clear();
    guard.registered_name.clear();
    let login = guard.self_name.clone();
    guard.credentials.remove(&login);
    guard.mark_dirty();
    true
}

/// A profile can host several OpenNOW logins, and each login is its own
/// person on the relay. Swapping the live credentials when the signed-in name
/// changes keeps every person's account, friends, and history separate;
/// without it, logging in as somebody else renamed the first person's relay
/// account and the database only ever showed whoever opened the app last.
fn adopt_login_credentials(guard: &mut Store) -> bool {
    if guard.account_owner == guard.self_name {
        return false;
    }
    let saved = guard.credentials.get(&guard.self_name).cloned();
    let (account_id, token) = saved.unwrap_or_default();
    guard.account_id = account_id;
    guard.token = token;
    if guard.account_id.is_empty() {
        guard.registered_name.clear();
    } else {
        guard.registered_name = guard.self_name.clone();
    }
    guard.account_owner = guard.self_name.clone();
    true
}

fn tick(client: &Client, store: &Arc<Mutex<Store>>, path: &Path) -> String {
    let mut snapshot = {
        let mut guard = store.lock().expect("chat store poisoned");
        if adopt_login_credentials(&mut guard) {
            guard.mark_dirty();
        }
        Snapshot {
            server_url: guard.server_url.clone(),
            account_id: guard.account_id.clone(),
            token: guard.token.clone(),
            self_name: guard.self_name.clone(),
            registered_name: guard.registered_name.clone(),
            activity: guard.activity.clone(),
        }
    };
    if snapshot.server_url.trim().is_empty() {
        let mut guard = store.lock().expect("chat store poisoned");
        let changed = guard.connected || !guard.error.is_empty();
        guard.connected = false;
        guard.error = String::new();
        if changed {
            guard.mark_dirty();
        }
        drop(guard);
        return settle(store, path);
    }
    let url = endpoint(&snapshot.server_url);
    let unnamed = snapshot.registered_name != snapshot.self_name;
    if snapshot.account_id.is_empty() || snapshot.token.is_empty() || unnamed {
        match register(client, &url, &snapshot) {
            Ok((account_id, token, name)) => {
                let mut guard = store.lock().expect("chat store poisoned");
                let saved = (account_id.clone(), token.clone());
                let login = snapshot.self_name.clone();
                guard.credentials.insert(login, saved);
                guard.account_id = account_id.clone();
                guard.token = token.clone();
                guard.registered_name = name.clone();
                guard.error = String::new();
                guard.mark_dirty();
                drop(guard);
                snapshot.account_id = account_id;
                snapshot.token = token;
                snapshot.registered_name = name;
            }
            Err((_, message)) => return fail(store, path, &message),
        }
    }
    drain_intents(client, &url, &snapshot, store);
    flush_messages(client, &url, &snapshot, store);
    match poll_relay(client, &url, &snapshot) {
        Ok(reply) => {
            let acknowledged = apply_poll(store, &reply);
            // The mail is written to this profile before the relay is told it may
            // forget it, so a crash between the two costs a duplicate, not a
            // message. Acking first would have made the relay the only copy.
            let signature = settle(store, path);
            ack_relay(client, &url, &snapshot, &acknowledged);
            signature
        }
        Err((code, message)) => {
            forget_if_rejected(store, &code);
            fail(store, path, &message)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_collapses_whitespace_and_caps_length() {
        assert_eq!(sanitize_text("  hi   there\n\n"), "hi there");
        assert_eq!(sanitize_text("   "), "");
        let wall = "a".repeat(MAX_TEXT_CHARS + 500);
        assert_eq!(sanitize_text(&wall).chars().count(), MAX_TEXT_CHARS);
        assert_eq!(sanitize_name("  Jo   Ann "), "Jo Ann");
    }

    #[test]
    fn endpoint_accepts_an_origin_or_the_function_url() {
        assert_eq!(
            endpoint("https://relay.vercel.app"),
            "https://relay.vercel.app/api/chat"
        );
        assert_eq!(
            endpoint("https://relay.vercel.app/"),
            "https://relay.vercel.app/api/chat"
        );
        assert_eq!(
            endpoint("https://relay.vercel.app/api/chat"),
            "https://relay.vercel.app/api/chat"
        );
        assert!(usable_url("HTTPS://relay.vercel.app/api/chat"));
        assert!(usable_url(""));
        assert!(!usable_url("ftp://relay.vercel.app"));
    }

    #[test]
    fn store_round_trips_through_chat_json() {
        let directory = std::env::temp_dir().join(format!("opennow-chat-test-{}", now_ms()));
        std::fs::create_dir_all(&directory).expect("test directory");
        let path = directory.join("chat.json");
        {
            let mut store = Store::load(&path);
            store.account_id = "acct-1".to_owned();
            store.token = "token-1".to_owned();
            store.self_name = "Tester".to_owned();
            store.server_url = "https://relay.vercel.app".to_owned();
            let mut friend = json!({"id":"peer-1","name":"Peer","addedMs":1,"unread":2});
            friend["presence"] = json!({"online": true, "kind": "streaming"});
            store.friends.push(friend);
            store.threads.insert(
                "peer-1".to_owned(),
                vec![json!({
                    "id": "msg-1",
                    "peerId": "peer-1",
                    "mine": false,
                    "text": "hello",
                    "tsMs": 2,
                    "delivered": true,
                })],
            );
            store.save(&path);
        }
        let loaded = Store::load(&path);
        assert_eq!(loaded.account_id, "acct-1");
        assert_eq!(loaded.token, "token-1");
        assert_eq!(loaded.self_name, "Tester");
        assert_eq!(loaded.server_url, "https://relay.vercel.app");
        assert_eq!(loaded.friends.len(), 1);
        assert_eq!(loaded.unread_total(), 2);
        assert!(loaded.friends[0]["presence"].is_null());
        let thread = loaded.threads.get("peer-1").expect("thread");
        assert_eq!(thread[0]["text"], json!("hello"));
        let _ = std::fs::remove_dir_all(&directory);
    }

    #[test]
    fn collected_mail_lands_once_and_counts_as_unread() {
        let mut store = Store::default();
        store
            .friends
            .push(json!({"id":"peer-1","name":"Peer","unread":0}));
        let inbox = vec![
            json!({"id":"m1","from":"peer-1","fromName":"Peer","text":"hi","tsMs":5}),
            json!({"id":"m1","from":"peer-1","fromName":"Peer","text":"hi","tsMs":5}),
            json!({"id":"m2","from":"peer-1","fromName":"Peer","text":" again ","tsMs":6}),
        ];
        let acknowledged = accept_inbox(&mut store, &inbox);
        assert_eq!(acknowledged.len(), 3);
        assert_eq!(store.threads.get("peer-1").expect("thread").len(), 2);
        assert_eq!(store.friends[0]["unread"], json!(2));
        assert_eq!(store.unread_total(), 2);
        assert_eq!(store.last_incoming["peerName"], json!("Peer"));
        assert_eq!(store.last_incoming["text"], json!("again"));
        let signature = visible_signature(&store);
        assert!(signature.contains("unread=2"));
    }

    #[test]
    fn merging_friends_keeps_unread_and_adopts_presence() {
        let local = vec![json!({"id":"peer-1","name":"Peer","addedMs":7,"unread":3})];
        let remote = vec![
            json!({"id":"peer-1","name":"Renamed","presence":{"kind":"queued"}}),
            json!({"id":"peer-2","name":"Second"}),
        ];
        let merged = merge_friends(&local, &remote);
        assert_eq!(merged.len(), 2);
        assert_eq!(merged[0]["name"], json!("Renamed"));
        assert_eq!(merged[0]["unread"], json!(3));
        assert_eq!(merged[0]["addedMs"], json!(7));
        assert_eq!(merged[0]["presence"]["kind"], json!("queued"));
        assert_eq!(merged[1]["unread"], json!(0));
        assert!(merged[1]["addedMs"].is_null());
    }

    #[test]
    fn a_message_is_on_disk_before_the_relay_sees_it() {
        let directory = std::env::temp_dir().join(format!("opennow-chat-send-{}", now_ms()));
        std::fs::create_dir_all(&directory).expect("test directory");
        let (events, _receiver) = mpsc::channel::<Value>();
        let service = ChatService::new(&directory, events).expect("chat service");
        service.configure("", "").expect("configure");
        {
            let mut store = service.store.lock().expect("chat store poisoned");
            store
                .friends
                .push(json!({"id":"peer-1","name":"Peer","unread":0}));
        }
        let message = service.send("peer-1", "  ready?  ").expect("send");
        assert_eq!(message["text"], json!("ready?"));
        assert_eq!(message["delivered"], json!(false));
        let written = std::fs::read_to_string(directory.join("chat.json")).expect("chat.json");
        assert!(
            written.contains("ready?"),
            "the message never reached the disk"
        );
        let state = service.state();
        assert_eq!(state["configured"], json!(false));
        assert_eq!(state["threads"]["peer-1"][0]["text"], json!("ready?"));
        let refused = service.send("peer-9", "hi").err().map(|(code, _)| code);
        assert_eq!(refused, Some("chat_not_friends".to_owned()));
        let short = service.search("a").err().map(|(code, _)| code);
        assert_eq!(short, Some("chat_query_short".to_owned()));
        drop(service);
        let _ = std::fs::remove_dir_all(&directory);
    }

    #[test]
    fn a_rejected_account_is_forgotten_so_the_next_tick_registers() {
        let store = Arc::new(Mutex::new(Store::default()));
        {
            let mut guard = store.lock().expect("chat store poisoned");
            guard.account_id = "acct-1".to_owned();
            guard.token = "token-1".to_owned();
            guard.registered_name = "Tester".to_owned();
        }
        assert!(forget_if_rejected(&store, "chat_unknown_account"));
        {
            let guard = store.lock().expect("chat store poisoned");
            assert_eq!(guard.account_id, "");
            assert_eq!(guard.token, "");
            assert_eq!(guard.registered_name, "");
        }
        assert!(!forget_if_rejected(&store, "chat_offline"));
        let guard = store.lock().expect("chat store poisoned");
        assert_eq!(guard.account_id, "");
    }

    #[test]
    fn each_opennow_login_keeps_its_own_relay_account() {
        let mut store = Store::default();
        store.credentials.insert(
            "jason.gandhi.ji".to_owned(),
            ("acct-j".to_owned(), "token-j".to_owned()),
        );
        store.credentials.insert(
            "official.mridul.pro".to_owned(),
            ("acct-m".to_owned(), "token-m".to_owned()),
        );
        store.self_name = "jason.gandhi.ji".to_owned();
        store.account_owner = "official.mridul.pro".to_owned();
        store.account_id = "acct-m".to_owned();
        store.token = "token-m".to_owned();
        store.registered_name = "official.mridul.pro".to_owned();
        assert!(adopt_login_credentials(&mut store));
        assert_eq!(store.account_id, "acct-j");
        assert_eq!(store.token, "token-j");
        assert_eq!(store.registered_name, "jason.gandhi.ji");
        assert!(!adopt_login_credentials(&mut store));
        store.self_name = "somebody.new".to_owned();
        assert!(adopt_login_credentials(&mut store));
        assert_eq!(store.account_id, "");
        assert_eq!(store.registered_name, "");
    }
}
