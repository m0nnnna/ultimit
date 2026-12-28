// Ticker.qml - the headline strip inside the top bar (TopBar.qml fills the bar's middle with it).
// Accent "NEWS" tab on the left (with the number of unread notifications), then one line that stands
// still and fades to the next every few seconds: desktop notifications first (accent-marked: icon,
// app, summary, body; Notifs.tickerItems), then the headlines. A notification that arrives shows at
// once. Nothing repaints between two changes. Hovering holds the line. Click: a headline opens its
// link, a notification runs its default action (else opens the notification centre); right-click on
// a notification clears it from the ticker. Reduced motion: the lines switch without the fade.
import QtQuick
import Quickshell
import ".."

Item {
    id: root

    property string screenName: ""
    readonly property bool compact: width < 300   // no room (Pill.qml on a small screen): only the headline
    // Paused while a fullscreen window covers this screen (the bar is hidden then anyway).
    readonly property bool covered: Config.isCovered(root.screenName)

    // Headlines: real feed items (Feeds.qml) once any feed has loaded, else the built-in ones from Config.
    // { kind: "news"|"notif", t: time label, h: headline, link: http(s) URL or "", ... }
    readonly property var entries: {
        const out = [];
        if (Config.tickerNotifs)
            for (const n of Notifs.tickerItems)
                out.push({ kind: "notif", nid: n.nid, app: n.app, icon: n.icon, h: n.title, b: n.body, urgency: n.urgency, link: "" });
        const news = Feeds.hasItems ? Feeds.shown : Config.headlines.map(n => ({ t: n.t, h: n.h, link: "" }));
        for (const n of news) out.push({ kind: "news", t: n.t, h: n.h, link: n.link || "" });
        return out;
    }
    readonly property int unread: Config.tickerNotifs ? Notifs.tickerItems.length : 0

    // ---- which line is up ----
    // `shown` is what is on screen, `idx` its place in `entries`; they part only during a fade and
    // while the pointer holds the line, so a click always acts on what was read.
    readonly property int holdMs: 8000
    property int idx: 0
    property var shown: null
    Component.onCompleted: if (!root.shown) root.settle()
    readonly property bool notif: shown !== null && shown.kind === "notif"
    readonly property bool actionable: shown !== null && (notif || shown.link !== "")
    function same(a, b) { return !!a && !!b && a.kind === b.kind && (a.kind === "notif" ? a.nid === b.nid : a.h === b.h && a.link === b.link); }
    function goTo(i) {
        root.idx = i;
        rotate.restart();
        if (Config.motion && !Config.fxLight && root.visible) swap.restart(); else root.settle();
    }
    function settle() { root.shown = root.entries.length > 0 ? root.entries[Math.min(root.idx, root.entries.length - 1)] : null; }

    // The list changed (feeds refreshed, a notification updated or cleared): stay on the line that
    // is up if it is still there, else move to the one that took its place.
    onEntriesChanged: {
        const i = root.entries.findIndex(e => root.same(e, root.shown));
        if (i >= 0 && !swap.running) { root.idx = i; root.shown = root.entries[i]; }
        else if (i < 0) root.goTo(root.entries.length > 0 ? Math.min(root.idx, root.entries.length - 1) : 0);
    }
    property bool pendingNew: false   // a notification came in while the pointer held the line
    Connections {
        target: Notifs
        function onTickerAdded() {
            if (!Config.tickerNotifs) return;
            if (hover.containsMouse) root.pendingNew = true; else root.goTo(0);
        }
    }
    Timer {
        id: rotate
        interval: root.holdMs
        repeat: true
        running: root.visible && root.entries.length > 1 && !hover.containsMouse && !root.covered && !Config.desktopPaused
        onTriggered: root.goTo((root.idx + 1) % root.entries.length)
    }
    SequentialAnimation {
        id: swap
        NumberAnimation { target: line; property: "opacity"; to: 0; duration: Config.dur(Theme.motion.base); easing.type: Theme.easeFast }
        ScriptAction { script: root.settle() }
        NumberAnimation { target: line; property: "opacity"; to: 1; duration: Config.dur(Theme.motion.base); easing.type: Theme.easeFast }
    }

    Rectangle {
        id: tab
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
        visible: !root.compact
        width: root.compact ? 0 : tabText.implicitWidth + Theme.space(7)
        // solid accent only while something is unread
        color: root.unread > 0 ? Theme.accent : Theme.field
        Text {
            id: tabText
            anchors.centerIn: parent
            text: root.unread > 0 ? "NEWS " + root.unread : "NEWS"
            color: root.unread > 0 ? Theme.onAccent : Theme.accent
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
            font.features: Theme.tnum
        }
    }

    // Feed and notification text is untrusted: PlainText only.
    Row {
        id: line
        anchors { left: tab.right; leftMargin: root.compact ? 0 : Theme.space(4); verticalCenter: parent.verticalCenter }
        readonly property real room: root.width - tab.width - (root.compact ? 0 : Theme.space(8))   // what the line may take up
        spacing: Theme.space(2)
        visible: root.shown !== null

        Rectangle {   // notification marker: accent bar
            id: mark
            visible: root.notif
            anchors.verticalCenter: parent.verticalCenter
            width: 3; height: Theme.icon.sm
            color: root.notif && root.shown.urgency === 2 ? Theme.bad : Theme.accent
        }
        Image {
            id: icon
            visible: root.notif && status === Image.Ready
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.icon.sm; height: Theme.icon.sm
            source: root.notif ? root.shown.icon : ""
            sourceSize: Qt.size(Theme.icon.sm * 2, Theme.icon.sm * 2)
            asynchronous: true
        }
        Text {   // time label (news) / app name (notification)
            id: label
            text: !root.shown ? "" : root.notif ? root.shown.app.toUpperCase() : root.shown.t
            visible: text !== "" && !root.compact
            textFormat: Text.PlainText
            color: !root.notif ? Theme.fg : root.shown.urgency === 2 ? Theme.bad : Theme.accent
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.6
        }
        Text {
            id: headline
            text: root.shown ? root.shown.h : ""
            textFormat: Text.PlainText
            maximumLineCount: 1
            elide: Text.ElideRight
            width: Math.max(0, Math.min(implicitWidth, line.room - x))
            color: hover.hot ? Theme.accent : (root.notif ? Theme.fg : Theme.dim)
            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.6
            font.underline: hover.hot
        }
        Text {
            text: root.notif ? root.shown.b : ""
            visible: text !== "" && line.room - x > 60
            textFormat: Text.PlainText
            maximumLineCount: 1
            elide: Text.ElideRight
            width: Math.max(0, Math.min(implicitWidth, line.room - x))
            color: Theme.dim
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.6
        }
    }

    // Hover holds the line; the click area is the line itself, not the empty bar beside it.
    MouseArea {
        id: hover
        readonly property bool hot: containsMouse && root.actionable
        anchors { left: tab.right; top: parent.top; bottom: parent.bottom }
        width: Math.min(line.width + Theme.space(8), root.width - tab.width)
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: root.actionable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onContainsMouseChanged: if (!containsMouse && root.pendingNew) { root.pendingNew = false; root.goTo(0); }
        onClicked: mouse => {
            const e = root.shown;
            if (!e) return;
            if (e.kind === "notif") {
                if (mouse.button === Qt.RightButton) { Notifs.tickerRemove(e.nid); return; }
                if (!Notifs.invokeDefault(e.nid)) FlyoutState.openFlyout("clock", root.screenName);
            } else if (mouse.button === Qt.LeftButton && e.link !== "") Feeds.open(e.link);
        }
    }
}
