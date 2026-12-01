pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import OpenNOW

// The social card on the home page: a compact floating pill with an ambient
// glow, not a full-height slab. Who is online and what they are doing right
// now, without opening the Friends tab and without squeezing the page.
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

    width: DesktopTokens.px(236)
    height: railColumn.implicitHeight + DesktopTokens.px(24)
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Friends")

    Rectangle {
        id: railGlow
        anchors.fill: railBackdrop
        anchors.margins: -DesktopTokens.px(10)
        radius: DesktopTokens.px(30)
        color: Qt.rgba(Theme.focus.r, Theme.focus.g, Theme.focus.b, 0.14)
        layer.enabled: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1.0
            blurMax: 24
        }
    }

    Rectangle {
        id: railHalo
        anchors.fill: railBackdrop
        anchors.margins: -DesktopTokens.px(20)
        radius: DesktopTokens.px(40)
        color: Qt.rgba(Theme.violet.r, Theme.violet.g, Theme.violet.b, 0.06)
        layer.enabled: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1.0
            blurMax: 32
        }
    }

    Rectangle {
        id: railBackdrop
        anchors.fill: parent
        radius: DesktopTokens.px(20)
        color: Qt.tint(Theme.shell, DesktopTokens.raised)
        border.width: 1
        border.color: DesktopTokens.seam
    }

    Column {
        id: railColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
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
            height: Math.min(contentHeight, DesktopTokens.px(320))
            spacing: 6
            clip: true
            interactive: contentHeight > height
            model: root.friends
            Accessible.name: qsTr("Friends and what they are doing")

            delegate: Item {
                required property var modelData
                width: railView.width
                height: DesktopTokens.px(52)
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
                        width: DesktopTokens.px(34)
                        height: DesktopTokens.px(34)
                        anchors.verticalCenter: parent.verticalCenter

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            Accessible.name: qsTr("Open %1's profile").arg(String(modelData.name || ""))
                            onClicked: ShellStore.openProfile(String(modelData.id || ""))
                        }
                    }

                    Column {
                        width: parent.width - DesktopTokens.px(44)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        Text {
                            width: parent.width
                            text: String(modelData.name || qsTr("OpenNOW player"))
                            color: DesktopTokens.textHigh
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(12)
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: ShellStore.chatStatusLabel(modelData)
                            color: DesktopTokens.textMuted
                            font.family: DesktopTokens.bodyFont
                            font.pixelSize: DesktopTokens.px(10)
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
            height: DesktopTokens.px(26)
            text: qsTr("Open friends list")
            cornerRadius: 10
            onClicked: AppController.navigate("friends")
        }

        DesktopButton {
            objectName: "homeFriendsRailYou"
            width: parent.width
            height: DesktopTokens.px(26)
            text: qsTr("Your profile")
            cornerRadius: 10
            onClicked: ShellStore.openProfile("")
        }
    }
}
