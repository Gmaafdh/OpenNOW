"""Pins for the social round: home friends rail, profile pages, relay
usernames, bios, playtime and profile pictures that follow the account."""

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVER = ROOT / "server"
CORE = ROOT / "native" / "opennow-core" / "src"
QML = ROOT / "opennow-qt" / "qml"

HANDLERS = (SERVER / "lib" / "handlers.js").read_text(encoding="utf-8")
CHAT = (CORE / "chat.rs").read_text(encoding="utf-8")
MAIN = (CORE / "main.rs").read_text(encoding="utf-8")
STORE = (QML / "state" / "ShellStore.qml").read_text(encoding="utf-8")
APP = (QML / "desktop" / "shell" / "DesktopApp.qml").read_text(encoding="utf-8")
HOME = (QML / "desktop" / "home" / "DesktopHomeScreen.qml").read_text(encoding="utf-8")
RAIL = (QML / "desktop" / "home" / "DesktopHomeFriendsRail.qml").read_text(encoding="utf-8")
CAROUSEL = (QML / "desktop" / "home" / "DesktopHomeHeroCarousel.qml").read_text(encoding="utf-8")
AVATAR = (QML / "desktop" / "components" / "DesktopChatAvatar.qml").read_text(encoding="utf-8")
PROFILE = (QML / "desktop" / "profile" / "DesktopProfileScreen.qml").read_text(encoding="utf-8")
PANEL = (QML / "desktop" / "shell" / "DesktopChatPanel.qml").read_text(encoding="utf-8")
FRIENDS = (QML / "desktop" / "friends" / "DesktopFriendsScreen.qml").read_text(encoding="utf-8")
CMAKE = (ROOT / "opennow-qt" / "cmake" / "QmlModule.cmake").read_text(encoding="utf-8")
CONTROLLER = (ROOT / "opennow-qt" / "src" / "app" / "AppController.cpp").read_text(encoding="utf-8")
DOC = (ROOT / "docs" / "core-protocol.md").read_text(encoding="utf-8")
LOCALES = json.loads((ROOT / "locales" / "en.json").read_text(encoding="utf-8"))


class RelayProfileTest(unittest.TestCase):
    def test_relay_serves_profiles_rename_and_pictures(self) -> None:
        for action in ["rename", "setProfile", "setAvatar", "avatar", "profile"]:
            self.assertIn(f'case "{action}":', HANDLERS)
        self.assertIn("chat_name_taken", HANDLERS)
        self.assertIn("opennow:chat:avatar:", HANDLERS)
        for cap in ["MAX_BIO_CHARS", "MAX_AVATAR_CHARS", "MAX_STATS_TITLES"]:
            self.assertIn(cap, HANDLERS)

    def test_names_are_unique_per_relay(self) -> None:
        # Both a brand-new register and a rename must refuse a held name, or
        # searching by name could answer with two different people; the core
        # knows the code so a fresh install can retry with a suffix.
        self.assertEqual(HANDLERS.count("chat_name_taken"), 2)
        self.assertIn("chat_name_taken", CHAT)


class CoreProfileTest(unittest.TestCase):
    def test_core_tracks_playtime_and_pictures(self) -> None:
        for needle in ["fn base64_encode", "fn local_path", "fn push_pending_avatar",
                       "pub fn rename", "pub fn set_bio", "pub fn publish_stats",
                       "pub fn fetch_avatar", "pub fn fetch_profile"]:
            self.assertIn(needle, CHAT)
        self.assertIn('"avatarRev"', CHAT)
        self.assertIn("last_stream_ms", CHAT)

    def test_dispatch_exposes_the_profile_methods(self) -> None:
        for method in ["chat.rename", "chat.setProfile", "chat.publishStats",
                       "chat.setAvatar", "chat.fetchAvatar", "chat.fetchProfile"]:
            self.assertIn(f'"{method}"', MAIN)

    def test_protocol_doc_covers_profiles(self) -> None:
        self.assertIn("chat.rename", DOC)
        self.assertIn("chat.fetchProfile", DOC)


class ShellSocialSurfaceTest(unittest.TestCase):
    def test_shell_helpers_exist(self) -> None:
        for fn in ["function chatRename", "function chatSetBio", "function chatPublishStats",
                   "function chatSetAvatar", "function chatFetchAvatar",
                   "function chatFetchProfile", "function chatAvatarSource",
                   "function chatTopStats", "function chatFormatSeconds",
                   "function openProfile"]:
            self.assertIn(fn, STORE)
        self.assertIn("property Timer chatStatsTimer", STORE)

    def test_existing_profile_picture_becomes_the_official_one(self) -> None:
        # A picture set on any device before the relay existed is grabbed at
        # relay size and uploaded once, the first time a state without a face
        # arrives; the shell downscales so size and format cannot kill it.
        self.assertIn("signal faceGrabRequested", STORE)
        self.assertIn("function chatSetAvatarData", STORE)
        self.assertIn("requestFaceGrab(face)", STORE)
        self.assertIn("grabToImage", APP)
        self.assertIn("pub fn set_avatar_data", CHAT)
        self.assertIn('"chat.setAvatarData"', MAIN)

    def test_profile_open_cannot_fail_silently(self) -> None:
        # If the C++ route validator ever refuses again, the shell flips the
        # content route itself, so a dead button cannot come back.
        self.assertIn("signal profileOpenRequested", STORE)
        self.assertIn('root.contentRoute = "profile"', APP)

    def test_own_face_uses_the_account_id(self) -> None:
        # Your own faces are stored under your account id, not under "".
        self.assertIn("chatState.accountId", STORE)

    def test_own_profile_is_reachable(self) -> None:
        # The rename and bio controls live on your own page, so the page must
        # be openable without knowing anybody else's id.
        self.assertIn("objectName: \"homeFriendsRailYou\"", RAIL)
        self.assertIn("objectName: \"profileOwnPageButton\"", PROFILE)
        self.assertIn('ShellStore.openProfile("")', RAIL)

    def test_home_is_a_launcher_page_without_the_friends_column(self) -> None:
        # The friends column left the home page; a launcher hero carousel and
        # a scrolling favourites shelf carry it, over a blurred ambient layer.
        self.assertNotIn("DesktopHomeFriendsRail {", HOME)
        self.assertIn('objectName: "homeHeroCarousel"', CAROUSEL)
        self.assertIn('objectName: "homeFavoritesRow"', HOME)
        self.assertIn('objectName: "homeAmbientBlur"', HOME)
        # Home shelves wear the library card, so both pages share one tile UI.
        self.assertIn("DesktopLibraryCard {", HOME)
        self.assertNotIn("DesktopHomePoster {", HOME)

    def test_route_is_registered_where_navigation_is_validated(self) -> None:
        # navigate() refuses anything outside the C++ route list, which is
        # exactly why the profile page once opened into nothing at all.
        routes = CONTROLLER.split("const QStringList &AppController::routes()", 1)[1]
        self.assertIn('u"profile"_s', routes.split("}", 1)[0])

    def test_profile_page_and_route_exist(self) -> None:
        self.assertIn('if (value === "profile") return profileComponent', APP)
        self.assertIn("DesktopProfileScreen {}", APP)
        for name in ["desktopProfileScreen", "profileFace", "profileBioField",
                     "profileNameSave", "profileMessageButton", "profileFacePicker"]:
            self.assertIn(f'objectName: "{name}"', PROFILE)

    def test_faces_show_up_where_friends_are_listed(self) -> None:
        for surface in [RAIL, PANEL, FRIENDS, PROFILE]:
            self.assertIn("DesktopChatAvatar {", surface)
        self.assertIn("objectName: \"desktopChatAvatar\"", AVATAR)

    def test_new_screens_are_registered_with_the_qml_module(self) -> None:
        for entry in ["qml/desktop/components/DesktopChatAvatar.qml",
                      "qml/desktop/home/DesktopHomeFriendsRail.qml",
                      "qml/desktop/home/DesktopHomeHeroCarousel.qml",
                      "qml/desktop/profile/DesktopProfileScreen.qml"]:
            self.assertIn(entry, CMAKE)

    def test_locale_covers_the_social_strings(self) -> None:
        table = LOCALES["desktopQt"]
        for index in range(277, 301):
            self.assertIn(f"s_{index:04d}", table)
        self.assertEqual(table["s_0298"], "Just started")


if __name__ == "__main__":
    unittest.main()
