pragma ComponentBehavior: Bound

import QtQuick
import OpenNOW

// The social column on the home page: who is online and what they are doing
// right now, without opening the Friends tab. A row opens the chat panel; the
// face opens that person's profile page.
FocusScope {
    id: root
    objectName: "desktopHomeFriendsRail"

    readonly property var friends: ShellStore.chatFriends
    readonly property int onlineCount: {
        let count = 0
        for (const friend of friends)
            if (friend.presence && friend.presence.online === true)
                count += 1
        return count
    }

    width: DesktopTokens.px(252)
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Friends")

    Rectangle {
        anchors.fill: parent
        radius: 16
        color: Qt.tint(Theme.shell, DesktopTokens.raised)
    }

    Column {
        anchors.fill: parent
        anchors.margins: DesktopTokens.px(12)
        spacing: 10

        Row {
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
                text: qsTr("%1 online").arg(root.onlineCount)
                color: DesktopTokens.textMuted
                font.family: DesktopTokens.bodyFont
                font.pixelSize: DesktopTokens.px(11)
            }
        }

        ListView {
            id: railView
            objectName: "homeFriendsRailList"
            width: parent.width
            height: parent.height - DesktopTokens.px(98)
            spacing: 6
            clip: true
            model: root.friends
            Accessible.name: qsTr("Friends and what they are doing")

            delegate: Item {
                required property var modelData
                width: railView.width
                height: DesktopTokens.px(56)
                opacity: 0
                Behavior on opacity { NumberAnimation { duration: 260 } }
                Component.onCompleted: opacity = 1

                Rectangle {
                    id: rowFill
                    anchors.fill: parent
                    radius: 12
                    color: Qt.tint(Theme.shell, rowArea.containsMouse
                        ? DesktopTokens.raisedStrong : DesktopTokens.raised)
                    Behavior on color { ColorAnimation { duration: 120 } }
                }

                Row {
                    // Above the row click area, so the face keeps its own
                    // click (profile) while the rest of the row opens chat.
                    z: 1
                    anchors.fill: parent
                    anchors.leftMargin: DesktopTokens.px(8)
                    anchors.rightMargin: DesktopTokens.px(8)
                    spacing: 10

                    DesktopChatAvatar {
                        peerId: String(modelData.id || "")
                        name: String(modelData.name || "")
                        width: DesktopTokens.px(36)
                        height: DesktopTokens.px(36)
                        anchors.verticalCenter: parent.verticalCenter

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            Accessible.name: qsTr("Open %1's profile").arg(String(modelData.name || ""))
                            onClicked: ShellStore.openProfile(String(modelData.id || ""))
                        }
                    }

                    Column {
                        width: parent.width - DesktopTokens.px(46)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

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
                }

                MouseArea {
                    id: rowArea
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    Accessible.name: qsTr("Chat with %1").arg(String(modelData.name || ""))
                    onClicked: ShellStore.openChatWith(String(modelData.id || ""))
                }
            }
        }

        DesktopButton {
            objectName: "homeFriendsRailAll"
            width: parent.width
            height: DesktopTokens.px(28)
            text: qsTr("Open friends list")
            cornerRadius: 10
            onClicked: AppController.navigate("friends")
        }

        DesktopButton {
            objectName: "homeFriendsRailYou"
            width: parent.width
            height: DesktopTokens.px(28)
            text: qsTr("Your profile")
            cornerRadius: 10
            onClicked: ShellStore.openProfile("")
        }
    }
}
