pragma ComponentBehavior: Bound

import QtQuick
import OpenNOW

// The library banner in the home page's visual language: one wide rounded
// artwork that crossfades between the shelf candidates, with arrows, dots,
// a tag chip and the two big themed pills over a bottom scrim.
Item {
    id: root

    property var games: []
    property bool active: true
    property int currentIndex: 0
    property int previousIndex: 0
    property real transition: 1
    property real slideProgress: 0
    property int selectedAction: -1
    property double nowMs: Date.now()

    readonly property int slideCount: games ? games.length : 0
    readonly property var currentGame: slideCount > 0
        ? games[Math.max(0, Math.min(currentIndex, slideCount - 1))] : null
    readonly property bool autoCycleActive: root.visible && root.active && root.slideCount > 1
        && !AppController.reducedMotion
    readonly property bool compactHeight: height < DesktopTokens.px(280)
    readonly property bool singleLineTitle: height <= DesktopTokens.px(280)

    signal playRequested(var game)
    signal detailsRequested(var game)

    function showSlide(index) {
        if (slideCount < 1)
            return
        const next = Math.max(0, Math.min(index, slideCount - 1))
        if (next === currentIndex && transition >= 1)
            return
        transitionAnimation.stop()
        slideProgress = 0
        previousIndex = currentIndex
        currentIndex = next
        if (AppController.reducedMotion) {
            transition = 1
        } else {
            transition = 0
            transitionAnimation.start()
        }
    }

    function nextSlide() {
        if (slideCount > 1)
            showSlide((currentIndex + 1) % slideCount)
    }

    function previousSlide() {
        if (slideCount > 1)
            showSlide((currentIndex - 1 + slideCount) % slideCount)
    }

    onGamesChanged: {
        transitionAnimation.stop()
        previousIndex = 0
        currentIndex = 0
        transition = 1
        slideProgress = 0
    }

    NumberAnimation {
        id: transitionAnimation
        target: root
        property: "transition"
        to: 1
        duration: Theme.duration(560)
        easing.type: Easing.OutCubic
    }

    Connections {
        target: AppController
        function onReducedMotionChanged() {
            if (!AppController.reducedMotion)
                return
            transitionAnimation.stop()
            root.transition = 1
            root.slideProgress = 0
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.active && root.visible && Qt.application.state === Qt.ApplicationActive
        triggeredOnStart: true
        onTriggered: root.nowMs = Date.now()
    }

    Timer {
        interval: 9000
        repeat: true
        running: root.autoCycleActive && Qt.application.state === Qt.ApplicationActive
        onTriggered: root.nextSlide()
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

    clip: true

    Rectangle {
        id: frame
        anchors.fill: parent
        radius: DesktopTokens.px(18)
        color: DesktopTokens.shell
        clip: true
        border.width: 1
        border.color: DesktopTokens.seam
    }

    Repeater {
        model: root.games
        delegate: Image {
            required property var modelData
            required property int index
            anchors.fill: frame
            source: DesktopTokens.decodeArtworkUrl(DesktopTokens.artworkUrl(modelData, true, 1600), 1600)
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(1600, 640)
            asynchronous: true
            cache: true
            visible: opacity > 0.001
            opacity: index === root.currentIndex ? root.transition
                : index === root.previousIndex ? (1 - root.transition) : 0
        }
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

    Item {
        id: storyDock
        objectName: "desktopHeroStoryDock"
        anchors.left: parent.left
        anchors.leftMargin: DesktopTokens.px(20)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: DesktopTokens.px(20)
        width: ctaRow.width
        height: ctaRow.height

        Row {
            id: ctaRow
            spacing: 12

            Item {
                id: playAction
                objectName: "desktopHeroPlay"
                property bool navigationFocus: root.selectedAction === 0
                width: playButton.implicitWidth
                height: playButton.height
                function clicked() { playButton.clicked() }

                DesktopButton {
                    id: playButton
                    anchors.fill: parent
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
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -3
                    radius: DesktopTokens.px(15)
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.focus
                    visible: playAction.navigationFocus && !playButton.activeFocus
                }
            }
            Item {
                id: detailsAction
                objectName: "desktopHeroDetails"
                property bool navigationFocus: root.selectedAction === 1
                width: detailsButton.implicitWidth
                height: detailsButton.height
                function clicked() { detailsButton.clicked() }

                DesktopButton {
                    id: detailsButton
                    anchors.fill: parent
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
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -3
                    radius: DesktopTokens.px(15)
                    color: "transparent"
                    border.width: 2
                    border.color: Theme.focus
                    visible: detailsAction.navigationFocus && !detailsButton.activeFocus
                }
            }
        }
    }

    Column {
        objectName: "desktopHeroEditorial"
        anchors.left: parent.left
        anchors.leftMargin: DesktopTokens.px(20)
        anchors.bottom: storyDock.top
        anchors.bottomMargin: DesktopTokens.px(8)
        width: parent.width - DesktopTokens.px(140)
        spacing: 8

        Text {
            objectName: "desktopHeroTitle"
            width: parent.width
            text: root.currentGame ? String(root.currentGame.title || qsTr("Your library")) : qsTr("Your library")
            color: "#FFFFFF"
            font.family: DesktopTokens.displayFont
            font.pixelSize: DesktopTokens.px(40)
            font.weight: Font.Black
            font.letterSpacing: -0.6
            wrapMode: Text.WordWiseWrap
            maximumLineCount: root.singleLineTitle ? 1 : 2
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
            onClicked: root.previousSlide()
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
            onClicked: root.nextSlide()
        }
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: DesktopTokens.px(12)
        spacing: 7

        Repeater {
            model: root.slideCount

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
                    onClicked: root.showSlide(index)
                }
            }
        }
    }
}
