pragma ComponentBehavior: Bound

import QtQuick
import OpenNOW

// Round face for a chat account. The picture travels through the relay as a
// data URL, so the same face follows a person across devices; until one
// arrives, their initial sits on the house gradient.
Item {
    id: root
    objectName: "desktopChatAvatar"

    property string peerId: ""
    property string name: ""
    property real cornerRadius: width / 2
    readonly property string faceSource: ShellStore.chatAvatarSource(peerId)
    readonly property string initial: name.trim().length > 0
        ? name.trim().charAt(0).toUpperCase() : "O"

    implicitWidth: 40
    implicitHeight: 40

    Rectangle {
        anchors.fill: parent
        radius: root.cornerRadius
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.violet }
            GradientStop { position: 1; color: Theme.focus }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.cornerRadius
        clip: true
        color: "transparent"

        Image {
            id: picture
            objectName: "desktopChatAvatarImage"
            anchors.fill: parent
            source: root.faceSource
            visible: root.faceSource !== "" && status === Image.Ready
            fillMode: Image.PreserveAspectCrop
            cache: true
        }
    }

    Text {
        anchors.centerIn: parent
        visible: !picture.visible
        text: root.initial
        color: "#FFFFFF"
        font.family: DesktopTokens.displayFont
        font.pixelSize: Math.round(root.height * 0.42)
        font.weight: Font.ExtraBold
    }
}
