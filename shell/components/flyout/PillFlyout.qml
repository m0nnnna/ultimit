// PillFlyout.qml - panel of the bottom bar's pill (Pill.qml): what is playing, with its controls and
// place in the track, and the timer (Countdown.qml).
import QtQuick
import "../.."
import ".."
import "../../apps/accessory"
import "../../apps/settings"

Column {
    id: root
    spacing: Theme.space(3)
    readonly property var player: SysState.player

    // ---- playing ----
    FlyHead { visible: root.player !== null; text: "Playing"; detail: root.player ? root.player.identity : "" }
    Item {
        visible: root.player !== null
        width: parent.width; height: 88
        MediaArt { id: art; width: 88; height: 88 }
        Column {   // names come from the player: PlainText only
            anchors { left: art.right; leftMargin: Theme.space(3); right: parent.right; top: parent.top }
            spacing: 2
            Text {
                width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                text: root.player ? (root.player.trackTitle || "Unknown title") : ""
                color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.title; font.weight: Font.DemiBold
            }
            Text {
                width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                text: root.player ? [root.player.trackArtist, root.player.trackAlbum].filter(s => s).join("  ·  ") : ""
                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.body
            }
        }
        Row {
            anchors { left: art.right; leftMargin: Theme.space(2); bottom: parent.bottom }
            spacing: Theme.space(1)
            PillBtn { box: 36; iconSize: 20; glyph: "prev"; name: "Previous"; enabled: root.player !== null && root.player.canGoPrevious; onClicked: root.player.previous() }
            PillBtn {
                readonly property bool on: root.player !== null && root.player.isPlaying
                box: 36; iconSize: 22; glyph: on ? "pause" : "play"; name: on ? "Pause" : "Play"; tone: Theme.accent
                enabled: root.player !== null && root.player.canTogglePlaying; onClicked: root.player.togglePlaying()
            }
            PillBtn { box: 36; iconSize: 20; glyph: "next"; name: "Next"; enabled: root.player !== null && root.player.canGoNext; onClicked: root.player.next() }
        }
    }
    Item {   // place in the track; click or drag to move where the player allows it
        id: seek
        visible: root.player !== null && root.player.lengthSupported && root.player.length > 0
        width: parent.width; height: 24
        readonly property real len: visible ? root.player.length : 1
        property real pos: 0
        function look() { if (visible && !sm.pressed) pos = root.player.position; }
        onVisibleChanged: look()
        Component.onCompleted: look()
        Timer { interval: 1000; repeat: true; triggeredOnStart: true; running: seek.visible && root.player.isPlaying; onTriggered: seek.look() }
        Connections { target: root.player; function onPositionChanged() { seek.look(); } }
        Text { id: t0; anchors.verticalCenter: parent.verticalCenter; text: Countdown.fmt(Math.floor(seek.pos)); color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum }
        Text { id: t1; anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: Countdown.fmt(Math.floor(seek.len)); color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum }
        Rectangle {
            id: track
            anchors { left: t0.right; leftMargin: Theme.space(3); right: t1.left; rightMargin: Theme.space(3); verticalCenter: parent.verticalCenter }
            height: sm.containsMouse && sm.enabled ? 6 : 4
            color: Theme.field
            Rectangle { height: parent.height; width: parent.width * Math.max(0, Math.min(1, seek.pos / seek.len)); color: Theme.accent }
            MouseArea {
                id: sm
                anchors { fill: parent; topMargin: -10; bottomMargin: -10 }
                hoverEnabled: true
                enabled: root.player !== null && root.player.canSeek && root.player.positionSupported
                cursorShape: Qt.PointingHandCursor
                function at(x) { seek.pos = Math.max(0, Math.min(1, x / track.width)) * seek.len; }
                onPressed: mouse => at(mouse.x)
                onPositionChanged: mouse => { if (pressed) at(mouse.x); }
                onReleased: root.player.position = seek.pos
            }
        }
    }

    // ---- timer ----
    FlyHead {
        text: "Timer"
        detail: Countdown.running ? "Ends at " + Countdown.endText : Countdown.paused ? "Paused" : ""
    }
    Item {
        visible: Countdown.running || Countdown.paused
        width: parent.width; height: 44
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Countdown.text
            color: Countdown.paused ? Theme.dim : Theme.fg
            font.family: Theme.display; font.pixelSize: Theme.ds(30); font.features: Theme.tnum
        }
        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: Theme.space(2)
            FlyBtn { text: "+1 min"; onClicked: Countdown.add(1) }
            FlyBtn { text: Countdown.paused ? "Resume" : "Pause"; onClicked: Countdown.togglePause() }
            FlyBtn { text: "Stop"; onClicked: Countdown.stop() }
        }
    }
    Rectangle {
        visible: Countdown.running || Countdown.paused
        width: parent.width; height: 4
        color: Theme.field
        Rectangle { height: parent.height; width: parent.width * Countdown.frac; color: Countdown.paused ? Theme.dim : Theme.accent }
    }
    Chips {
        visible: !Countdown.running && !Countdown.paused
        width: parent.width
        options: [1, 3, 5, 10, 15, 20, 30, 45, 60].map(m => ({ id: String(m), label: m + " min" }))
        onPicked: id => Countdown.start(Number(id))
    }
    Text {
        visible: !Countdown.running && !Countdown.paused
        width: parent.width; wrapMode: Text.WordWrap
        text: "For any other time, type “timer 25” or “timer 1h 30m” in the launcher."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }
}
