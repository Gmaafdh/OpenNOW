import QtQuick
import QtQuick.Controls
import OpenNOW

// The chat surface: a transparent panel pinned to the bottom-right corner of
// the shell, shown and hidden with Ctrl+F. Only the bubbles, the friend rows
// and the composer carry a fill, so the app keeps showing through the chrome.
// Friends and what they are doing right now are on the first page; picking one
// opens the conversation.
FocusScope {
    id: root
    objectName: "desktopChatPanel"

    property bool open: false
    // One source of truth: the shell chooses the peer and the panel only reads it,
    // so opening a conversation from the Friends tab works while this is visible.
    // Writing peerId here would break the binding and quietly stop that.
    readonly property string peerId: ShellStore.chatPanelPeer
    signal closed()

    width: DesktopTokens.px(384)
    height: DesktopTokens.px(540)
    visible: open
    focus: open
    Accessible.role: Accessible.Dialog
    Accessible.name: qsTr("Chat")

    readonly property var chat: ShellStore.chatState || ({})
    readonly property var friends: ShellStore.chatFriends
    readonly property var thread: chat.threads && root.peerId !== ""
        ? (chat.threads[root.peerId] || []) : []
    readonly property string lastMessageId: thread.length > 0
        ? String(thread[thread.length - 1].id || "") : ""

    function peer() {
        for (const friend of friends)
            if (String(friend.id) === root.peerId)
                return friend
        return null
    }
    function peerName() {
        const found = peer()
        return found ? String(found.name || qsTr("OpenNOW player")) : qsTr("OpenNOW player")
    }
    function close() {
        // open is bound to the shell, so only the store is written here: a local
        // assignment would break the binding and Ctrl+F would stop reopening it.
        ShellStore.chatPanelOpen = false
        root.closed()
    }
    function sendCurrent() {
        const text = composer.text.trim()
        if (root.peerId === "" || text === "")
            return
        ShellStore.chatSend(root.peerId, text)
        composer.text = ""
        composer.forceActiveFocus()
    }

    onOpenChanged: {
        if (!open)
            return
        if (root.peerId !== "") {
            // Ctrl+F is meant to be usable mid-game: the cursor is waiting in
            // the composer, so typing starts without hunting for the box.
            Qt.callLater(() => threadView.positionViewAtEnd())
            Qt.callLater(() => composer.forceActiveFocus())
        } else {
            friendView.forceActiveFocus()
        }
    }

    onLastMessageIdChanged: {
        // A sent or received message always brings the tail into view.
        if (root.peerId === "")
            return
        Qt.callLater(() => threadView.positionViewAtEnd())
    }

    Keys.onEscapePressed: root.close()

    Rectangle {
        id: panel
        anchors.fill: parent
        radius: 24
        color: "transparent"
    }

    // ── header ──────────────────────────────────────────────────────────
    Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: DesktopTokens.px(58)

        Row {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: DesktopTokens.px(18)
            anchors.right: closeButton.left
            anchors.rightMargin: DesktopTokens.px(10)
            spacing: 8

            DesktopButton {
                objectName: "chatPanelBack"
                anchors.verticalCenter: parent.verticalCenter
                visible: root.peerId !== ""
                width: DesktopTokens.px(58)
                height: DesktopTokens.px(28)
                text: qsTr("Back")
                leftPadding: 0
                rightPadding: 0
                cornerRadius: 10
                Accessible.name: qsTr("Back to friends")
                onClicked: {
                    ShellStore.chatPanelPeer = ""
                    friendView.forceActiveFocus()
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Text {
                    text: root.peerId === "" ? qsTr("Chat") : root.peerName()
                    color: DesktopTokens.textHigh
                    font.family: DesktopTokens.displayFont
                    font.pixelSize: DesktopTokens.px(16)
                    font.weight: Font.ExtraBold
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, DesktopTokens.px(220))
                }
                Text {
                    objectName: "chatPanelStatus"
                    text: {
                        if (root.peerId !== "") {
                            const found = root.peer()
                            return found ? ShellStore.chatStatusLabel(found) : ""
                        }
                        if (!ShellStore.chatServerUrl)
                            return qsTr("Add your chat server in the Friends tab")
                        return ShellStore.chatConnected ? qsTr("Connected") : qsTr("Connecting…")
                    }
                    color: DesktopTokens.textMuted
                    font.family: DesktopTokens.bodyFont
                    font.pixelSize: DesktopTokens.px(11)
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, DesktopTokens.px(240))
                }
            }
        }

        DesktopButton {
            id: closeButton
            objectName: "chatPanelClose"
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: DesktopTokens.px(14)
            width: DesktopTokens.px(30)
            height: DesktopTokens.px(30)
            themedGlyph: "close"
            leftPadding: 0
            rightPadding: 0
            cornerRadius: width / 2
            Accessible.name: qsTr("Close chat")
            onClicked: root.close()
        }

    }

    // ── page one: friends ───────────────────────────────────────────────
    Item {
        id: friendsPage
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        visible: root.peerId === ""

        ListView {
            id: friendView
            objectName: "chatPanelFriends"
            anchors.fill: parent
            anchors.margins: DesktopTokens.px(12)
            clip: true
            spacing: 6
            model: root.friends
            keyNavigationEnabled: true
            Accessible.name: qsTr("Friends")
            delegate: Rectangle {
                required property var modelData
                width: friendView.width
                height: DesktopTokens.px(56)
                radius: 12
                color: Qt.tint(Theme.shell, rowArea.containsMouse
                    ? DesktopTokens.raisedStrong : DesktopTokens.raised)
                border.width: 1
                border.color: DesktopTokens.seamSoft

                Row {
                    z: 1
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: DesktopTokens.px(12)
                    anchors.right: parent.right
                    anchors.rightMargin: DesktopTokens.px(12)
                    spacing: 10

                    DesktopChatAvatar {
                        peerId: String(modelData.id || "")
                        name: String(modelData.name || "")
                        width: DesktopTokens.px(32)
                        height: DesktopTokens.px(32)
                        anchors.verticalCenter: parent.verticalCenter

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            Accessible.name: qsTr("Open %1's profile").arg(String(modelData.name || ""))
                            onClicked: ShellStore.openProfile(String(modelData.id || ""))
                        }
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 10
                        height: 10
                        radius: 5
                        color: modelData.presence && modelData.presence.online === true
                            ? (modelData.presence.kind === "queued"
                                ? (Theme.lightMode ? DesktopTokens.flightWarning : DesktopTokens.amber)
                                : (Theme.lightMode ? DesktopTokens.flightReady : DesktopTokens.mint))
                            : DesktopTokens.textFaint
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 60
                        spacing: 2
                        Text {
                            text: String(modelData.name || qsTr("OpenNOW player"))
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(14)
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            width: parent.width
                        }
                        Text {
                            text: ShellStore.chatStatusLabel(modelData)
                            color: DesktopTokens.textMuted
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(11)
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: Number(modelData.unread || 0) > 0
                        width: DesktopTokens.px(22)
                        height: DesktopTokens.px(18)
                        radius: 9
                        color: Theme.lightMode ? DesktopTokens.flightReady : DesktopTokens.mint
                        Text {
                            anchors.centerIn: parent
                            text: String(modelData.unread)
                            color: Theme.lightMode ? "#FFFFFF" : "#06121A"
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(10)
                            font.weight: Font.ExtraBold
                        }
                    }
                }

                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        ShellStore.chatPanelPeer = String(modelData.id)
                        ShellStore.chatMarkRead(ShellStore.chatPanelPeer)
                        Qt.callLater(() => threadView.positionViewAtEnd())
                        Qt.callLater(() => composer.forceActiveFocus())
                    }
                }
                Accessible.role: Accessible.Button
                Accessible.name: String(modelData.name || qsTr("OpenNOW player"))
            }
        }

        Text {
            anchors.centerIn: parent
            width: parent.width - DesktopTokens.px(48)
            visible: friendView.count === 0
            horizontalAlignment: Text.AlignHCenter
            text: ShellStore.chatServerUrl
                ? qsTr("No friends yet. Search for a name in the Friends tab and send a request.")
                : qsTr("Add your chat server address in the Friends tab to start chatting.")
            color: DesktopTokens.textMuted
            font.family: DesktopTokens.bodyFont
            font.pixelSize: DesktopTokens.px(13)
            wrapMode: Text.WordWrap
        }
    }

    // ── page two: the conversation ──────────────────────────────────────
    Item {
        id: threadPage
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        visible: root.peerId !== ""

        ListView {
            id: threadView
            objectName: "chatPanelThread"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: composerRow.top
            anchors.margins: DesktopTokens.px(12)
            anchors.bottomMargin: DesktopTokens.px(6)
            clip: true
            spacing: 6
            model: root.thread
            Accessible.name: qsTr("Conversation")
            onContentHeightChanged: {
                // Height settling (fonts, wrapping) follows only while the
                // view is already at the tail, so it never fights a reader.
                if (root.peerId === "")
                    return
                const near = threadView.contentY + threadView.height
                    >= threadView.contentHeight - DesktopTokens.px(96)
                if (near)
                    Qt.callLater(() => threadView.positionViewAtEnd())
            }
            delegate: Item {
                required property var modelData
                readonly property bool mine: modelData.mine === true
                width: threadView.width
                height: bubble.height + 6

                Rectangle {
                    id: bubble
                    // Own messages hug the right edge of the view and never
                    // cross it: the text cap below keeps the bubble at least a
                    // gutter narrower than the view, so parent.width - width
                    // stays positive and the whole message stays visible.
                    x: mine ? parent.width - width : 0
                    width: bubbleColumn.width + DesktopTokens.px(20)
                    height: bubbleColumn.height + DesktopTokens.px(20)
                    radius: 12
                    // The chrome is transparent, so the tints are composited
                    // over the shell colour here: boxes stay solid while the
                    // panel around them stays see-through.
                    color: Qt.tint(Theme.shell,
                        mine ? DesktopTokens.raisedStrong : DesktopTokens.raised)
                    border.width: 1
                    border.color: DesktopTokens.seamSoft

                    Column {
                        id: bubbleColumn
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.margins: DesktopTokens.px(10)
                        spacing: 3
                        width: bubbleText.width
                        Text {
                            id: bubbleText
                            // Measured from the text itself: short messages get
                            // a snug bubble, long ones wrap at the cap instead
                            // of clipping against the panel edge.
                            width: Math.min(implicitWidth,
                                threadView.width - DesktopTokens.px(44))
                            text: String(modelData.text || "")
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(13)
                            wrapMode: Text.Wrap
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: mine ? Text.AlignRight : Text.AlignLeft
                            text: mine && modelData.delivered !== true
                                ? qsTr("Sending…")
                                : Qt.formatDateTime(new Date(Number(modelData.tsMs || 0)), "HH:mm")
                            color: DesktopTokens.textFaint
                            font.family: DesktopTokens.monoFont
                            font.pixelSize: DesktopTokens.px(10)
                        }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: threadView
            width: threadView.width - DesktopTokens.px(24)
            visible: threadView.count === 0
            horizontalAlignment: Text.AlignHCenter
            text: qsTr("No messages yet. Say hi!")
            color: DesktopTokens.textMuted
            font.family: DesktopTokens.bodyFont
            font.pixelSize: DesktopTokens.px(13)
            wrapMode: Text.WordWrap
        }

        Row {
            id: composerRow
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: DesktopTokens.px(12)
            spacing: 8

            TextField {
                id: composer
                objectName: "chatPanelComposer"
                width: parent.width - DesktopTokens.px(76)
                height: DesktopTokens.px(40)
                placeholderText: qsTr("Write a message…")
                placeholderTextColor: DesktopTokens.textMuted
                color: DesktopTokens.textHigh
                font.family: DesktopTokens.bodyFont
                font.pixelSize: DesktopTokens.px(13)
                selectByMouse: true
                verticalAlignment: TextInput.AlignVCenter
                leftPadding: DesktopTokens.px(12)
                rightPadding: DesktopTokens.px(12)
                background: Rectangle {
                    radius: 12
                    color: Qt.tint(Theme.shell, DesktopTokens.raised)
                    border.width: composer.activeFocus ? 2 : 1
                    border.color: composer.activeFocus
                        ? DesktopTokens.focus : DesktopTokens.seam
                }
                Accessible.name: qsTr("Write a message")
                Keys.onReturnPressed: root.sendCurrent()
                Keys.onEnterPressed: root.sendCurrent()
            }

            DesktopButton {
                objectName: "chatPanelSend"
                width: DesktopTokens.px(68)
                height: DesktopTokens.px(40)
                text: qsTr("Send")
                primary: true
                enabled: composer.text.trim() !== ""
                onClicked: root.sendCurrent()
            }
        }
    }
}
