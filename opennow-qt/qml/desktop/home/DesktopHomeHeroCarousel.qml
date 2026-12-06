pragma ComponentBehavior: Bound

import QtQuick
import OpenNOW

// Launcher-style hero banner: one wide rounded artwork that pages through
// the library with arrows and dots, carrying the two actions a hero needs.
Item {
    id: root
    objectName: "homeHeroCarousel"

    property var games: []
    property bool active: true
    property double nowMs: Date.now()
    property int currentIndex: 0

    signal playRequested(var game)
    signal detailsRequested(var game)

    readonly property var currentGame: root.currentIndex < root.games.length ? root.games[root.currentIndex] : null
    readonly property string currentArt: root.currentGame
        ? DesktopTokens.decodeArtworkUrl(DesktopTokens.artworkUrl(root.currentGame, true, 1600), 1600)
        : ""

    function step(delta) {
        if (root.games.length === 0)
            return
        root.currentIndex = (root.currentIndex + delta + root.games.length) % root.games.length
    }

    function heroMeta() {
        const game = root.currentGame
        if (!game)
            return qsTr("Sign in and sync your library to continue a game.")
        const last = DesktopTokens.relativeLastPlayed(game.lastPlayed, root.nowMs)
        const hours = game.hoursPlayed ? qsTr("%1 h played").arg(game.hoursPlayed) : ""
        if (last !== "" && hours !== "")
            return last + " · " + hours
        if (last !== "")
            return last
        if (hours !== "")
            return hours
        return qsTr("Ready to stream from your library")
    }

    Timer {
        interval: 9000
        repeat: true
        running: root.active && root.visible && root.games.length > 1 && Qt.application.state === Qt.ApplicationActive
        onTriggered: root.step(1)
    }

    Rectangle {
        id: frame
        anchors.fill: parent
        radius: DesktopTokens.px(18)
        color: DesktopTokens.shell
        clip: true
        border.width: 1
        border.color: DesktopTokens.seam
    }

    Image {
        id: art
        anchors.fill: frame
        source: root.currentArt
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(1600, 640)
        asynchronous: true
        cache: true
        opacity: status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: DesktopTokens.revealDuration } }
    }

    Rectangle {
        anchors.fill: frame
        gradient: Gradient {
            GradientStop { position: 0; color: "#6605070C" }
            GradientStop { position: 0.45; color: "#3305070C" }
            GradientStop { position: 1; color: "#E605070C" }
        }
    }

    Row {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.margins: DesktopTokens.px(14)
        spacing: 6

        Rectangle {
            width: 3
            height: tagLabel.height
            color: Theme.focus
        }
        Text {
            id: tagLabel
            text: qsTr("Featured")
            color: DesktopTokens.textHigh
            font.family: DesktopTokens.monoFont
            font.pixelSize: DesktopTokens.microSize
            font.weight: Font.Bold
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.1
        }
    }

    Column {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: DesktopTokens.px(20)
        width: parent.width - DesktopTokens.px(140)
        spacing: 8

        Text {
            width: parent.width
            text: root.currentGame ? String(root.currentGame.title || qsTr("Your library")) : qsTr("Your library")
            color: "#FFFFFF"
            font.family: DesktopTokens.displayFont
            font.pixelSize: DesktopTokens.px(40)
            font.weight: Font.Black
            font.letterSpacing: -0.6
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            text: root.heroMeta()
            color: "#B3FFFFFF"
            font.family: DesktopTokens.bodyFont
            font.pixelSize: DesktopTokens.px(12)
            elide: Text.ElideRight
        }
        Row {
            spacing: 12

            DesktopButton {
                objectName: "homeHeroPlay"
                primary: true
                glyph: "desktop-play-filled.svg"
                glyphSize: 18
                text: qsTr("Play")
                height: DesktopTokens.px(46)
                leftPadding: DesktopTokens.px(26)
                rightPadding: DesktopTokens.px(26)
                cornerRadius: 12
                font.pixelSize: 13
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.8
                enabled: root.currentGame !== null
                onClicked: root.playRequested(root.currentGame)
            }
            DesktopButton {
                objectName: "homeHeroDetails"
                onMediaBackground: true
                glyph: "desktop-info.svg"
                glyphSize: 18
                text: qsTr("View details")
                height: DesktopTokens.px(46)
                leftPadding: DesktopTokens.px(22)
                rightPadding: DesktopTokens.px(22)
                cornerRadius: 12
                font.pixelSize: 13
                font.capitalization: Font.AllUppercase
                font.letterSpacing: 0.8
                enabled: root.currentGame !== null
                onClicked: root.detailsRequested(root.currentGame)
            }
        }
    }

    Item {
        anchors.left: parent.left
        anchors.leftMargin: DesktopTokens.px(10)
        anchors.verticalCenter: parent.verticalCenter
        width: DesktopTokens.px(36)
        height: DesktopTokens.px(36)

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: prevArea.containsMouse ? "#CC0B0F1A" : "#800B0F1A"
            border.width: 1
            border.color: "#33FFFFFF"
        }
        Text {
            anchors.centerIn: parent
            text: "\u2039"
            color: "#FFFFFF"
            font.pixelSize: DesktopTokens.px(20)
        }
        MouseArea {
            id: prevArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            Accessible.name: qsTr("Previous")
            onClicked: root.step(-1)
        }
    }

    Item {
        anchors.right: parent.right
        anchors.rightMargin: DesktopTokens.px(10)
        anchors.verticalCenter: parent.verticalCenter
        width: DesktopTokens.px(36)
        height: DesktopTokens.px(36)

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: nextArea.containsMouse ? "#CC0B0F1A" : "#800B0F1A"
            border.width: 1
            border.color: "#33FFFFFF"
        }
        Text {
            anchors.centerIn: parent
            text: "\u203a"
            color: "#FFFFFF"
            font.pixelSize: DesktopTokens.px(20)
        }
        MouseArea {
            id: nextArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            Accessible.name: qsTr("Next")
            onClicked: root.step(1)
        }
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: DesktopTokens.px(12)
        spacing: 7

        Repeater {
            model: root.games.length

            Rectangle {
                required property int index
                width: DesktopTokens.px(7)
                height: DesktopTokens.px(7)
                radius: width / 2
                color: index === root.currentIndex ? Theme.focus : "#59FFFFFF"

                MouseArea {
                    anchors.centerIn: parent
                    width: DesktopTokens.px(16)
                    height: DesktopTokens.px(16)
                    cursorShape: Qt.PointingHandCursor
                    Accessible.name: qsTr("Slide %1").arg(index + 1)
                    onClicked: root.currentIndex = index
                }
            }
        }
    }
}
