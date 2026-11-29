import QtQuick
import QtQuick.Controls
import OpenNOW

// Friends: point the app at your relay, find people by account name, answer
// requests, and see what your friends are doing. The conversation itself lives
// in the chat panel that Ctrl+F opens, so this page never hosts a thread.
FocusScope {
    id: root
    objectName: "desktopFriendsScreen"
    anchors.fill: parent
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Friends")

    readonly property var chat: ShellStore.chatState || ({})
    readonly property var friends: ShellStore.chatFriends
    readonly property var pending: ShellStore.chatPending
    readonly property var search: ShellStore.chatSearchState
    readonly property int onlineCount: friends.filter(friend =>
        friend.presence && friend.presence.online === true).length

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight + DesktopTokens.px(48)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: column
            x: Math.max(DesktopTokens.px(24), (flick.width - DesktopTokens.px(720)) / 2)
            y: DesktopTokens.px(24)
            width: Math.min(flick.width - DesktopTokens.px(48), DesktopTokens.px(720))
            spacing: DesktopTokens.px(16)

            // ── the relay ────────────────────────────────────────────────
            Rectangle {
                width: parent.width
                height: serverColumn.implicitHeight + DesktopTokens.px(40)
                radius: 24
                color: Theme.lightMode ? "#F2F5FA" : "#E60B1320"
                border.width: 1
                border.color: DesktopTokens.seam

                Column {
                    id: serverColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: DesktopTokens.px(20)
                    spacing: DesktopTokens.px(10)

                    Text {
                        text: qsTr("Chat server")
                        color: DesktopTokens.textHigh
                        font.family: DesktopTokens.displayFont
                        font.pixelSize: DesktopTokens.px(17)
                        font.weight: Font.ExtraBold
                    }
                    Text {
                        width: parent.width
                        text: qsTr("Chat runs through a small relay you host. Paste its address here once on each PC — the backend in the server folder of this project deploys to Vercel.")
                        color: DesktopTokens.textMuted
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                        wrapMode: Text.WordWrap
                    }
                    Row {
                        width: parent.width
                        spacing: DesktopTokens.px(8)

                        TextField {
                            id: serverField
                            objectName: "chatServerField"
                            width: parent.width - DesktopTokens.px(96)
                            height: DesktopTokens.px(40)
                            text: ShellStore.chatServerUrl
                            placeholderText: qsTr("https://your-app.vercel.app/api/chat")
                            placeholderTextColor: DesktopTokens.textMuted
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.monoFont
                            font.pixelSize: DesktopTokens.px(12)
                            selectByMouse: true
                            verticalAlignment: TextInput.AlignVCenter
                            leftPadding: DesktopTokens.px(12)
                            rightPadding: DesktopTokens.px(12)
                            background: Rectangle {
                                radius: 12
                                color: DesktopTokens.raised
                                border.width: serverField.activeFocus ? 2 : 1
                                border.color: serverField.activeFocus
                                    ? DesktopTokens.focus : DesktopTokens.seam
                            }
                            Accessible.name: qsTr("Chat server address")
                            Keys.onReturnPressed: ShellStore.chatConfigure(serverField.text)
                        }
                        DesktopButton {
                            objectName: "chatServerSave"
                            width: DesktopTokens.px(88)
                            height: DesktopTokens.px(40)
                            text: qsTr("Save")
                            primary: true
                            onClicked: ShellStore.chatConfigure(serverField.text)
                        }
                    }
                    Text {
                        objectName: "chatServerStatus"
                        width: parent.width
                        text: {
                            if (!ShellStore.chatServerUrl)
                                return qsTr("No server saved yet, so chat is off.")
                            if (ShellStore.chatError !== "")
                                return ShellStore.chatError
                            return ShellStore.chatConnected
                                ? qsTr("Connected as %1").arg(root.chat.selfName || ShellStore.chatName())
                                : qsTr("Connecting…")
                        }
                        color: ShellStore.chatError !== ""
                            ? (Theme.lightMode ? DesktopTokens.flightDeclined : DesktopTokens.danger)
                            : DesktopTokens.textMuted
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ── find people by account name ──────────────────────────────
            Rectangle {
                width: parent.width
                height: addColumn.implicitHeight + DesktopTokens.px(40)
                radius: 24
                color: Theme.lightMode ? "#F2F5FA" : "#E60B1320"
                border.width: 1
                border.color: DesktopTokens.seam

                Column {
                    id: addColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: DesktopTokens.px(20)
                    spacing: DesktopTokens.px(10)

                    Text {
                        text: qsTr("Add a friend")
                        color: DesktopTokens.textHigh
                        font.family: DesktopTokens.displayFont
                        font.pixelSize: DesktopTokens.px(17)
                        font.weight: Font.ExtraBold
                    }
                    Text {
                        width: parent.width
                        text: qsTr("Type the account name they signed in with. OpenNOW searches your relay and you can send a request from the result.")
                        color: DesktopTokens.textMuted
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                        wrapMode: Text.WordWrap
                    }
                    Row {
                        width: parent.width
                        spacing: DesktopTokens.px(8)

                        TextField {
                            id: searchField
                            objectName: "friendSearchField"
                            width: parent.width - DesktopTokens.px(104)
                            height: DesktopTokens.px(40)
                            placeholderText: qsTr("Search by account name")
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
                                color: DesktopTokens.raised
                                border.width: searchField.activeFocus ? 2 : 1
                                border.color: searchField.activeFocus
                                    ? DesktopTokens.focus : DesktopTokens.seam
                            }
                            Accessible.name: qsTr("Search by account name")
                            Keys.onReturnPressed: ShellStore.chatSearch(searchField.text)
                        }
                        DesktopButton {
                            objectName: "friendSearchButton"
                            width: DesktopTokens.px(96)
                            height: DesktopTokens.px(40)
                            text: qsTr("Search")
                            primary: true
                            enabled: !root.search.busy && searchField.text.trim().length > 1
                            onClicked: ShellStore.chatSearch(searchField.text)
                        }
                    }

                    Item {
                        width: parent.width
                        height: root.search.busy === true
                            ? DesktopTokens.px(24) : Math.max(0, Math.min(216, resultList.contentHeight))
                        visible: root.search.busy === true || resultList.count > 0

                        ListView {
                            id: resultList
                            objectName: "chatSearchResults"
                            anchors.fill: parent
                            clip: true
                            spacing: 6
                            model: root.search.results || []
                            Accessible.name: qsTr("Search results")
                            delegate: Rectangle {
                                required property var modelData
                                width: resultList.width
                                height: DesktopTokens.px(48)
                                radius: 12
                                color: DesktopTokens.raised
                                border.width: 1
                                border.color: DesktopTokens.seamSoft

                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: DesktopTokens.px(12)
                                    anchors.rightMargin: DesktopTokens.px(12)
                                    spacing: DesktopTokens.px(10)

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 10
                                        height: 10
                                        radius: 5
                                        color: modelData.presence && modelData.presence.online === true
                                            ? (Theme.lightMode ? DesktopTokens.flightReady : DesktopTokens.mint)
                                            : DesktopTokens.textFaint
                                    }
                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - DesktopTokens.px(110)
                                        spacing: 1
                                        Text {
                                            width: parent.width
                                            text: String(modelData.name || qsTr("OpenNOW player"))
                                            color: DesktopTokens.textHigh
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(13)
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            width: parent.width
                                            text: ShellStore.chatStatusLabel(modelData)
                                            color: DesktopTokens.textMuted
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(11)
                                            elide: Text.ElideRight
                                        }
                                    }
                                    DesktopButton {
                                        anchors.verticalCenter: parent.verticalCenter
                                        objectName: "chatSearchAdd"
                                        width: DesktopTokens.px(80)
                                        height: DesktopTokens.px(32)
                                        text: qsTr("Add")
                                        primary: true
                                        onClicked: ShellStore.chatRequestFriend(modelData.id, modelData.name)
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.search.busy === true
                            text: qsTr("Searching…")
                            color: DesktopTokens.textMuted
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(12)
                        }
                    }

                    Text {
                        width: parent.width
                        visible: root.search.error ? String(root.search.error) !== "" : false
                        text: root.search.error ? String(root.search.error) : ""
                        color: Theme.lightMode ? DesktopTokens.flightDeclined : DesktopTokens.danger
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                        wrapMode: Text.WordWrap
                    }
                    Text {
                        width: parent.width
                        visible: root.search.busy !== true && resultList.count === 0
                            && String(root.search.query || "") !== "" && !root.search.error
                        text: qsTr("Nobody on that relay has this name yet. They need to open OpenNOW once with the same server address.")
                        color: DesktopTokens.textMuted
                        font.family: DesktopTokens.bodyFont
                        font.pixelSize: DesktopTokens.px(12)
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // ── requests ─────────────────────────────────────────────────
            Rectangle {
                width: parent.width
                height: requestColumn.implicitHeight + DesktopTokens.px(40)
                visible: root.pending.length > 0
                radius: 24
                color: Theme.lightMode ? "#F2F5FA" : "#E60B1320"
                border.width: 1
                border.color: DesktopTokens.seam

                Column {
                    id: requestColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: DesktopTokens.px(20)
                    spacing: DesktopTokens.px(10)

                    Text {
                        text: qsTr("Friend requests")
                        color: DesktopTokens.textHigh
                        font.family: DesktopTokens.displayFont
                        font.pixelSize: DesktopTokens.px(17)
                        font.weight: Font.ExtraBold
                    }

                    Item {
                        width: parent.width
                        height: Math.max(64, Math.min(180, pendingList.contentHeight))

                        ListView {
                            id: pendingList
                            objectName: "chatPendingList"
                            anchors.fill: parent
                            clip: true
                            spacing: 6
                            model: root.pending
                            Accessible.name: qsTr("Friend requests")
                            delegate: Rectangle {
                                required property var modelData
                                width: pendingList.width
                                height: DesktopTokens.px(52)
                                radius: 12
                                color: DesktopTokens.raised
                                border.width: 1
                                border.color: DesktopTokens.seamSoft

                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: DesktopTokens.px(12)
                                    anchors.rightMargin: DesktopTokens.px(12)
                                    spacing: DesktopTokens.px(10)

                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - DesktopTokens.px(180)
                                        spacing: 1
                                        Text {
                                            width: parent.width
                                            text: modelData.dir === "outgoing"
                                                ? qsTr("Waiting for %1").arg(String(modelData.name || ""))
                                                : String(modelData.name || qsTr("OpenNOW player"))
                                            color: DesktopTokens.textHigh
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(13)
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            width: parent.width
                                            visible: modelData.dir !== "outgoing"
                                            text: qsTr("Wants to chat with you")
                                            color: DesktopTokens.textMuted
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(11)
                                        }
                                    }
                                    Row {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: modelData.dir !== "outgoing"
                                        spacing: 6
                                        DesktopButton {
                                            objectName: "chatRequestAccept"
                                            width: DesktopTokens.px(78)
                                            height: DesktopTokens.px(32)
                                            text: qsTr("Accept")
                                            primary: true
                                            onClicked: ShellStore.chatRespond(modelData.id, true)
                                        }
                                        DesktopButton {
                                            objectName: "chatRequestDecline"
                                            width: DesktopTokens.px(78)
                                            height: DesktopTokens.px(32)
                                            text: qsTr("Decline")
                                            onClicked: ShellStore.chatRespond(modelData.id, false)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ── friends ──────────────────────────────────────────────────
            Rectangle {
                width: parent.width
                height: friendsColumn.implicitHeight + DesktopTokens.px(40)
                radius: 24
                color: Theme.lightMode ? "#F2F5FA" : "#E60B1320"
                border.width: 1
                border.color: DesktopTokens.seam

                Column {
                    id: friendsColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: DesktopTokens.px(20)
                    spacing: DesktopTokens.px(10)

                    Row {
                        width: parent.width
                        spacing: DesktopTokens.px(8)
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qsTr("Friends")
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.displayFont
                            font.pixelSize: DesktopTokens.px(17)
                            font.weight: Font.ExtraBold
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: root.friends.length > 0
                            width: onlineChip.implicitWidth + DesktopTokens.px(16)
                            height: DesktopTokens.px(22)
                            radius: 11
                            color: DesktopTokens.raised
                            border.width: 1
                            border.color: DesktopTokens.seam
                            Text {
                                id: onlineChip
                                anchors.centerIn: parent
                                text: qsTr("%1 online").arg(root.onlineCount)
                                color: DesktopTokens.textMuted
                                font.family: DesktopTokens.bodyFont
                                font.pixelSize: DesktopTokens.px(11)
                            }
                        }
                    }

                    Item {
                        width: parent.width
                        height: Math.max(120, Math.min(420, friendsList.contentHeight))

                        ListView {
                            id: friendsList
                            objectName: "friendsList"
                            anchors.fill: parent
                            clip: true
                            spacing: 6
                            model: root.friends
                            Accessible.name: qsTr("Friends")
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool online: modelData.presence
                                    && modelData.presence.online === true
                                width: friendsList.width
                                height: DesktopTokens.px(60)
                                radius: 12
                                color: friendArea.containsMouse
                                    ? DesktopTokens.raisedStrong : DesktopTokens.raised
                                border.width: 1
                                border.color: DesktopTokens.seamSoft

                                MouseArea {
                                    id: friendArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ShellStore.openChatWith(modelData.id)
                                }

                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: DesktopTokens.px(14)
                                    anchors.rightMargin: DesktopTokens.px(12)
                                    spacing: DesktopTokens.px(10)

                                    DesktopChatAvatar {
                                        peerId: String(modelData.id || "")
                                        name: String(modelData.name || "")
                                        width: DesktopTokens.px(38)
                                        height: DesktopTokens.px(38)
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
                                        color: {
                                            if (!online)
                                                return DesktopTokens.textFaint
                                            if (modelData.presence.kind === "queued")
                                                return Theme.lightMode
                                                    ? DesktopTokens.flightWarning : DesktopTokens.amber
                                            return Theme.lightMode
                                                ? DesktopTokens.flightReady : DesktopTokens.mint
                                        }
                                    }

                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - DesktopTokens.px(264)
                                        spacing: 2
                                        Text {
                                            width: parent.width
                                            text: String(modelData.name || qsTr("OpenNOW player"))
                                            color: DesktopTokens.textHigh
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(14)
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }
                                        Text {
                                            objectName: "friendActivity"
                                            width: parent.width
                                            text: ShellStore.chatStatusLabel(modelData)
                                            color: DesktopTokens.textMuted
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(11)
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        visible: Number(modelData.unread || 0) > 0
                                        width: unreadLabel.implicitWidth + DesktopTokens.px(12)
                                        height: DesktopTokens.px(20)
                                        radius: 10
                                        color: Theme.lightMode ? DesktopTokens.flightReady : DesktopTokens.mint
                                        Text {
                                            id: unreadLabel
                                            anchors.centerIn: parent
                                            text: Number(modelData.unread || 0) > 99
                                                ? "99+" : String(modelData.unread)
                                            color: Theme.lightMode ? "#FFFFFF" : "#06121A"
                                            font.family: DesktopTokens.bodyFont
                                            font.pixelSize: DesktopTokens.px(10)
                                            font.weight: Font.ExtraBold
                                        }
                                    }

                                    DesktopButton {
                                        objectName: "friendMessageButton"
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: DesktopTokens.px(88)
                                        height: DesktopTokens.px(34)
                                        text: qsTr("Message")
                                        primary: true
                                        onClicked: ShellStore.openChatWith(modelData.id)
                                    }
                                    DesktopButton {
                                        objectName: "friendRemoveButton"
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: DesktopTokens.px(72)
                                        height: DesktopTokens.px(34)
                                        text: qsTr("Remove")
                                        onClicked: ShellStore.chatRemoveFriend(modelData.id)
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            width: parent.width - DesktopTokens.px(48)
                            visible: friendsList.count === 0
                            horizontalAlignment: Text.AlignHCenter
                            text: qsTr("No friends yet. Search for an account name above, send a request, and they appear here with what they are playing.")
                            color: DesktopTokens.textMuted
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(13)
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }

            Text {
                width: parent.width
                text: qsTr("Press Ctrl+F anywhere in OpenNOW to open or hide the chat window. Messages are stored on your own computer.")
                color: DesktopTokens.textFaint
                font.family: DesktopTokens.bodyFont
                font.pixelSize: DesktopTokens.px(11)
                wrapMode: Text.WordWrap
            }
        }
    }
}
