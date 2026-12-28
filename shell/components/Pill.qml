// Pill.qml - the live part of the bottom bar (Dock.qml), right of the app menu. It shows one thing at
// a time and changes width to fit it:
//   osd     volume, brightness or mic, for as long as Osd.qml flashes it (no window of its own then)
//   ring    the timer has run out: click stops it
//   media   what is playing, with its controls
//   news    the ticker (Ticker.qml), when it is on in Settings > News
//   idle    nothing to say: just the timer button
// A new notification brings the news up for a moment. With both media and news there is a pair of
// marks to switch, and the wheel does it too. The button at the right end shows the time left on the
// timer and opens the panel (flyout/PillFlyout.qml), as a right click anywhere on the pill does.
// Nothing here repaints on its own except a running timer, once a second.
import QtQuick
import Quickshell
import ".."

Island {
    id: root
    property string screenName: ""
    property real room: 520         // widest it may get
    property bool live: true        // the bar is on screen

    // ---- what is up ----
    readonly property var player: SysState.player
    readonly property bool playing: player !== null && player.isPlaying
    property bool lingering: false  // paused a moment ago: stay, so it can be resumed from here
    onPlayingChanged: { if (playing) { linger.stop(); lingering = false; } else { lingering = player !== null; linger.restart(); } }
    Timer { id: linger; interval: 30000; onTriggered: root.lingering = false }
    readonly property bool hasMedia: player !== null && (playing || lingering || (hov.hovered && base === "media"))

    readonly property var views: (hasMedia ? ["media"] : []).concat(Config.tickerOn ? ["news"] : [])
    property string picked: ""      // chosen by hand; holds while that view exists
    onHasMediaChanged: if (hasMedia) picked = ""      // something started playing
    property bool newsFlash: false
    Connections {
        target: Notifs
        function onTickerAdded() { if (Config.tickerOn && Config.tickerNotifs) { root.newsFlash = true; flash.restart(); } }
    }
    Timer { id: flash; interval: 8000; onTriggered: if (hov.hovered) restart(); else root.newsFlash = false }

    property string base: "idle"    // the lasting view
    function settle() { base = views.length === 0 ? "idle" : newsFlash && views.indexOf("news") >= 0 ? "news" : views.indexOf(picked) >= 0 ? picked : views[0]; }
    onViewsChanged: settle()
    onPickedChanged: settle()
    onNewsFlashChanged: settle()
    Component.onCompleted: settle()
    function flip() {
        if (views.length < 2) return;
        const next = views[(views.indexOf(base) + 1) % views.length];
        newsFlash = false; picked = next;
    }

    readonly property bool osd: Osd.shown && live && Config.isUiScreen(screenName)
    readonly property string mode: osd ? "osd" : Countdown.ringing ? "ring" : base

    function openPanel() {
        if (Countdown.ringing) { Countdown.stop(); return; }
        FlyoutState.setAnchor("pill", root.mapToItem(null, root.width / 2, 0).x);
        FlyoutState.toggle("pill", root.screenName);
    }

    // ---- size ----
    readonly property real tail: tools.width + Theme.space(2)
    width: Math.round(Math.max(tail, Math.min(room, mode === "osd" ? 300
        : mode === "ring" ? Math.max(200, ringText.implicitWidth + 80)
        : mode === "media" ? 62 + Math.max(110, Math.min(230, media.textW)) + ctl.width + tail
        : mode === "news" ? 520 : tail)))
    Behavior on width { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeBase } }

    HoverHandler { id: hov }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: root.openPanel()
        onWheel: wheel => { if (!spin.running) { spin.restart(); root.flip(); } }
    }
    Timer { id: spin; interval: 250 }

    // One view: fades and slides in from below, out upwards.
    component View: Item {
        property string kind: ""
        readonly property bool on: root.mode === kind
        anchors { top: parent.top; bottom: parent.bottom }
        opacity: on ? 1 : 0
        visible: opacity > 0.01
        enabled: on
        transform: Translate { y: on ? 0 : 10; Behavior on y { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } } }
        Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeFast } }
    }

    Item {
        id: stage
        anchors { fill: parent; margins: 1 }
        clip: true

        View { kind: "osd"; width: parent.width; OsdFace { anchors.fill: parent } }

        View {
            kind: "ring"
            width: parent.width
            Row {
                anchors.centerIn: parent
                spacing: Theme.space(3)
                StatusIcon { anchors.verticalCenter: parent.verticalCenter; kind: "timer"; size: 22; tone: Theme.accent }
                Text {
                    id: ringText
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Time's up"
                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Countdown.totalText
                    color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                }
            }
            Accessible.role: Accessible.Button
            Accessible.name: "Time's up, stop the timer"
            Accessible.onPressAction: Countdown.stop()
        }

        View {
            id: media
            kind: "media"
            readonly property real textW: Math.max(title.implicitWidth, artist.implicitWidth) + 4
            width: Math.max(0, parent.width - root.tail)
            MediaArt { id: art; x: 8; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40 }
            Column {   // names come from the player: PlainText only
                anchors { left: art.right; leftMargin: Theme.space(3); right: ctl.left; rightMargin: Theme.space(2); verticalCenter: parent.verticalCenter }
                Text {
                    id: title
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                    text: root.player ? (root.player.trackTitle || root.player.identity || "Unknown title") : ""
                    color: Theme.fg; font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                }
                Text {
                    id: artist
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                    visible: text !== ""
                    text: root.player ? (root.player.trackArtist || (root.player.trackTitle ? root.player.identity : "")) : ""
                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                }
            }
            Row {
                id: ctl
                readonly property bool wide: root.room >= 330   // little room: only play / pause
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                PillBtn { visible: ctl.wide; glyph: "prev"; name: "Previous"; enabled: root.player !== null && root.player.canGoPrevious; onClicked: root.player.previous() }
                PillBtn { glyph: root.playing ? "pause" : "play"; name: root.playing ? "Pause" : "Play"; enabled: root.player !== null && root.player.canTogglePlaying; onClicked: root.player.togglePlaying() }
                PillBtn { visible: ctl.wide; glyph: "next"; name: "Next"; enabled: root.player !== null && root.player.canGoNext; onClicked: root.player.next() }
            }
        }

        View {
            kind: "news"
            width: Math.max(0, parent.width - root.tail)
            clip: true
            Ticker {
                anchors { left: parent.left; leftMargin: Theme.space(3); right: parent.right; verticalCenter: parent.verticalCenter }
                height: Config.barHeight
                screenName: root.screenName
            }
        }

        Row {   // always there, but gives its place to the volume and the ringing timer
            id: tools
            anchors { right: parent.right; rightMargin: Theme.space(1); verticalCenter: parent.verticalCenter }
            opacity: root.mode === "osd" || root.mode === "ring" ? 0 : 1
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.fast) } }
            Item {   // which view is up
                visible: root.views.length > 1
                width: 26; height: 32
                Accessible.role: Accessible.Button
                Accessible.name: root.base === "media" ? "Show the news" : "Show what is playing"
                Accessible.onPressAction: root.flip()
                Row {
                    anchors.centerIn: parent
                    spacing: 4
                    Repeater {
                        model: root.views
                        Rectangle {
                            required property string modelData
                            width: modelData === root.base ? 12 : 4; height: 4
                            radius: Theme.vista ? 2 : 0
                            color: modelData === root.base ? Theme.accent : Theme.dim
                        }
                    }
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.flip() }
            }
            PillBtn {
                glyph: "timer"
                name: Countdown.active ? "Timer, " + Countdown.text + (Countdown.paused ? ", paused" : "") : "Timer and media"
                text: Countdown.running || Countdown.paused ? Countdown.text : ""
                tone: Countdown.running ? Theme.accent : Countdown.paused ? Theme.dim : Theme.fg
                lit: FlyoutState.open && FlyoutState.kind === "pill"
                onClicked: root.openPanel()
            }
        }

        Rectangle {   // time left, along the bottom
            visible: Countdown.running || Countdown.paused
            anchors { bottom: parent.bottom; left: parent.left; leftMargin: Theme.vista ? 12 : root.cut }
            height: 2
            width: (parent.width - (Theme.vista ? 24 : root.cut)) * Countdown.frac
            color: Countdown.paused ? Theme.dim : Theme.accent
        }
    }
}
