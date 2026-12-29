// Pill.qml - the live part of the bottom bar (Dock.qml), right of the app menu. It shows one thing at
// a time and changes width to fit it:
//   osd     volume, brightness or mic, for as long as Osd.qml flashes it (no window of its own then)
//   ring    the timer has run out: click stops it
//   media   what is playing, with its controls and, along the bottom edge, the place in the track
//   store   what STORE installs or removes (StoreJobs.qml): name, step, percentage and a line along the
//           bottom edge. While flatpak gives no percentage it shows dots and an empty line, no guess
//   news    the ticker (Ticker.qml), when it is on in Settings > News
//   idle    nothing to say: just the timer button
// That is also the order they come in. A new notification brings the news up for a moment, a new
// install the store. With more than one of them there are marks to switch, and the wheel does it too. The button at the right end shows the time left on the
// timer, with a ring that empties, and opens the panel (flyout/PillFlyout.qml), as a right click
// anywhere on the pill does.
//
// Room is given out in this order: the timer's digits, play / pause and the cover, the switch marks,
// previous / next, the title, the artist. A title that does not fit on one line takes the artist's
// line too; when only a few letters would be left there is no text at all, just the cover (hover
// tells the title, the panel has everything). When many windows squeeze the pill below its usual 200
// (Dock.qml, pillMin) the cover goes too, then play / pause; the timer always stays whole (`least`).
// Every view is laid out at its final width and only uncovered by the pill's width animation, so text
// never reflows on the way. Nothing here repaints on its own except a running timer, once a second,
// and the track's line, a pixel at a time.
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

    readonly property bool hasStore: StoreJobs.busy
    property bool storeFlash: false
    onHasStoreChanged: { storeFlash = hasStore; if (hasStore) storeFlashEnd.restart(); }
    Timer { id: storeFlashEnd; interval: 6000; onTriggered: root.storeFlash = false }

    readonly property var views: (hasMedia ? ["media"] : []).concat(hasStore ? ["store"] : [], Config.tickerOn ? ["news"] : [])
    property string picked: ""      // chosen by hand; holds while that view exists
    onHasMediaChanged: if (hasMedia) picked = ""      // something started playing
    property bool newsFlash: false
    Connections {
        target: Notifs
        function onTickerAdded() { if (Config.tickerOn && Config.tickerNotifs) { root.newsFlash = true; flash.restart(); } }
    }
    Timer { id: flash; interval: 8000; onTriggered: if (hov.hovered) restart(); else root.newsFlash = false }

    // The lasting view. The volume and the ringing timer only cover it (`mode`), so it is still there after them.
    property string base: "idle"
    function settle() {
        const has = v => views.indexOf(v) >= 0;
        base = views.length === 0 ? "idle" : newsFlash && has("news") ? "news" : storeFlash && has("store") ? "store" : has(picked) ? picked : views[0];
    }
    onViewsChanged: settle()
    onPickedChanged: settle()
    onNewsFlashChanged: settle()
    onStoreFlashChanged: settle()
    Component.onCompleted: settle()
    readonly property string nextView: views.length < 2 ? "" : views[(views.indexOf(base) + 1) % views.length]
    function flip() {
        if (nextView === "") return;
        const next = nextView;
        newsFlash = false; storeFlash = false; picked = next;
    }

    readonly property bool osd: Osd.shown && live && Config.isUiScreen(screenName)
    readonly property string mode: osd ? "osd" : Countdown.ringing ? "ring" : base

    Binding {   // for `qs ipc call bar state`
        when: root.visible
        target: BarUi; property: "pill"
        value: ({ mode: root.mode, views: root.views, store: root.hasStore ? storePct.text : "" })
    }

    function openPanel() {
        WindowUi.hideTip();
        if (Countdown.ringing) { Countdown.stop(); return; }
        FlyoutState.setAnchor("pill", root.mapToItem(null, root.width / 2, 0).x);
        FlyoutState.toggle("pill", root.screenName);
    }

    // ---- size: fixed parts first, text gets what is left ----
    readonly property real inner: Math.max(0, room - 2)      // inside the edge
    readonly property int marksW: views.length > 2 ? 34 : 26
    readonly property real baseTail: timerBtn.width + Theme.space(3)      // timer button, 4 px right of it and 8 left
    readonly property int coverW: 8 + 40                     // left margin, cover
    readonly property int btnW: 32
    readonly property real least: Math.max(96, Math.ceil(baseTail) + 3)    // the timer with its digits, or a short volume / "Time's up"
    readonly property bool coverFits: inner >= coverW + 4 + btnW + baseTail
    readonly property bool playFits: inner >= 8 + btnW + baseTail
    readonly property bool storeCoverFits: inner >= coverW + 4 + pctW + baseTail
    readonly property bool pctFits: inner >= 8 + pctW + baseTail
    readonly property int leastNews: 40
    readonly property bool newsMarksFit: inner >= baseTail + marksW + leastNews
    readonly property bool marksFit: inner >= coverW + 4 + btnW + baseTail + marksW
    readonly property bool storeMarksFit: inner >= coverW + 4 + pctW + baseTail + marksW
    readonly property bool showMarks: views.length > 1 && (base === "news" ? newsMarksFit : base === "store" ? storeMarksFit : marksFit)
    readonly property real tail: baseTail + (showMarks ? marksW : 0)      // what the tools take now
    readonly property real mediaTail: baseTail + (views.length > 1 && marksFit ? marksW : 0)
    readonly property real newsTail: baseTail + (views.length > 1 && newsMarksFit ? marksW : 0)

    readonly property string titleText: player ? String(player.trackTitle || player.identity || "Unknown title").replace(/\s+/g, " ") : ""
    readonly property string artistText: player ? String(player.trackArtist || (player.trackTitle ? player.identity : "") || "").replace(/\s+/g, " ") : ""
    TextMetrics { id: titleM; text: root.titleText; font { family: Theme.ui; pixelSize: Theme.type.body; weight: Font.DemiBold } }
    TextMetrics { id: artistM; text: root.artistText; font { family: Theme.ui; pixelSize: Theme.type.label } }
    readonly property real titleW: Math.ceil(titleM.advanceWidth) + 2
    readonly property real artistW: Math.ceil(artistM.advanceWidth) + 2

    readonly property int leastText: 96      // narrower than this a cut title is a few letters
    readonly property bool allControls: inner >= coverW + 4 + 3 * btnW + mediaTail
    readonly property real ctlW: (allControls ? 3 : 1) * btnW
    readonly property real textRoom: Math.min(300, Math.floor(inner - coverW - ctlW - mediaTail - Theme.space(5)))   // 12 px before the text, 8 after
    readonly property bool titleFits: titleW <= textRoom
    readonly property bool showText: titleFits || textRoom >= leastText
    readonly property bool showArtist: titleFits && artistText !== "" && textRoom >= Math.min(leastText, artistW)
    readonly property real textW: !showText ? 0 : !titleFits ? textRoom : Math.max(titleW, showArtist ? Math.min(textRoom, artistW) : 0)
    readonly property real mediaW: coverFits ? coverW + (showText ? textW + Theme.space(5) : 4) + ctlW   // without the tools
        : playFits ? 8 + btnW : 0

    // The store view: the percentage always has its place, the text gets what is left.
    readonly property int pctW: 40
    TextMetrics { id: storeNameM; text: StoreJobs.name; font: titleM.font }
    TextMetrics { id: storeDetailM; text: StoreJobs.detail; font: artistM.font }
    readonly property real storeTail: baseTail + (views.length > 1 && storeMarksFit ? marksW : 0)
    readonly property real storeRoom: Math.min(260, Math.floor(inner - coverW - pctW - storeTail - Theme.space(5)))
    readonly property real storeWish: Math.ceil(Math.max(storeNameM.advanceWidth, storeDetailM.advanceWidth)) + 2
    readonly property bool showStoreText: storeRoom >= Math.min(leastText, storeWish)
    readonly property real storeTextW: showStoreText ? Math.min(storeRoom, storeWish) : 0
    readonly property real storeW: storeCoverFits ? coverW + (showStoreText ? storeTextW + Theme.space(5) : 4) + pctW
        : pctFits ? 8 + pctW : 0

    readonly property real newsW: inner - newsTail >= leastNews ? inner - newsTail : 0
    readonly property real osdW: Math.min(room, 300)
    readonly property bool osdTiny: osdW < 150      // no room for a track: icon and number
    readonly property real ringW: Math.min(room, Math.max(200, ringText.implicitWidth + ringTotal.implicitWidth + 70))

    // Animate content changes, but yield space to a newly opened window immediately.
    width: Math.max(0, Math.min(room, implicitWidth))
    implicitWidth: Math.round(Math.min(room, mode === "osd" ? osdW : mode === "ring" ? ringW
        : mode === "media" ? 2 + mediaW + mediaTail
        : mode === "store" ? 2 + storeW + storeTail
        : mode === "news" ? 2 + newsW + newsTail : 2 + baseTail))
    Behavior on implicitWidth { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeBase } }

    // The title (or what is being installed), while it is cut or not shown at all.
    readonly property bool tipWanted: hov.hovered && !FlyoutState.open
        && (mode === "media" ? !showText || titleLine.truncated : mode === "store" && (!showStoreText || storeName.truncated || storeDetail.truncated))
    onTipWantedChanged: { if (tipWanted) tipDelay.restart(); else { tipDelay.stop(); if (tipUp) { tipUp = false; WindowUi.hideTip(); } } }
    property bool tipUp: false
    Timer {
        id: tipDelay
        interval: 350
        onTriggered: {
            root.tipUp = true;
            WindowUi.showBarTip(root.mode === "store" ? StoreJobs.name + "\n" + StoreJobs.detail
                : root.titleText + (root.artistText !== "" ? "\n" + root.artistText : ""), root.mapToItem(null, root.width / 2, 0).x, root.screenName);
        }
    }

    HoverHandler { id: hov }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: root.openPanel()
        onWheel: wheel => { if (!spin.running) { spin.restart(); root.flip(); } }
    }
    Timer { id: spin; interval: 250 }

    // One view: fades and slides in from below, out upwards. Its content is `fit` wide whatever the
    // pill's width is at the moment; what does not fit yet is clipped, clear of the tools.
    component View: Item {
        id: view
        property string kind: ""
        property real fit: 0
        property bool whole: false      // covers the tools too
        default property alias content: holder.data
        readonly property bool on: root.mode === kind
        anchors { top: parent.top; bottom: parent.bottom }
        width: Math.max(0, Math.min(fit, parent.width - (whole ? 0 : root.tail)))
        clip: true
        opacity: on ? 1 : 0
        visible: opacity > 0.01
        enabled: on
        transform: Translate { y: view.on ? 0 : 10; Behavior on y { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } } }
        Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeFast } }
        Item { id: holder; width: view.fit; height: view.height }
    }

    Item {
        id: stage
        anchors { fill: parent; margins: 1 }
        clip: true

        View {
            kind: "osd"
            whole: true
            fit: root.osdW - 2
            OsdFace { visible: !root.osdTiny; anchors.fill: parent }
            Row {
                visible: root.osdTiny
                anchors.centerIn: parent
                spacing: Theme.space(2)
                StatusIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    size: 22
                    kind: Osd.kind === "volume" ? "volume" : Osd.kind === "mic" ? "mic" : "sun"
                    tone: Osd.muted ? Theme.dim : Theme.accent
                    muted: Osd.muted
                    level: Osd.value <= 0 ? 0 : Osd.value < 34 ? 1 : Osd.value < 67 ? 2 : 3
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30; horizontalAlignment: Text.AlignRight
                    text: Osd.muted ? "--" : Math.round(Osd.value)
                    color: Theme.fg; font.family: Theme.mono; font.pixelSize: Theme.type.label
                }
            }
        }

        View {
            kind: "ring"
            whole: true
            fit: root.ringW - 2
            Row {
                anchors.centerIn: parent
                spacing: Theme.space(3)
                StatusIcon { visible: root.ringW >= ringText.implicitWidth + 50; anchors.verticalCenter: parent.verticalCenter; kind: "bell"; size: 22; tone: Theme.warn }
                Text {
                    id: ringText
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Time's up"
                    color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                }
                Text {
                    id: ringTotal
                    visible: root.ringW >= ringText.implicitWidth + implicitWidth + 62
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
            fit: root.mediaW
            MediaArt { id: art; visible: root.coverFits; x: 8; anchors.verticalCenter: parent.verticalCenter; width: 40; height: 40 }
            Column {   // names come from the player: PlainText only
                visible: root.showText
                anchors { left: art.right; leftMargin: Theme.space(3); verticalCenter: parent.verticalCenter }
                width: root.textW
                Text {
                    id: titleLine
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                    wrapMode: root.titleFits ? Text.NoWrap : Text.Wrap
                    maximumLineCount: root.titleFits ? 1 : 2
                    lineHeight: root.titleFits ? 1 : 0.9
                    text: root.titleText
                    color: root.playing ? Theme.fg : Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                    visible: root.showArtist
                    text: root.artistText
                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                }
            }
            Row {
                id: ctl
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                PillBtn { visible: root.allControls; glyph: "prev"; name: "Previous"; enabled: root.player !== null && root.player.canGoPrevious; onClicked: root.player.previous() }
                PillBtn { visible: root.playFits; glyph: root.playing ? "pause" : "play"; name: root.playing ? "Pause" : "Play"; enabled: root.player !== null && root.player.canTogglePlaying; onClicked: root.player.togglePlaying() }
                PillBtn { visible: root.allControls; glyph: "next"; name: "Next"; enabled: root.player !== null && root.player.canGoNext; onClicked: root.player.next() }
            }
            Accessible.role: Accessible.Grouping
            Accessible.name: root.titleText + (root.artistText !== "" ? ", " + root.artistText : "")
        }

        View {
            kind: "store"
            fit: root.storeW
            Rectangle {
                id: storeArt
                visible: root.storeCoverFits
                x: 8; anchors.verticalCenter: parent.verticalCenter
                width: 40; height: 40
                radius: Theme.vista ? 8 : 0
                color: Theme.hover; border.width: 1; border.color: Theme.line
                StatusIcon { anchors.centerIn: parent; kind: "download"; size: 22; tone: Theme.accent }
            }
            Column {   // names come from the catalogue: PlainText only
                visible: root.showStoreText
                anchors { left: storeArt.right; leftMargin: Theme.space(3); verticalCenter: parent.verticalCenter }
                width: root.storeTextW
                Text {
                    id: storeName
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                    text: StoreJobs.name
                    color: Theme.fg; font: titleM.font
                }
                Text {
                    id: storeDetail
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; maximumLineCount: 1
                    text: StoreJobs.detail
                    color: Theme.dim; font: artistM.font
                }
            }
            Text {
                id: storePct
                visible: root.pctFits
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: root.pctW; horizontalAlignment: Text.AlignRight
                text: StoreJobs.pct >= 0 ? StoreJobs.pct + "%" : "···"
                color: StoreJobs.pct >= 0 ? Theme.fg : Theme.dim
                font.family: Theme.mono; font.pixelSize: Theme.type.body; font.features: Theme.tnum
            }
            Accessible.role: Accessible.ProgressBar
            Accessible.name: StoreJobs.name + ", " + StoreJobs.detail + (StoreJobs.pct >= 0 ? ", " + StoreJobs.pct + "%" : "")
        }

        View {
            kind: "news"
            fit: root.newsW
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
                visible: root.showMarks
                width: root.marksW; height: 32
                Accessible.role: Accessible.Button
                Accessible.name: root.nextView === "news" ? "Show the news" : root.nextView === "store" ? "Show the installation" : "Show what is playing"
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
            PillBtn {   // running: accent, a clock; paused: dim, two bars
                id: timerBtn
                readonly property bool counting: Countdown.running || Countdown.paused
                glyph: Countdown.paused ? "pause" : "timer"
                name: Countdown.active ? "Timer, " + Countdown.text + (Countdown.paused ? ", paused" : "") : "Timer and media"
                text: counting ? Countdown.text : ""
                textSize: Countdown.leftSec >= 3600 ? Theme.type.label : Theme.type.body   // 1:05:00 has to fit the smallest pill
                ring: counting ? Countdown.frac : -1
                tone: Countdown.running ? Theme.accent : Countdown.paused ? Theme.dim : Theme.fg
                lit: FlyoutState.open && FlyoutState.kind === "pill"
                onClicked: root.openPanel()
            }
        }

        Rectangle {   // how far the install is, in the same place as the track's line; empty = not known
            visible: root.mode === "store"
            anchors { bottom: parent.bottom; left: parent.left; leftMargin: Theme.vista ? 12 : root.cut }
            height: 2
            width: parent.width - (Theme.vista ? 24 : root.cut)
            color: Theme.lineMid
            Rectangle { height: parent.height; width: Math.round(parent.width * Math.max(0, StoreJobs.pct) / 100); color: Theme.accent }
        }

        Rectangle {   // place in the track, along the bottom
            id: track
            readonly property bool known: root.mode === "media" && root.player !== null && root.player.positionSupported && root.player.lengthSupported && root.player.length > 0
            property real frac: 0
            function look() { if (known) frac = Math.max(0, Math.min(1, root.player.position / root.player.length)); }
            onKnownChanged: look()
            visible: known
            anchors { bottom: parent.bottom; left: parent.left; leftMargin: Theme.vista ? 12 : root.cut }
            height: 2
            width: Math.round((parent.width - (Theme.vista ? 24 : root.cut)) * frac)
            color: root.playing ? Theme.accent : Theme.dim
            Timer {   // about as often as the line grows by a pixel
                interval: track.known ? Math.max(1000, Math.min(10000, root.player.length * 1000 / Math.max(1, root.width))) : 1000
                repeat: true; triggeredOnStart: true
                running: track.known && root.playing && root.live && !Config.desktopPaused
                onTriggered: track.look()
            }
            Connections {
                target: root.player
                function onPositionChanged() { track.look(); }
                function onTrackTitleChanged() { track.look(); }
                function onLengthChanged() { track.look(); }
            }
        }
    }
}
