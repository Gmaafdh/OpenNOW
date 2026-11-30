pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import OpenNOW

// A person's page: face, bio, playtime and friends. With no peer id it is
// your own page, and the editing controls appear.
FocusScope {
    id: root
    objectName: "desktopProfileScreen"

    readonly property string peerId: ShellStore.profilePeerId
    readonly property bool own: peerId === ""
    readonly property var remote: ShellStore.chatProfileView
    readonly property var view: remote && String(remote.id || "") !== "" ? remote : localView()
    readonly property var stats: view && view.stats ? view.stats : ({})
    readonly property var topStats: ShellStore.chatTopStats(stats, 6)
    readonly property real maxSeconds: topStats.length > 0 ? Number(topStats[0].seconds || 0) : 0

    function localView() {
        return {
            id: "",
            name: ShellStore.chatOwnName !== "" ? ShellStore.chatOwnName : ShellStore.chatName(),
            bio: ShellStore.chatBio,
            stats: ShellStore.chatStats,
            friends: [],
            createdAtMs: 0,
            presence: null,
        }
    }

    anchors.fill: parent
    clip: true
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Profile")

    onPeerIdChanged: refresh()
    Component.onCompleted: {
        refresh()
        enterAnimation.start()
    }

    function refresh() {
        ShellStore.chatFetchProfile(root.peerId)
        if (root.peerId !== "" && ShellStore.chatAvatarSource(root.peerId) === "")
            ShellStore.chatFetchAvatar(root.peerId)
    }

    SequentialAnimation {
        id: enterAnimation
        PauseAnimation { duration: 40 }
        ParallelAnimation {
            NumberAnimation { target: heroSection; property: "opacity"; from: 0; to: 1; duration: 260 }
            NumberAnimation { target: heroSection; property: "y"; from: 12; to: 0; duration: 260; easing.type: Easing.OutCubic }
        }
        ParallelAnimation {
            NumberAnimation { target: bioSection; property: "opacity"; from: 0; to: 1; duration: 240 }
            NumberAnimation { target: statsSection; property: "opacity"; from: 0; to: 1; duration: 240 }
        }
        ParallelAnimation {
            NumberAnimation { target: friendsSection; property: "opacity"; from: 0; to: 1; duration: 240 }
            NumberAnimation { target: friendsSection; property: "y"; from: 10; to: 0; duration: 240; easing.type: Easing.OutCubic }
        }
    }

    FileDialog {
        id: facePicker
        objectName: "profileFacePicker"
        title: qsTr("Choose a profile picture")
        nameFilters: [qsTr("Pictures") + " (*.png *.jpg *.jpeg *.gif *.webp)"]
        onAccepted: ShellStore.requestFaceGrab(String(selectedFile))
    }

    Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: Math.max(height, column.implicitHeight + 40)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: column
            x: DesktopTokens.px(28)
            y: DesktopTokens.px(22)
            width: parent.width - DesktopTokens.px(56)
            spacing: DesktopTokens.px(18)

            // ── hero ────────────────────────────────────────────────────
            Item {
                id: heroSection
                width: parent.width
                height: DesktopTokens.px(132)

                Item {
                    id: flare
                    width: DesktopTokens.px(116)
                    height: DesktopTokens.px(116)
                    x: 0
                    y: DesktopTokens.px(8)

                    Rectangle {
                        anchors.centerIn: parent
                        width: DesktopTokens.px(112)
                        height: DesktopTokens.px(112)
                        radius: width / 2
                        color: "transparent"
                        border.width: 2
                        border.color: DesktopTokens.mint
                        opacity: 0.7
                        SequentialAnimation on scale {
                            loops: Animation.Infinite
                            NumberAnimation { from: 1.0; to: 1.07; duration: 1600; easing.type: Easing.InOutSine }
                            NumberAnimation { from: 1.07; to: 1.0; duration: 1600; easing.type: Easing.InOutSine }
                        }
                    }

                    Item {
                        id: orbit
                        anchors.centerIn: parent
                        width: DesktopTokens.px(116)
                        height: DesktopTokens.px(116)
                        RotationAnimator on rotation {
                            from: 0
                            to: 360
                            duration: 14000
                            loops: Animation.Infinite
                        }
                        Repeater {
                            model: 6
                            Rectangle {
                                width: 4
                                height: 4
                                radius: 2
                                color: DesktopTokens.mint
                                opacity: 0.35 + 0.1 * index
                                x: orbit.width / 2 + Math.cos(index * Math.PI / 3) * orbit.width / 2 - 2
                                y: orbit.height / 2 + Math.sin(index * Math.PI / 3) * orbit.height / 2 - 2
                            }
                        }
                    }

                    DesktopChatAvatar {
                        objectName: "profileFace"
                        anchors.centerIn: parent
                        width: DesktopTokens.px(96)
                        height: DesktopTokens.px(96)
                        peerId: root.own ? "" : root.peerId
                        name: String(root.view.name || "")
                    }
                }

                Column {
                    anchors.left: flare.right
                    anchors.leftMargin: DesktopTokens.px(20)
                    anchors.top: parent.top
                    anchors.topMargin: DesktopTokens.px(10)
                    width: parent.width - flare.width - DesktopTokens.px(40)
                    spacing: 6

                    Row {
                        spacing: 10

                        Text {
                            text: String(root.view.name || qsTr("OpenNOW player"))
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.displayFont
                            font.pixelSize: DesktopTokens.px(24)
                            font.weight: Font.ExtraBold
                        }
                        Text {
                            visible: root.view.createdAtMs > 0
                            text: qsTr("Member since %1").arg(
                                Qt.formatDate(new Date(Number(root.view.createdAtMs || 0)), Qt.DefaultLocaleShortDate))
                            color: DesktopTokens.textFaint
                            font.family: DesktopTokens.monoFont
                            font.pixelSize: DesktopTokens.px(11)
                        }
                    }

                    Text {
                        objectName: "profileStatus"
                        text: root.view.presence
                            ? ShellStore.chatStatusLabel({presence: root.view.presence, name: root.view.name})
                            : ShellStore.chatStatusLabel({presence: null, name: root.view.name})
                        color: DesktopTokens.textMuted
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                    }

                    Row {
                        visible: root.topStats.length > 0
                        spacing: 6

                        Rectangle {
                            width: childrenRect.width + DesktopTokens.px(16)
                            height: DesktopTokens.px(22)
                            radius: 11
                            color: Qt.tint(Theme.shell, DesktopTokens.raisedStrong)

                            Text {
                                anchors.centerIn: parent
                                text: qsTr("Favourite: %1").arg(String(root.topStats[0].title || ""))
                                color: DesktopTokens.mint
                                font.family: DesktopTokens.bodyFont
                                font.pixelSize: DesktopTokens.px(11)
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    Row {
                        visible: !root.own
                        spacing: 8

                        DesktopButton {
                            objectName: "profileMessageButton"
                            height: DesktopTokens.px(30)
                            text: qsTr("Message")
                            primary: true
                            cornerRadius: 10
                            onClicked: ShellStore.openChatWith(root.peerId)
                        }
                        DesktopButton {
                            objectName: "profileOwnPageButton"
                            height: DesktopTokens.px(30)
                            text: qsTr("View your profile")
                            cornerRadius: 10
                            onClicked: ShellStore.openProfile("")
                        }
                    }
                }
            }

            // ── bio (and the own-page controls) ─────────────────────────
            Column {
                id: bioSection
                width: parent.width
                spacing: 8

                Text {
                    text: qsTr("About")
                    color: DesktopTokens.textHigh
                    font.family: DesktopTokens.displayFont
                    font.pixelSize: DesktopTokens.px(15)
                    font.weight: Font.ExtraBold
                }

                Text {
                    visible: !root.own || bioEdit.visible === false
                    width: parent.width
                    text: String(root.view.bio || "") !== ""
                        ? String(root.view.bio || "")
                        : (root.own ? qsTr("Nothing here yet — write a line about yourself.") : "")
                    color: DesktopTokens.textMuted
                    font.family: DesktopTokens.bodyFont
                    font.pixelSize: DesktopTokens.px(13)
                    wrapMode: Text.WordWrap
                }

                Column {
                    id: bioEdit
                    visible: root.own
                    width: parent.width
                    spacing: 8

                    TextArea {
                        id: bioField
                        objectName: "profileBioField"
                        width: parent.width
                        height: DesktopTokens.px(64)
                        text: ShellStore.chatBio
                        placeholderText: qsTr("A short bio, up to 240 characters")
                        placeholderTextColor: DesktopTokens.textFaint
                        color: DesktopTokens.textHigh
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(13)
                        wrapMode: TextEdit.WordWrap
                        background: Rectangle {
                            radius: 12
                            color: Qt.tint(Theme.shell, DesktopTokens.raised)
                            border.width: bioField.activeFocus ? 2 : 1
                            border.color: bioField.activeFocus
                                ? DesktopTokens.focus : DesktopTokens.seam
                        }
                    }

                    Row {
                        spacing: 8

                        DesktopButton {
                            objectName: "profileBioSave"
                            height: DesktopTokens.px(30)
                            text: qsTr("Save bio")
                            primary: true
                            cornerRadius: 10
                            enabled: bioField.text.trim() !== ShellStore.chatBio
                            onClicked: ShellStore.chatSetBio(bioField.text)
                        }
                        DesktopButton {
                            objectName: "profileFacePick"
                            height: DesktopTokens.px(30)
                            text: qsTr("Choose picture…")
                            cornerRadius: 10
                            onClicked: facePicker.open()
                        }
                        DesktopButton {
                            objectName: "profileFaceHouse"
                            height: DesktopTokens.px(30)
                            text: qsTr("Use my OpenNOW picture")
                            cornerRadius: 10
                            onClicked: {
                                const user = ShellStore.authSession && ShellStore.authSession.user
                                    ? ShellStore.authSession.user : ""
                                ShellStore.requestFaceGrab(ShellStore.customProfileImageFor(user))
                            }
                        }
                    }

                    Row {
                        spacing: 8

                        TextField {
                            id: nameField
                            objectName: "profileNameField"
                            width: DesktopTokens.px(220)
                            height: DesktopTokens.px(30)
                            placeholderText: qsTr("New username")
                            placeholderTextColor: DesktopTokens.textFaint
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(13)
                            background: Rectangle {
                                radius: 10
                                color: Qt.tint(Theme.shell, DesktopTokens.raised)
                                border.width: nameField.activeFocus ? 2 : 1
                                border.color: nameField.activeFocus
                                    ? DesktopTokens.focus : DesktopTokens.seam
                            }
                        }
                        DesktopButton {
                            objectName: "profileNameSave"
                            height: DesktopTokens.px(30)
                            text: qsTr("Change name")
                            cornerRadius: 10
                            enabled: nameField.text.trim().length >= 2
                            onClicked: ShellStore.chatRename(nameField.text)
                        }
                    }

                    Text {
                        visible: ShellStore.chatError !== ""
                        text: ShellStore.chatError
                        color: DesktopTokens.flightDeclined
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(11)
                    }
                }
            }

            // ── playtime ────────────────────────────────────────────────
            Column {
                id: statsSection
                width: parent.width
                spacing: 8

                Text {
                    text: qsTr("Playtime")
                    color: DesktopTokens.textHigh
                    font.family: DesktopTokens.displayFont
                    font.pixelSize: DesktopTokens.px(15)
                    font.weight: Font.ExtraBold
                }

                Text {
                    visible: root.topStats.length === 0
                    text: qsTr("No playtime yet — stream a game and it lands here.")
                    color: DesktopTokens.textFaint
                    font.family: DesktopTokens.bodyFont
                    font.pixelSize: DesktopTokens.px(12)
                }

                Repeater {
                    model: root.topStats

                    delegate: Item {
                        required property var modelData
                        width: parent.width
                        height: DesktopTokens.px(30)

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            spacing: 10

                            Column {
                                width: parent.width * 0.45
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4

                                Text {
                                    width: parent.width
                                    text: String(modelData.title || "")
                                    color: DesktopTokens.textHigh
                                    font.family: DesktopTokens.bodyFont
                                    font.pixelSize: DesktopTokens.px(12)
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                                Rectangle {
                                    width: Math.max(2, parent.width
                                        * (Number(modelData.seconds || 0) / Math.max(1, root.maxSeconds)))
                                    height: 3
                                    radius: 2
                                    color: DesktopTokens.mint
                                    Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                                }
                            }

                            Text {
                                text: ShellStore.chatFormatSeconds(modelData.seconds)
                                color: DesktopTokens.textMuted
                                font.family: DesktopTokens.monoFont
                                font.pixelSize: DesktopTokens.px(11)
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }
                }
            }

            // ── friends ─────────────────────────────────────────────────
            Column {
                id: friendsSection
                width: parent.width
                spacing: 8

                Text {
                    text: qsTr("Friends")
                    color: DesktopTokens.textHigh
                    font.family: DesktopTokens.displayFont
                    font.pixelSize: DesktopTokens.px(15)
                    font.weight: Font.ExtraBold
                }

                Text {
                    visible: !(root.view.friends && root.view.friends.length > 0)
                    text: qsTr("No friends on this relay yet.")
                    color: DesktopTokens.textFaint
                    font.family: DesktopTokens.bodyFont
                    font.pixelSize: DesktopTokens.px(12)
                }

                Flow {
                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: root.view.friends || []

                        delegate: Rectangle {
                            required property var modelData
                            width: row.implicitWidth + DesktopTokens.px(24)
                            height: DesktopTokens.px(30)
                            radius: 15
                            color: Qt.tint(Theme.shell, chipArea.containsMouse
                                ? DesktopTokens.raisedStrong : DesktopTokens.raised)
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Row {
                                id: row
                                anchors.centerIn: parent
                                spacing: 8

                                DesktopChatAvatar {
                                    peerId: String(modelData.id || "")
                                    name: String(modelData.name || "")
                                    width: DesktopTokens.px(20)
                                    height: DesktopTokens.px(20)
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: String(modelData.name || qsTr("OpenNOW player"))
                                    color: DesktopTokens.textHigh
                                    font.family: DesktopTokens.bodyFont
                                    font.pixelSize: DesktopTokens.px(12)
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                id: chipArea
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                Accessible.name: qsTr("Open %1's profile").arg(String(modelData.name || ""))
                                onClicked: ShellStore.openProfile(String(modelData.id || ""))
                            }
                        }
                    }
                }
            }
        }
    }
}
