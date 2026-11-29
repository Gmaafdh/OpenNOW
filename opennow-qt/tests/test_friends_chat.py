"""Chat is its own system: a corner panel, a relay backend, local transcripts.

Round 11 moved chat out of the Friends tab. The conversation now lives in a
translucent panel pinned to the bottom-right corner of the shell and toggled
with Ctrl+F; the Friends tab only configures the relay, searches for accounts by
name, answers requests and shows what friends are doing. Delivery runs through
the serverless relay in `server/`, which never stores a transcript: messages are
written to this profile's `chat.json` first and inbound mail is only
acknowledged once it is on disk.

These pins keep the surface object names, the shell hosting, the store wiring,
the core protocol and the relay backend from drifting apart, which is easy to do
because none of the three layers is compiled together with the others.
"""

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
QT = ROOT / "opennow-qt"
SERVER = ROOT / "server"
SCREEN = (QT / "qml" / "desktop" / "friends" / "DesktopFriendsScreen.qml").read_text(encoding="utf-8")
PANEL_PATH = QT / "qml" / "desktop" / "shell" / "DesktopChatPanel.qml"
PANEL = PANEL_PATH.read_text(encoding="utf-8")
TOAST = (QT / "qml" / "desktop" / "shell" / "DesktopChatToast.qml").read_text(encoding="utf-8")
APP = (QT / "qml" / "desktop" / "shell" / "DesktopApp.qml").read_text(encoding="utf-8")
NAV = (QT / "qml" / "components" / "NavPill.qml").read_text(encoding="utf-8")
STORE = (QT / "qml" / "state" / "ShellStore.qml").read_text(encoding="utf-8")
CORE_MAIN = (ROOT / "native" / "opennow-core" / "src" / "main.rs").read_text(encoding="utf-8")
CORE_CHAT = (ROOT / "native" / "opennow-core" / "src" / "chat.rs").read_text(encoding="utf-8")
PROTOCOL_DOC = (ROOT / "docs" / "core-protocol.md").read_text(encoding="utf-8")
LOCALES = json.loads((ROOT / "locales" / "en.json").read_text(encoding="utf-8"))
MANIFEST = (QT / "cmake" / "QmlModule.cmake").read_text(encoding="utf-8")
WORKFLOW = (ROOT / ".github" / "workflows" / "arena-windows-exe.yml").read_text(encoding="utf-8")
RELAY_API = (SERVER / "api" / "chat.js").read_text(encoding="utf-8")
RELAY_HANDLERS = (SERVER / "lib" / "handlers.js").read_text(encoding="utf-8")
RELAY_STORE = (SERVER / "lib" / "store.js").read_text(encoding="utf-8")
RELAY_README = (SERVER / "README.md").read_text(encoding="utf-8")


class ChatPanelSurfaceTest(unittest.TestCase):
    def test_panel_exists_and_exposes_its_surface(self) -> None:
        self.assertTrue(PANEL_PATH.is_file(), "DesktopChatPanel.qml is missing")
        for name in ["desktopChatPanel", "chatPanelStatus", "chatPanelClose", "chatPanelBack",
                     "chatPanelFriends", "chatPanelThread", "chatPanelComposer", "chatPanelSend"]:
            self.assertIn(f'objectName: "{name}"', PANEL)

    def test_panel_is_transparent_and_corner_sized(self) -> None:
        # The chrome is see-through on purpose: only bubbles, rows and the
        # composer carry a fill, so the panel reads as an overlay, not a page.
        self.assertIn('color: "transparent"', PANEL)
        self.assertIn("width: DesktopTokens.px(384)", PANEL)
        self.assertIn("height: DesktopTokens.px(540)", PANEL)
        self.assertIn("visible: open", PANEL)

    def test_message_bubbles_wrap_inside_the_view(self) -> None:
        # A sent bubble hugs the right edge; capping the text from its own
        # implicit width is what keeps long messages from clipping there.
        self.assertIn("width: Math.min(implicitWidth,", PANEL)
        self.assertIn("threadView.width - DesktopTokens.px(44)", PANEL)
        self.assertIn("x: mine ? parent.width - width : 0", PANEL)

    def test_panel_follows_new_messages_and_keeps_boxes_solid(self) -> None:
        # New mail or a sent message brings the tail into view, and the bubble
        # tints are composited over the shell so the transparent chrome does
        # not make the message boxes see-through.
        self.assertIn("readonly property string lastMessageId", PANEL)
        self.assertIn('? String(thread[thread.length - 1].id || "") : ""', PANEL)
        self.assertIn("onLastMessageIdChanged", PANEL)
        self.assertIn("Qt.tint(Theme.shell,", PANEL)

    def test_panel_close_only_writes_the_store(self) -> None:
        # `open` is bound by the shell, so a local assignment here would break the
        # binding and Ctrl+F would stop reopening the panel.
        self.assertIn("ShellStore.chatPanelOpen = false", PANEL)
        self.assertNotIn("root.open = false", PANEL)
        self.assertIn("signal closed()", PANEL)
        self.assertIn("Keys.onEscapePressed: root.close()", PANEL)

    def test_panel_sends_and_reads_through_the_store(self) -> None:
        self.assertIn("ShellStore.chatSend(root.peerId, text)", PANEL)
        self.assertIn("ShellStore.chatMarkRead(", PANEL)
        self.assertIn("ShellStore.chatStatusLabel(", PANEL)
        self.assertIn('Keys.onReturnPressed: root.sendCurrent()', PANEL)

    def test_panel_reads_the_peer_the_shell_chose(self) -> None:
        # Writing peerId inside the panel breaks its binding, so opening a
        # conversation from the Friends tab while the panel is already visible
        # would silently keep showing the previous one.
        self.assertIn("readonly property string peerId: ShellStore.chatPanelPeer", PANEL)
        self.assertIsNone(re.search(r"root\.peerId\s*=[^=]", PANEL),
                          "the panel writes its own peer selection")

    def test_panel_uses_the_shipped_close_glyph(self) -> None:
        # Invented text glyphs render as boxes on Windows; the themed glyph is
        # the icon the rest of the shell closes dialogs with.
        self.assertIn('themedGlyph: "close"', PANEL)


class ChatShellHostingTest(unittest.TestCase):
    def test_shell_hosts_the_panel_in_the_bottom_right_corner(self) -> None:
        self.assertIn("DesktopChatPanel {", APP)
        block = APP[APP.index("DesktopChatPanel {"):][:520]
        self.assertIn("anchors.right: parent.right", block)
        self.assertIn("anchors.bottom: parent.bottom", block)
        self.assertIn("open: ShellStore.chatPanelOpen", block)

    def test_ctrl_f_toggles_the_panel(self) -> None:
        self.assertIn('objectName: "chatToggleShortcut"', APP)
        block = APP[APP.index('objectName: "chatToggleShortcut"') - 40:][:320]
        self.assertIn('sequence: "Ctrl+F"', block)
        self.assertIn("ShellStore.toggleChatPanel()", block)
        self.assertIn("context: Qt.ApplicationShortcut", block)

    def test_toast_makes_room_for_the_panel(self) -> None:
        self.assertIn("DesktopChatToast {", APP)
        self.assertIn('objectName: "desktopChatToast"', APP)
        toast = APP[APP.index('objectName: "desktopChatToast"') - 40:][:520]
        self.assertIn("anchors.rightMargin: ShellStore.chatPanelOpen", toast)
        self.assertIn("DesktopTokens.px(384)", toast)

    def test_message_toast_still_has_its_handlers(self) -> None:
        self.assertIn("function onChatMessageReceived(peerName, preview)", TOAST)
        self.assertIn("function onChatFriendRequestReceived(peerName)", TOAST)

    def test_nav_pill_shows_the_unread_badge(self) -> None:
        self.assertIn('visible: modelData.route === "friends" && ShellStore.chatUnread > 0', NAV)

    def test_new_qml_files_are_in_the_module_manifest(self) -> None:
        # An unlisted QML file packages fine but fails at runtime with
        # "DesktopChatPanel is not a type", which takes the whole shell down.
        for entry in ["qml/desktop/shell/DesktopChatPanel.qml",
                      "qml/desktop/shell/DesktopChatToast.qml",
                      "qml/desktop/friends/DesktopFriendsScreen.qml"]:
            self.assertIn(entry, MANIFEST)


class FriendsScreenTest(unittest.TestCase):
    def test_friends_screen_configures_searches_and_answers(self) -> None:
        for name in ["desktopFriendsScreen", "chatServerField", "chatServerSave",
                     "chatServerStatus", "friendSearchField", "friendSearchButton",
                     "chatSearchResults", "chatSearchAdd", "chatPendingList",
                     "chatRequestAccept", "chatRequestDecline", "friendsList",
                     "friendActivity", "friendMessageButton", "friendRemoveButton"]:
            self.assertIn(f'objectName: "{name}"', SCREEN)
        self.assertIn("ShellStore.chatConfigure(", SCREEN)
        self.assertIn("ShellStore.chatSearch(", SCREEN)
        self.assertIn("ShellStore.chatRequestFriend(", SCREEN)
        self.assertIn("ShellStore.chatRespond(", SCREEN)
        self.assertIn("ShellStore.chatRemoveFriend(", SCREEN)

    def test_friends_screen_no_longer_hosts_a_conversation(self) -> None:
        # The thread moved to the corner panel; a second composer here would send
        # the same message twice and read as a regression.
        for name in ["chatThread", "chatComposer", "chatSend", "chatPeerList",
                     "addFriendButton", "friendEndpointField"]:
            self.assertNotIn(f'objectName: "{name}"', SCREEN)
        self.assertNotIn("ShellStore.chatSend(", SCREEN)
        self.assertIn("ShellStore.openChatWith(", SCREEN)

    def test_friends_screen_advertises_the_shortcut(self) -> None:
        self.assertIn("Press Ctrl+F anywhere in OpenNOW", SCREEN)

    def test_presence_reads_as_online_or_offline_with_activity(self) -> None:
        self.assertIn("modelData.presence.online === true", SCREEN)
        self.assertIn('modelData.presence.kind === "queued"', SCREEN)
        self.assertIn("ShellStore.chatStatusLabel(modelData)", SCREEN)


class ShellStoreChatTest(unittest.TestCase):
    def test_store_keeps_state_and_panel_selection(self) -> None:
        for declaration in ["property var chatState: ({})",
                            "property bool chatPanelOpen: false",
                            "property string chatPanelPeer: \"\"",
                            "readonly property int chatUnread",
                            "readonly property var chatFriends",
                            "readonly property var chatPending",
                            "readonly property var chatSearchState",
                            "readonly property string chatServerUrl",
                            "readonly property bool chatConnected"]:
            self.assertIn(declaration, STORE)

    def test_store_exposes_the_chat_actions(self) -> None:
        for function in ["function chatStart()", "function chatConfigure(url)",
                         "function chatSearch(query)", "function chatSend(peerId, text)",
                         "function chatRequestFriend(peerId, name)",
                         "function chatRespond(peerId, accept)",
                         "function chatRemoveFriend(peerId)", "function chatMarkRead(peerId)",
                         "function publishChatPresence()", "function chatStatusLabel(friend)",
                         "function openChatWith(peerId)", "function toggleChatPanel()",
                         "function acceptChatState(state)"]:
            self.assertIn(function, STORE)

    def test_store_requests_the_relay_methods(self) -> None:
        for method in ["chat.start", "chat.configure", "chat.search", "chat.send",
                       "chat.request", "chat.respond", "chat.remove", "chat.markRead",
                       "chat.presence"]:
            self.assertIn(f'CoreClient.request("{method}"', STORE)

    def test_presence_is_published_on_a_timer(self) -> None:
        # Friends only see a stale "in queue" if publishing stops, and the queue
        # position changes while nothing else in the shell does.
        self.assertIn("property Timer chatPresenceTimer: Timer {", STORE)
        block = STORE[STORE.index("property Timer chatPresenceTimer"):][:260]
        self.assertIn("interval: 15000", block)
        self.assertIn("repeat: true", block)
        self.assertIn("triggeredOnStart: true", block)
        self.assertIn("root.publishChatPresence()", block)

    def test_presence_labels_cover_queue_and_game(self) -> None:
        self.assertIn('qsTr("Playing %1")', STORE)
        self.assertIn('qsTr("In queue for %1 at %2")', STORE)
        self.assertIn('qsTr("Starting %1")', STORE)
        self.assertIn('qsTr("Offline")', STORE)

    def test_presence_is_only_republished_when_it_moves(self) -> None:
        self.assertIn('property string chatPresenceKey: ""', STORE)
        publish = STORE[STORE.index("function publishChatPresence()"):][:900]
        self.assertIn('const key = kind + "|" + title', publish)
        self.assertIn("if (key === chatPresenceKey && position === chatPresencePosition)", publish)
        # A core restart forgets the activity, so the name handshake has to make
        # the next tick say it again or friends see us doing nothing.
        start = STORE[STORE.index("function chatStart()"):][:420]
        self.assertIn('chatPresenceKey = ""', start)

    def test_requests_that_were_already_waiting_are_not_announced(self) -> None:
        self.assertIn("property bool chatRequestsSeeded: false", STORE)
        accepted = STORE[STORE.index("function acceptChatState(state)"):][:1400]
        self.assertIn("if (chatRequestsSeeded && chatKnownRequests.indexOf(", accepted)
        self.assertIn("chatRequestsSeeded = true", accepted)

    def test_incoming_state_routes_to_the_toast_signals(self) -> None:
        self.assertIn("signal chatMessageReceived(string peerName, string preview)", STORE)
        self.assertIn("signal chatFriendRequestReceived(string peerName)", STORE)
        self.assertIn('name === "chat.changed"', STORE)


class ChatCoreTest(unittest.TestCase):
    def test_core_exposes_the_chat_methods(self) -> None:
        for method in ['"chat.state"', '"chat.start"', '"chat.configure"', '"chat.search"',
                       '"chat.request"', '"chat.respond"', '"chat.remove"', '"chat.send"',
                       '"chat.markRead"', '"chat.presence"']:
            self.assertIn(method, CORE_MAIN)
        self.assertIn('"chat.v2"', CORE_MAIN)
        self.assertNotIn('"chat.v1"', CORE_MAIN)

    def test_core_talks_to_a_relay_not_to_peers(self) -> None:
        # Round 10 dialled each friend's host:port directly, which never worked
        # across NAT and made the app print an address nobody could use.
        self.assertIn('"opennow-chat-relay"', CORE_CHAT)
        self.assertIn("const POLL_INTERVAL_MS: u64 = 4_000;", CORE_CHAT)
        self.assertIn("fn endpoint(server_url: &str) -> String", CORE_CHAT)
        self.assertNotIn("TcpListener::bind", CORE_CHAT)
        self.assertNotIn("opennow-chat-peers", CORE_CHAT)
        for action in ['"action": "register"', '"action": "poll"', '"action": "ack"',
                       '"action": "post"']:
            self.assertIn(action, CORE_CHAT)

    def test_transcript_is_written_locally_before_the_relay_sees_it(self) -> None:
        self.assertIn('"version": 2,', CORE_CHAT)
        self.assertIn('"threads": threads,', CORE_CHAT)
        self.assertIn('self.persist();', CORE_CHAT)
        # Outbound mail is queued in the local thread and only posted by the
        # worker, so a message survives a relay that is down.
        self.assertIn('"delivered": false,', CORE_CHAT)
        self.assertIn("fn flush_messages(", CORE_CHAT)

    def test_inbound_mail_is_acknowledged_after_it_is_on_disk(self) -> None:
        tick = CORE_CHAT[CORE_CHAT.index("fn tick("):]
        self.assertLess(tick.index("let signature = settle(store, path);"), tick.index("ack_relay("))
        self.assertIn("fn accept_inbox(", CORE_CHAT)

    def test_presence_is_validated_before_it_is_published(self) -> None:
        self.assertIn("pub fn presence(&self, params: &Value) -> Value", CORE_CHAT)
        self.assertIn('"streaming" | "queued" | "starting" => kind.to_owned(),', CORE_CHAT)

    def test_a_rejected_account_is_forgotten_and_reregistered(self) -> None:
        # A relay whose storage started over refuses the old account id; keeping
        # it would mean every later call is refused too.
        self.assertIn("fn forget_if_rejected(", CORE_CHAT)
        self.assertIn('code != "chat_unknown_account" && code != "chat_forbidden"', CORE_CHAT)

    def test_each_opennow_login_keeps_its_own_relay_account(self) -> None:
        # Switching logins on one PC must not rename the first person's relay
        # account, or the database only shows whoever opened the app last.
        self.assertIn("fn adopt_login_credentials(", CORE_CHAT)
        self.assertIn("credentials: BTreeMap<String, (String, String)>", CORE_CHAT)
        self.assertIn('"accountOwner": self.account_owner.clone()', CORE_CHAT)

    def test_core_ships_unit_tests_for_the_relay_client(self) -> None:
        self.assertIn("mod tests {", CORE_CHAT)
        for test in ["fn endpoint_accepts_an_origin_or_the_function_url()",
                     "fn store_round_trips_through_chat_json()",
                     "fn collected_mail_lands_once_and_counts_as_unread()",
                     "fn a_message_is_on_disk_before_the_relay_sees_it()"]:
            self.assertIn(test, CORE_CHAT)


class ChatRelayBackendTest(unittest.TestCase):
    def test_relay_layout_deploys_to_vercel(self) -> None:
        for relative in ["api/chat.js", "lib/handlers.js", "lib/store.js", "vercel.json",
                         "package.json", "tests/chat.test.mjs", "README.md"]:
            self.assertTrue((SERVER / relative).is_file(), f"server/{relative} is missing")
        self.assertIn("export default async function handler(req, res)", RELAY_API)
        self.assertIn('"api/chat.js"', (SERVER / "vercel.json").read_text(encoding="utf-8"))
        self.assertIn("Vercel", RELAY_README)

    def test_relay_answers_every_action_the_client_sends(self) -> None:
        for action in ['case "ping":', 'case "register":', 'case "search":',
                       'case "request":', 'case "respond":', 'case "post":',
                       'case "poll":', 'case "ack":', 'case "remove":']:
            self.assertIn(action, RELAY_HANDLERS)

    def test_relay_cors_lets_any_client_reach_it(self) -> None:
        self.assertIn('"access-control-allow-origin": "*"', RELAY_API)
        self.assertIn('if (req.method === "OPTIONS") return res.status(204).end();', RELAY_API)

    def test_relay_keeps_mail_until_it_is_acknowledged(self) -> None:
        # Deleting on poll would make the relay the store of record and lose any
        # message a client failed to write.
        self.assertIn("return ok({ remaining: account.inbox.length });", RELAY_HANDLERS)
        self.assertIn("if (!target.inbox.some((message) => String(message.id) === messageId))",
                      RELAY_HANDLERS)
        # The relay keeps undelivered mail, never a conversation: both PCs are the
        # store of record, so nothing here may grow a thread or a history key.
        self.assertNotIn("threads", RELAY_HANDLERS)
        self.assertIn("Message history is NOT kept here", RELAY_HANDLERS)

    def test_relay_state_survives_a_cold_function(self) -> None:
        self.assertIn("UPSTASH_REDIS_REST_URL", RELAY_STORE)
        self.assertIn("UPSTASH_REDIS_REST_TOKEN", RELAY_STORE)
        self.assertIn('return redisUrl() && redisToken() ? "redis" : "memory";', RELAY_STORE)

    def test_relay_caps_what_one_account_can_hold(self) -> None:
        for constant in ["const INBOX_CAP = 200;", "const FRIENDS_CAP = 400;",
                         "const PENDING_CAP = 100;", "const INDEX_CAP = 4000;",
                         "const SEARCH_LIMIT = 20;", "const MAX_TEXT_CHARS = 2000;",
                         "const PRESENCE_TTL_SECONDS = 45;"]:
            self.assertIn(constant, RELAY_HANDLERS)

    def test_relay_searches_by_account_name(self) -> None:
        self.assertIn("chat_query_short", RELAY_HANDLERS)
        self.assertIn('case "search":', RELAY_HANDLERS)

    def test_relay_bounds_a_hanging_storage_backend(self) -> None:
        # Without a deadline a stalled storage call gets the function killed at
        # Vercel's own limit, and the client reads that as "server unreachable".
        self.assertIn("OPENNOW_CHAT_DEADLINE_MS", RELAY_API)
        self.assertIn("Promise.race([handle(body), deadline])", RELAY_API)
        self.assertIn("clearTimeout(timer)", RELAY_API)

    def test_ci_runs_the_relay_suite(self) -> None:
        self.assertIn("node --test server/tests/chat.test.mjs", WORKFLOW)


class ChatProtocolDocTest(unittest.TestCase):
    def test_protocol_doc_covers_the_chat_methods(self) -> None:
        self.assertIn("### Friends chat (`chat.v2`)", PROTOCOL_DOC)
        for method in ["`chat.state`", "`chat.configure`", "`chat.search`", "`chat.request`",
                       "`chat.respond`", "`chat.remove`", "`chat.send`", "`chat.markRead`",
                       "`chat.presence`"]:
            self.assertIn(method, PROTOCOL_DOC)
        # The two rules that keep the relay from becoming the store of record.
        self.assertIn("The relay keeps no transcript.", PROTOCOL_DOC)
        self.assertIn("acknowledged with `ack`", PROTOCOL_DOC)


class ChatTranslationsTest(unittest.TestCase):
    def test_chat_strings_are_translated(self) -> None:
        values = set(LOCALES["desktopQt"].values())
        for text in ["Chat", "Back to friends", "Close chat", "Chat server",
                     "Search by account name", "Wants to chat with you", "Playing %1",
                     "In a game", "Starting a session", "Write a message…",
                     "Message from %1", "No messages yet. Say hi!",
                     "Connected as %1", "https://your-app.vercel.app/api/chat"]:
            self.assertIn(text, values)


if __name__ == "__main__":
    unittest.main()
