// QuickSettings.qml - the clock + quick settings panel. The clock and the weather are on top, the power
// row at the bottom, and between them one of three views:
//   Quick     Wi-Fi, Bluetooth, do not disturb, game mode, levels, battery and power profile
//   Activity  what is playing, STORE's running job, the timer (flyout/PillFlyout.qml), the weather
//   Tray      the tray icons the bottom bar has no room for; only there while there are any
// Only the view scrolls. The view switch sits on the side the panel is anchored to (under the clock below
// the top bar, over the power row above the bottom bar), so it stays put when the views differ in height.
// Overlay-layer, full-screen transparent window (click outside / Escape closes). The window's input
// mask leaves the bar band free, so a click on the time (or any bar item) still reaches the bar.
// Keys: Tab walks the controls and scrolls to them, Ctrl+Tab changes the view, Left / Right too on the
// switch, Page Up / Down scroll, Right / Left open and close the list of a Wi-Fi or Bluetooth tile.
// Open with a click on the time, the weather or "+N" in the bar, or
//   qs ipc call quicksettings toggle|open|close|state|look | view quick|activity|tray
// State and side effects live in SysState.qml (ULTIMIT_DRY_RUN=1 logs instead of acting).
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Networking
import Quickshell.Services.SystemTray
import QtQuick.Shapes
import ".."
import "../apps/accessory"
import "flyout"

PanelWindow {
    id: win

    property string screenName: ""

    // Keep the window mapped while the close animation plays.
    property real reveal: SysState.qsOpen ? 1 : 0
    ShowBehavior on reveal {}

    visible: (SysState.qsOpen || reveal > 0) && SysState.isQsScreen(screenName)
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    mask: Region { x: 0; y: Config.insetTop; width: win.width; height: Math.max(0, win.height - Config.insetTop - Config.insetBottom) }
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-quicksettings"
    WlrLayershell.keyboardFocus: (visible && SysState.qsOpen) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // section expansion + inline password state
    property bool wifiOpen: false
    property bool btOpen: false
    property bool outOpen: false
    property string pwFor: ""
    Binding { target: SysState; property: "netFreeze"; value: win.pwFor !== "" }

    readonly property string view: SysState.qsView
    readonly property var views: TrayUi.overflow.length > 0 ? ["quick", "activity", "tray"] : ["quick", "activity"]
    onViewsChanged: if (views.indexOf(view) < 0) SysState.qsView = "quick"
    onViewChanged: { scrollTo.stop(); flick.contentY = 0; tipText = ""; pwFor = ""; Qt.callLater(settle); }
    function stepView(d) { SysState.qsView = views[(views.indexOf(view) + d + views.length) % views.length]; tabs.forceActiveFocus(Qt.TabFocusReason); }

    // Opened with the bar's "+N": start on the first of those tray icons (on the one whose menu was
    // cancelled, when the panel comes back from it). Else nothing has the focus until Tab.
    function takeFocus() {
        const a = view === "tray" ? trayFlow.icons() : [];
        if (a.length === 0) { rest.forceActiveFocus(); return; }
        a[Math.min(trayFlow.at, a.length - 1)].forceActiveFocus(Qt.TabFocusReason);
    }
    // What had the focus may go away (a tray icon, a button of a timer that ended): then Escape would no
    // longer be heard. Move on to the next icon, or to the view switch.
    readonly property Item focused: panel.Window.activeFocusItem
    onFocusedChanged: Qt.callLater(settle)
    function inside(it, top) { for (let p = it; p; p = p.parent) if (p === top) return true; return false; }
    function settle() {
        if (!SysState.qsOpen || !visible) return;
        const f = focused;
        if (!f && !panel.Window.active) return;   // the keyboard is still on its way: then nothing has the active focus
        if (f && f !== keys && f !== activity && f.visible && f.enabled && inside(f, keys)) { reach(f); return; }
        if (view === "tray" && trayFlow.icons().length > 0) takeFocus();
        else tabs.forceActiveFocus(Qt.TabFocusReason);
    }
    // Scroll so that `f` is in view, with some room round it.
    function reach(f) {
        if (!inside(f, body)) return;
        const y = f.mapToItem(body, 0, 0).y, m = Theme.space(3), end = Math.max(0, flick.contentHeight - flick.height);
        let to = flick.contentY;
        if (y + f.height + m > to + flick.height) to = y + f.height + m - flick.height;
        if (y - m < to) to = y - m;
        scroll(Math.max(0, Math.min(end, to)));
    }
    function scroll(y) {
        const end = Math.max(0, flick.contentHeight - flick.height);
        y = Math.max(0, Math.min(end, y));
        if (y === flick.contentY) return;
        scrollTo.stop(); scrollTo.to = y; scrollTo.start();
    }
    function page(d) { scroll((scrollTo.running ? scrollTo.to : flick.contentY) + d * flick.height * 0.8); }

    onVisibleChanged: if (visible && SysState.qsOpen) takeFocus()
    Connections {
        target: SysState
        function onQsOpenChanged() {
            if (!SysState.qsOpen) return;
            Weather.touch();
            win.pwFor = ""; win.wifiOpen = false; win.btOpen = false; win.outOpen = false; win.tipText = "";
            powerRow.disarmAll();
            if (!SysState.qsResume) trayFlow.at = 0;
            scrollTo.stop(); flick.contentY = 0;
            win.takeFocus();
        }
        function onQsEntered() { trayFlow.at = 0; Qt.callLater(win.takeFocus); }
    }
    Connections { target: TrayUi; function onOverflowChanged() { Qt.callLater(win.settle); } }
    Connections {
        target: Config
        function onLauncherOpenChanged() { if (Config.launcherOpen) SysState.closeQs(); }
    }
    // for `quicksettings look` (scripts/test/52_quicksettings.sh)
    property string registered: ""
    Component.onCompleted: { registered = screenName; SysState.qsPanels[registered] = win; }
    Component.onDestruction: if (SysState.qsPanels[registered] === win) delete SysState.qsPanels[registered]
    function describe() {
        const box = it => { const p = it.mapToItem(null, 0, 0); return { x: Math.round(p.x), y: Math.round(p.y), w: Math.round(it.width), h: Math.round(it.height) }; };
        const f = focused && focused !== rest && inside(focused, keys) ? focused : null;
        return {
            open: SysState.qsOpen, view: view, views: views, wifi: wifiOpen, bt: btOpen,
            panel: box(panel), tabs: box(tabs), body: box(flick), power: box(powerRow),
            content: Math.round(flick.contentHeight), scroll: Math.round(flick.contentY), more: moreCue.visible, less: lessCue.visible,
            focus: f ? Object.assign({ name: f === tabs ? "views" : String(f.name || f.tip || f.text || f.icon || "?"), inBody: inside(f, body) }, box(f)) : null,
            armed: outB.armed || hibB.armed || rebB.armed || offB.armed,
            icons: trayFlow.icons().map(i => Object.assign({ name: i.tip }, box(i)))
        };
    }
    // Scan only while the list is on screen.
    Binding {
        target: SysState.wifiDev
        property: "scannerEnabled"
        value: SysState.qsOpen && win.wifiOpen && win.view === "quick" && Networking.wifiEnabled
        when: SysState.wifiDev !== null
    }

    // ---------- private pieces ----------
    readonly property int pad: Theme.space(4)
    readonly property int gap: Theme.space(4)        // between sections
    property string tipText: ""
    property real tipCx: 0
    property real tipTy: 0

    function showTip(text, item) {
        const p = item.mapToItem(panel, item.width / 2, 0);
        win.tipText = text; win.tipCx = p.x; win.tipTy = p.y;
    }

    // thin-line glyph on a 24 grid (paths in Icon.qml's style)
    component Glyph: Item {
        id: gl
        property string path: ""
        property color color: Theme.fg
        property real size: Theme.icon.md
        width: size; height: size
        Shape {
            width: 24; height: 24
            scale: gl.size / 24; transformOrigin: Item.TopLeft
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: "transparent"; strokeColor: gl.color; strokeWidth: 1.5 * 24 / gl.size
                joinStyle: ShapePath.MiterJoin; capStyle: ShapePath.RoundCap
                Behavior on strokeColor { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                PathSvg { path: gl.path }
            }
        }
    }
    readonly property var glyphs: ({
        lock:    "M6 11h12v9H6zM8.5 11V8a3.5 3.5 0 0 1 7 0v3",
        logout:  "M10 4H5v16h5M9 12h11M16 8l4 4-4 4",
        sleep:   "M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z",
        hibernate: "M12 3v18M4.2 7.5l15.6 9M4.2 16.5l15.6-9",
        restart: "M20 12a8 8 0 1 1-2.4-5.7M20 4v5h-5",
        power:   "M12 3v9M6.3 6.6a8 8 0 1 0 11.4 0",
        prev:    "M7 5v14M19 5L9 12l10 7z",
        play:    "M7 4l13 8-13 8z",
        pause:   "M8 4v16M16 4v16",
        next:    "M17 5v14M5 5l10 7-10 7z",
        chevron: "M9 6l6 6-6 6"
    })

    // something to press: with the mouse (its own MouseArea) or, once Tab is on it, Enter / Space
    component Act: Item {
        id: act
        property string name: ""
        signal pressed()
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: act.name
        Accessible.onPressAction: act.pressed()
        Keys.onPressed: event => {
            if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return;
            if (!event.isAutoRepeat) act.pressed();   // a held key must not confirm what it armed
            event.accepted = true;
        }
        Rectangle { z: 5; anchors.fill: parent; visible: act.activeFocus; color: "transparent"; border.width: 1; border.color: Theme.accent }
    }

    // square icon button; `confirm` arms on first click (warn colour, "Click again" tip)
    component IconBtn: Act {
        id: ib
        name: tip
        property string glyph: ""
        property string tip: ""
        property bool confirm: false
        property bool armed: false
        property int box: Theme.space(10)
        signal activated()
        function disarm() { armed = false; }
        function keepArmed() { armT.restart(); }
        onPressed: {
            if (!enabled) return;
            if (confirm && !armed) { armed = true; win.showTip("Click again to confirm", ib); return; }
            armed = false; win.tipText = "";
            activated();
        }
        onArmedChanged: if (!armed && win.tipText === "Click again to confirm") win.tipText = ""
        implicitWidth: box; implicitHeight: box
        opacity: enabled ? 1 : 0.4
        Timer { id: armT; interval: 3000; running: ib.armed; onTriggered: ib.armed = false }
        Rectangle {
            anchors.fill: parent
            color: ib.armed ? Qt.alpha(Theme.warn, 0.22) : (ima.pressed ? Theme.press : (ima.containsMouse && ib.enabled ? Theme.hover : Theme.field))
            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        }
        Glyph { anchors.centerIn: parent; path: win.glyphs[ib.glyph] || ""; color: ib.armed ? Theme.warn : Theme.fg }
        MouseArea {
            id: ima
            anchors.fill: parent; hoverEnabled: true
            cursorShape: ib.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onEntered: tipTimer.restart()
            onExited: { tipTimer.stop(); if (win.tipText === (ib.armed ? "Click again to confirm" : ib.tip)) win.tipText = ""; }
            onClicked: ib.pressed()
        }
        Timer { id: tipTimer; interval: 350; onTriggered: if (ib.tip !== "") win.showTip(ib.tip, ib) }
    }

    // toggle tile: icon + name + one-line state; selection fill when on. `expandable` adds a chevron zone.
    component Tile: Act {
        id: tl
        property string detail: ""
        property bool on: false
        property bool expandable: false
        property bool expanded: false
        default property alias icon: iconSlot.data
        signal toggled()
        signal expandClicked()
        onPressed: toggled()
        Keys.onRightPressed: event => { event.accepted = expandable && !expanded; if (event.accepted) expandClicked(); }
        Keys.onLeftPressed: event => { event.accepted = expandable && expanded; if (event.accepted) expandClicked(); }
        height: Theme.space(14)
        Rectangle {
            anchors.fill: parent
            color: tl.on ? Theme.selection : (tma.pressed ? Theme.press : (tma.containsMouse ? Theme.hover : Theme.field))
            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        }
        Item { id: iconSlot; x: Theme.space(3); anchors.verticalCenter: parent.verticalCenter; width: Theme.icon.md; height: Theme.icon.md }
        Column {
            anchors { left: iconSlot.right; leftMargin: Theme.space(3); right: chev.visible ? chev.left : parent.right; rightMargin: Theme.space(2); verticalCenter: parent.verticalCenter }
            Text {
                width: parent.width; elide: Text.ElideRight
                text: tl.name; color: tl.on ? Theme.accent : Theme.fg
                font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
                Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
            }
            Text {
                width: parent.width; elide: Text.ElideRight
                text: tl.detail; color: Theme.dim
                font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
        }
        MouseArea { id: tma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tl.toggled() }
        Item {
            id: chev
            visible: tl.expandable
            anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
            width: Theme.space(9)
            Rectangle { anchors.fill: parent; color: cma.containsMouse ? Theme.hover : Theme.clear(Theme.hover); Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } } }
            Glyph {
                anchors.centerIn: parent; size: Theme.icon.sm
                path: win.glyphs.chevron; color: tl.expanded ? Theme.accent : Theme.dim
                rotation: tl.expanded ? 90 : 0
                Behavior on rotation { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
            }
            MouseArea { id: cma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tl.expandClicked() }
        }
    }

    // sentence-case row that opens a list
    component Expander: Act {
        id: ex
        name: text
        onPressed: clicked()
        property string text: ""
        property string detail: ""
        property bool open: false
        signal clicked()
        width: parent.width; height: Theme.space(9)
        Rectangle { anchors.fill: parent; color: exm.containsMouse ? Theme.hover : Theme.clear(Theme.hover); Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } } }
        Text {
            id: exl
            x: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
            text: ex.text; color: Theme.fg
            font.family: Theme.ui; font.pixelSize: Theme.type.body
        }
        Glyph {
            id: chev
            anchors { right: parent.right; rightMargin: Theme.space(2); verticalCenter: parent.verticalCenter }
            size: Theme.icon.sm; path: win.glyphs.chevron; color: ex.open ? Theme.accent : Theme.dim
            rotation: ex.open ? 90 : 0
            Behavior on rotation { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
        }
        Text {
            anchors { left: exl.right; leftMargin: Theme.space(3); right: chev.left; rightMargin: Theme.space(2); verticalCenter: parent.verticalCenter }
            horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
            text: ex.detail; color: Theme.dim
            font.family: Theme.ui; font.pixelSize: Theme.type.label
        }
        MouseArea { id: exm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ex.clicked() }
    }
    component LockGlyph: Item {
        property color color: Theme.dim
        width: 10; height: 12
        Rectangle { x: 2; y: 0; width: 6; height: 7; radius: 3; color: "transparent"; border.width: 1; border.color: parent.color }
        Rectangle { x: 0; y: 5; width: 10; height: 7; color: parent.color }
    }
    // segmented control: equal segments in an inset track, the active one filled with the accent;
    // `tabs`: no track, the active one underlined (the view switch)
    component Segmented: Item {
        id: sgc
        property var model: []
        property var labels: ({})
        property string current: ""
        property bool tabs: false
        property var marks: ({})   // value -> colour of a small square in its corner
        signal picked(string value)
        function step(d) {
            const to = model.indexOf(current) + d;
            if (to >= 0 && to < model.length) picked(model[to]);
        }
        height: Theme.space(8)
        activeFocusOnTab: true
        Keys.onLeftPressed: step(-1)
        Keys.onRightPressed: step(1)
        Rectangle { z: 5; anchors.fill: parent; anchors.margins: -2; visible: sgc.activeFocus; color: "transparent"; border.width: 1; border.color: Theme.accent }
        Rectangle { anchors.fill: parent; visible: !sgc.tabs; color: Theme.field }
        Rectangle { width: parent.width; height: 1; anchors.bottom: parent.bottom; visible: sgc.tabs; color: Theme.divider }
        Row {
            anchors.fill: parent; anchors.margins: sgc.tabs ? 0 : 2
            Repeater {
                model: sgc.model
                delegate: Item {
                    id: seg
                    required property string modelData
                    readonly property bool on: sgc.current === modelData
                    width: parent.width / Math.max(1, sgc.model.length); height: parent.height
                    Rectangle {
                        anchors.fill: parent
                        color: seg.on && !sgc.tabs ? Theme.accent : (sma.containsMouse ? Theme.hover : Theme.clear(Theme.hover))
                        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                    }
                    Text {
                        anchors.centerIn: parent; width: parent.width - Theme.space(2); horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                        text: sgc.labels[seg.modelData] || (seg.modelData.charAt(0).toUpperCase() + seg.modelData.slice(1))
                        color: !seg.on ? (sgc.tabs ? Theme.dim : Theme.fg) : sgc.tabs ? Theme.accent : Theme.onAccent
                        font.family: Theme.ui; font.pixelSize: Theme.type.label + 1; font.weight: Font.DemiBold
                        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                    }
                    Rectangle { visible: sgc.tabs && seg.on; width: parent.width; height: 2; anchors.bottom: parent.bottom; color: Theme.accent }
                    Rectangle {
                        visible: !seg.on && sgc.marks[seg.modelData] !== undefined
                        anchors { right: parent.right; top: parent.top; margins: 5 }
                        width: 5; height: 5; color: visible ? sgc.marks[seg.modelData] : "transparent"
                    }
                    MouseArea { id: sma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sgc.picked(seg.modelData) }
                }
            }
        }
    }

    // the faded edge of a view that goes on
    component ScrollCue: Item {
        id: cue
        property bool up: false
        height: Theme.space(7)
        Rectangle {
            anchors.fill: parent
            rotation: cue.up ? 180 : 0
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.clear(Theme.bg1) }
                GradientStop { position: 1; color: Qt.alpha(Theme.bg1, 0.92) }
            }
        }
        Glyph {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: cue.up ? undefined : parent.bottom; top: cue.up ? parent.top : undefined }
            size: Theme.icon.sm; path: win.glyphs.chevron; rotation: cue.up ? -90 : 90
            color: cm.containsMouse ? Theme.accent : Theme.fg
        }
        MouseArea {
            id: cm
            anchors { horizontalCenter: parent.horizontalCenter; bottom: cue.up ? undefined : parent.bottom; top: cue.up ? parent.top : undefined }
            width: Theme.space(12); height: Theme.space(5)
            hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: win.page(cue.up ? -1 : 1)
        }
    }


    // click outside closes
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: SysState.closeQs()
    }

    Surface {
        id: panel
        elevation: 2; shadowNs: "ultimit-quicksettings"; shadowWanted: SysState.qsOpen
        readonly property real topY: Config.barPopupY(height, win.height)
        readonly property real maxH: win.height - Config.insetTop - Config.insetBottom - 6 - 12
        width: 360
        x: win.width - 8 - width
        readonly property real maxBody: maxH - win.pad * 2 - clockHead.height - tabs.height - powerRow.height - win.gap * 3
        height: win.pad * 2 + clockHead.height + tabs.height + powerRow.height + win.gap * 3 + flick.height
        y: topY + (Config.dock ? 1 : -1) * (1 - win.reveal) * Theme.showOffset
        opacity: win.reveal
        transform: Scale {
            origin.x: panel.width; origin.y: Config.dock ? panel.height : 0
            xScale: Theme.showScale + (1 - Theme.showScale) * win.reveal
            yScale: xScale
        }
        MouseArea { anchors.fill: parent }   // swallow clicks

        FocusScope {
            id: keys
            anchors.fill: parent
            anchors.margins: win.pad
            focus: true
            Keys.onEscapePressed: SysState.closeQs()
            Keys.onPressed: event => {
                const ctrl = event.modifiers & Qt.ControlModifier;
                if (ctrl && event.key === Qt.Key_Tab) win.stepView(1);
                else if (ctrl && event.key === Qt.Key_Backtab) win.stepView(-1);
                else if (event.key === Qt.Key_PageDown) win.page(1);
                else if (event.key === Qt.Key_PageUp) win.page(-1);
                else return;
                event.accepted = true;
            }
            Item {   // has the focus while no control does (Qt only moves on from an item that Tab can reach)
                id: rest
                width: 1; height: 1
                Keys.onTabPressed: event => { event.accepted = !(event.modifiers & Qt.ControlModifier); if (event.accepted) nextItemInFocusChain(true).forceActiveFocus(Qt.TabFocusReason); }
                Keys.onBacktabPressed: event => { event.accepted = !(event.modifiers & Qt.ControlModifier); if (event.accepted) nextItemInFocusChain(false).forceActiveFocus(Qt.BacktabFocusReason); }
            }

            // ================= clock and weather =================
            Item {
                id: clockHead
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: dateLine.y + dateLine.implicitHeight
                readonly property var days: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
                readonly property var months: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
                function p2(n) { return String(n).padStart(2, "0"); }
                // Seconds only while the panel is up and nothing (fullscreen, game, idle) pauses the desktop.
                SystemClock { id: qsClock; enabled: SysState.qsOpen; precision: Config.desktopPaused ? SystemClock.Minutes : SystemClock.Seconds }
                readonly property date now: qsClock.date
                Text {
                    id: bigTime
                    anchors { left: parent.left; top: parent.top }
                    // 12-hour, like the bar clock (ClockItem.qml)
                    text: ((clockHead.now.getHours() % 12) || 12) + ":" + clockHead.p2(clockHead.now.getMinutes())
                    color: Theme.fg
                    font.family: Theme.display; font.pixelSize: Theme.ds(44); font.features: Theme.tnum
                }
                Text {   // seconds and AM/PM, small beside the time
                    anchors { left: bigTime.right; leftMargin: Theme.space(2); baseline: bigTime.baseline }
                    text: (Config.desktopPaused ? "" : ":" + clockHead.p2(clockHead.now.getSeconds()) + " ")
                        + (clockHead.now.getHours() < 12 ? "AM" : "PM")
                    color: Theme.dim
                    font.family: Theme.mono; font.pixelSize: Theme.type.title; font.features: Theme.tnum
                }
                Text {
                    id: dateLine
                    anchors { left: parent.left; top: bigTime.bottom; topMargin: Theme.space(1) }
                    text: clockHead.days[clockHead.now.getDay()] + ", " + clockHead.months[clockHead.now.getMonth()] + " " + clockHead.now.getDate() + ", " + clockHead.now.getFullYear()
                    color: Theme.dim
                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                }
                Act {   // the weather in short; the Activity view has the detail
                    visible: Weather.ok
                    name: "Weather: " + Weather.desc + ", " + Weather.tempFull
                    anchors { right: parent.right; top: parent.top }
                    width: Math.max(wxTop.width, wxDesc.width) + Theme.space(4); height: wxDesc.y + wxDesc.height + Theme.space(2)
                    onPressed: SysState.qsView = "activity"
                    Rectangle { anchors.fill: parent; color: wxm.pressed ? Theme.press : (wxm.containsMouse ? Theme.hover : Theme.clear(Theme.hover)) }
                    Row {
                        id: wxTop
                        anchors { right: parent.right; rightMargin: Theme.space(2); top: parent.top; topMargin: Theme.space(2) }
                        spacing: Theme.space(2)
                        WeatherIcon { anchors.verticalCenter: parent.verticalCenter; kind: Weather.kind; size: Theme.icon.md; color: Theme.accent; opacity: Weather.stale ? 0.55 : 1 }
                        Text { text: Weather.tempFull; color: Theme.fg; font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.title; font.features: Theme.tnum }
                    }
                    Text {
                        id: wxDesc
                        anchors { right: parent.right; rightMargin: Theme.space(2); top: wxTop.bottom }
                        width: Math.min(implicitWidth, 120); elide: Text.ElideRight
                        text: Weather.desc; color: Theme.dim
                        font.family: Theme.ui; font.pixelSize: Theme.type.label
                    }
                    MouseArea { id: wxm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: parent.pressed() }
                }
            }

            // ================= the view switch =================
            Segmented {
                id: tabs
                tabs: true
                anchors { left: parent.left; right: parent.right }
                y: Config.dock ? powerRow.y - win.gap - height : clockHead.height + win.gap
                model: win.views
                labels: ({ tray: "Tray  " + TrayUi.overflow.length })
                current: win.view
                marks: {
                    const m = {};
                    if (Countdown.ringing) m.activity = Theme.warn;
                    else if (Countdown.active || StoreJobs.busy || (SysState.player !== null && SysState.player.isPlaying)) m.activity = Theme.accent;
                    if (TrayUi.overflow.some(i => i && i.status === Status.NeedsAttention)) m.tray = Theme.warn;
                    return m;
                }
                onPicked: v => SysState.qsView = v
            }

            // ================= the view =================
            Flickable {
                id: flick
                anchors { left: parent.left; right: parent.right; top: Config.dock ? clockHead.bottom : tabs.bottom; topMargin: win.gap }
                height: Math.min(contentHeight, panel.maxBody)
                contentWidth: width
                contentHeight: body.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                NumberAnimation { id: scrollTo; target: flick; property: "contentY"; duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase }
                onMovementStarted: scrollTo.stop()
                onHeightChanged: Qt.callLater(win.settle)

                Item {
                    id: body
                    width: flick.width
                    height: win.view === "quick" ? quick.height : win.view === "tray" ? trayFlow.height : activity.height

                    Column {
                        id: quick
                        width: parent.width
                        spacing: Theme.space(3)
                        visible: win.view === "quick"
                        // ================= toggle tiles =================
                        Grid {
                            id: tiles
                            width: parent.width
                            columns: 2; spacing: Theme.space(2)
                            readonly property real tw: (width - spacing) / 2
                            Tile {
                                width: tiles.tw
                                visible: SysState.wifiDev !== null
                                name: "Wi-Fi"
                                detail: !Networking.wifiEnabled ? "Off" : (SysState.netKind === "wifi" ? SysState.netName : (SysState.netKind === "eth" ? "Ethernet" : "Not connected"))
                                on: Networking.wifiEnabled
                                expandable: Networking.wifiEnabled; expanded: win.wifiOpen
                                onToggled: SysState.setWifiEnabled(!Networking.wifiEnabled)
                                onExpandClicked: { win.wifiOpen = !win.wifiOpen; if (win.wifiOpen) win.btOpen = false; }
                                StatusIcon { anchors.fill: parent; size: Theme.icon.md; kind: "wifi"; level: 3; on: Networking.wifiEnabled; tone: Networking.wifiEnabled ? Theme.accent : Theme.dim }
                            }
                            Tile {
                                width: tiles.tw
                                visible: SysState.btAvailable
                                name: "Bluetooth"
                                detail: !SysState.btOn ? "Off" : (SysState.btConnectedCount > 0 ? SysState.btConnectedCount + " connected" : "On")
                                on: SysState.btOn
                                expandable: SysState.btOn; expanded: win.btOpen
                                onToggled: SysState.setBtEnabled(!SysState.btOn)
                                onExpandClicked: { win.btOpen = !win.btOpen; if (win.btOpen) win.wifiOpen = false; }
                                StatusIcon { anchors.fill: parent; size: Theme.icon.md; kind: "bt"; state: SysState.btOn ? (SysState.btConnectedCount > 0 ? "connected" : "on") : "off" }
                            }
                            Tile {
                                width: tiles.tw
                                name: "Do not disturb"
                                detail: Notifs.dnd ? "On" : "Off"
                                on: Notifs.dnd
                                onToggled: Notifs.dnd = !Notifs.dnd
                                StatusIcon { anchors.fill: parent; size: Theme.icon.md; kind: "bell"; muted: Notifs.dnd; tone: Notifs.dnd ? Theme.accent : Theme.fg }
                            }
                            Tile {
                                width: tiles.tw
                                name: "Game mode"
                                detail: Config.gameModeActive ? "Active" : (Config.gameModeEnabled ? "Automatic" : "Off")
                                on: Config.gameModeEnabled
                                onToggled: Config.gameModeEnabled = !Config.gameModeEnabled
                                Icon { anchors.centerIn: parent; name: "games"; size: Theme.icon.md; color: Config.gameModeEnabled ? Theme.accent : Theme.fg }
                            }
                        }

                        // ================= Wi-Fi list =================
                        Rectangle {
                            width: parent.width
                            visible: win.wifiOpen && Networking.wifiEnabled && SysState.wifiDev !== null
                            height: visible ? wifiCol.height + Theme.space(4) : 0
                            color: Theme.field
                            Column {
                                id: wifiCol
                                x: Theme.space(2); y: Theme.space(2)
                                width: parent.width - Theme.space(4)
                                Repeater {
                                    model: win.wifiOpen ? SysState.netList.slice(0, 8) : []
                                    delegate: Column {
                                        id: nrow
                                        required property var modelData
                                        readonly property bool connected: modelData.connected
                                        readonly property bool secured: SysState.isSecured(modelData)
                                        readonly property bool busy: modelData.stateChanging || SysState.netBusy === modelData.name
                                        width: parent.width
                                        Act {
                                            id: nact
                                            name: nrow.modelData.name
                                            width: parent.width; height: Theme.space(9)
                                            onPressed: {
                                                if (nrow.connected) { win.pwFor = ""; SysState.disconnectWifi(); }
                                                else if (nrow.secured && !nrow.modelData.known) { win.pwFor = nrow.modelData.name; pw.text = ""; pw.forceActiveFocus(); }
                                                else { win.pwFor = ""; SysState.connectWifi(nrow.modelData.name, ""); }
                                            }
                                            Rectangle {
                                                anchors.fill: parent
                                                color: nrow.connected ? Theme.selection : (nm.containsMouse ? Theme.hover : Theme.clear(Theme.hover))
                                                Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                            }
                                            SignalBars {
                                                x: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                                level: nrow.modelData.signalStrength
                                                color: nrow.connected ? Theme.ok : Theme.fg
                                            }
                                            Text {
                                                x: Theme.space(8); anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width - Theme.space(8) - rightSide.width - Theme.space(4)
                                                elide: Text.ElideRight
                                                text: nrow.modelData.name
                                                color: nrow.connected ? Theme.accent : Theme.fg
                                                font.family: Theme.ui; font.pixelSize: Theme.type.body
                                            }
                                            Row {
                                                id: rightSide
                                                anchors.right: parent.right; anchors.rightMargin: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                                spacing: Theme.space(2)
                                                Text {
                                                    visible: nrow.busy || nrow.connected || nrow.modelData.known
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: nrow.busy ? "Connecting" : (nrow.connected ? "Connected" : "Saved")
                                                    color: nrow.busy ? Theme.warn : (nrow.connected ? Theme.ok : Theme.dim)
                                                    font.family: Theme.ui; font.pixelSize: Theme.type.label
                                                }
                                                LockGlyph { visible: nrow.secured; anchors.verticalCenter: parent.verticalCenter }
                                            }
                                            MouseArea {
                                                id: nm
                                                anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: nact.pressed()
                                            }
                                        }
                                        Item {   // inline password prompt
                                            id: pwBox
                                            width: parent.width
                                            visible: win.pwFor === nrow.modelData.name
                                            height: visible ? Theme.space(11) : 0
                                            Rectangle {
                                                x: Theme.space(8); y: Theme.space(1); width: parent.width - Theme.space(8); height: Theme.space(9)
                                                color: Theme.field
                                                border.width: 1; border.color: pw.activeFocus ? Theme.accent : Theme.line
                                                TextInput {
                                                    id: pw
                                                    anchors.fill: parent; anchors.leftMargin: Theme.space(3); anchors.rightMargin: Theme.space(16)
                                                    verticalAlignment: TextInput.AlignVCenter
                                                    echoMode: TextInput.Password
                                                    passwordCharacter: "•"
                                                    color: Theme.fg
                                                    selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                                                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                                                    clip: true
                                                    Keys.onEscapePressed: { win.pwFor = ""; nact.forceActiveFocus(Qt.TabFocusReason); }
                                                    Keys.onReturnPressed: pwGo.go()
                                                    Keys.onEnterPressed: pwGo.go()
                                                    Text {
                                                        visible: pw.text === ""
                                                        anchors.fill: parent; verticalAlignment: Text.AlignVCenter
                                                        text: "Password"; color: Theme.dim; font: pw.font
                                                    }
                                                }
                                                Text {
                                                    id: pwGo
                                                    anchors.right: parent.right; anchors.rightMargin: Theme.space(3); anchors.verticalCenter: parent.verticalCenter
                                                    text: "Join"; color: pw.text.length >= 8 ? Theme.accent : Theme.dim
                                                    font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.body
                                                    function go() {
                                                        if (pw.text === "") return;
                                                        const p = pw.text; pw.text = ""; win.pwFor = ""; nact.forceActiveFocus(Qt.TabFocusReason);
                                                        SysState.connectWifi(nrow.modelData.name, p);
                                                    }
                                                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: pwGo.go() }
                                                }
                                            }
                                        }
                                    }
                                }
                                Text {
                                    visible: SysState.netList.length === 0
                                    text: "Scanning for networks…"; color: Theme.dim
                                    font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    height: Theme.space(9); verticalAlignment: Text.AlignVCenter; leftPadding: Theme.space(2)
                                }
                            }
                        }

                        // ================= Bluetooth list =================
                        Rectangle {
                            width: parent.width
                            visible: win.btOpen && SysState.btOn && SysState.btAvailable
                            height: visible ? btCol.height + Theme.space(4) : 0
                            color: Theme.field
                            Column {
                                id: btCol
                                x: Theme.space(2); y: Theme.space(2)
                                width: parent.width - Theme.space(4)
                                Repeater {
                                    model: win.btOpen ? SysState.btPaired : []
                                    delegate: Act {
                                        id: brow
                                        required property var modelData
                                        name: modelData.name || modelData.address
                                        onPressed: SysState.btToggleDevice(modelData)
                                        width: parent.width; height: Theme.space(9)
                                        Rectangle {
                                            anchors.fill: parent
                                            color: brow.modelData.connected ? Theme.selection : (bm.containsMouse ? Theme.hover : Theme.clear(Theme.hover))
                                            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                        }
                                        Text {
                                            x: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - stateTxt.implicitWidth - Theme.space(6) - (batTxt.visible ? batTxt.implicitWidth + Theme.space(2) : 0)
                                            elide: Text.ElideRight
                                            text: brow.modelData.name || brow.modelData.address
                                            color: brow.modelData.connected ? Theme.accent : Theme.fg
                                            font.family: Theme.ui; font.pixelSize: Theme.type.body
                                        }
                                        Text {
                                            id: batTxt
                                            visible: brow.modelData.batteryAvailable
                                            anchors.right: stateTxt.left; anchors.rightMargin: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                            text: Math.round(brow.modelData.battery * (brow.modelData.battery <= 1 ? 100 : 1)) + "%"
                                            color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                                        }
                                        Text {
                                            id: stateTxt
                                            anchors.right: parent.right; anchors.rightMargin: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                            text: brow.modelData.connected ? "Disconnect" : "Connect"
                                            color: bm.containsMouse ? Theme.accent : Theme.dim
                                            font.family: Theme.ui; font.pixelSize: Theme.type.label
                                            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                        }
                                        MouseArea { id: bm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: brow.pressed() }
                                    }
                                }
                                Text {
                                    visible: SysState.btPaired.length === 0
                                    text: "No paired devices"; color: Theme.dim
                                    font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    height: Theme.space(9); verticalAlignment: Text.AlignVCenter; leftPadding: Theme.space(2)
                                }
                            }
                        }

                        // ================= sound and display =================
                        SectionLabel { text: "Levels"; visible: SysState.sinkReady || SysState.srcReady || SysState.hasBacklight }
                        Column {
                            width: parent.width
                            spacing: Theme.space(1)
                            visible: SysState.sinkReady || SysState.srcReady || SysState.hasBacklight
                            FlySlider {
                                width: parent.width
                                visible: SysState.sinkReady
                                icon: "volume"; muted: SysState.sinkMuted
                                value: Math.min(100, SysState.sinkVol)
                                onMoved: v => SysState.setSinkVol(v)
                                onMuteClicked: SysState.toggleSinkMute()
                            }
                            Expander {
                                visible: SysState.sinkReady && SysState.sinks.length > 1
                                text: "Output device"
                                detail: SysState.nodeLabel(SysState.sink)
                                open: win.outOpen
                                onClicked: win.outOpen = !win.outOpen
                            }
                            Column {
                                width: parent.width
                                visible: win.outOpen && SysState.sinks.length > 1
                                Repeater {
                                    model: win.outOpen ? SysState.sinks : []
                                    delegate: Act {
                                        id: drow
                                        required property var modelData
                                        name: SysState.nodeLabel(modelData)
                                        onPressed: SysState.setDefaultSink(modelData)
                                        readonly property bool cur: SysState.sink !== null && modelData.id === SysState.sink.id
                                        width: parent.width; height: Theme.space(9)
                                        Rectangle {
                                            anchors.fill: parent
                                            color: drow.cur ? Theme.selection : (dm.containsMouse ? Theme.hover : Theme.clear(Theme.hover))
                                            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                        }
                                        Text {
                                            x: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - Theme.space(4); elide: Text.ElideRight
                                            text: SysState.nodeLabel(drow.modelData)
                                            color: drow.cur ? Theme.accent : Theme.fg
                                            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                            font.family: Theme.ui; font.pixelSize: Theme.type.body
                                        }
                                        MouseArea { id: dm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: drow.pressed() }
                                    }
                                }
                            }
                            FlySlider {
                                width: parent.width
                                visible: SysState.srcReady
                                icon: "mic"; muted: SysState.srcMuted
                                value: Math.min(100, SysState.srcVol)
                                onMoved: v => SysState.setSrcVol(v)
                                onMuteClicked: SysState.toggleSrcMute()
                            }
                            FlySlider {
                                width: parent.width
                                visible: SysState.hasBacklight
                                icon: "sun"; muteable: false; from: 1
                                value: SysState.blPct
                                onMoved: v => SysState.setBrightness(v)
                            }
                        }

                        // ================= battery / power profile =================
                        Column {
                            width: parent.width
                            spacing: Theme.space(2)
                            visible: SysState.hasBattery || SysState.profilesAvailable
                            Item {
                                width: parent.width; height: Theme.space(7)
                                visible: SysState.hasBattery
                                Text {
                                    id: bigPct
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: SysState.battPct + "%"
                                    color: SysState.charging ? Theme.ok : (SysState.battPct <= 15 ? Theme.bad : (SysState.battPct <= 30 ? Theme.warn : Theme.fg))
                                    font.family: Theme.mono; font.pixelSize: Theme.type.title; font.features: Theme.tnum
                                }
                                Text {
                                    anchors { left: bigPct.right; leftMargin: Theme.space(3); right: parent.right; verticalCenter: parent.verticalCenter }
                                    horizontalAlignment: Text.AlignRight; elide: Text.ElideRight
                                    text: SysState.battState + (SysState.battTime !== "" ? " · " + SysState.battTime + (SysState.charging ? " to full" : " left") : "")
                                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                }
                            }
                            Rectangle {   // charge bar
                                width: parent.width; height: 4
                                visible: SysState.hasBattery
                                color: Theme.field
                                Rectangle { height: parent.height; width: parent.width * SysState.battPct / 100; color: Theme.accent }
                            }
                            Segmented {
                                width: parent.width
                                visible: SysState.profilesAvailable
                                model: SysState.profileList
                                labels: ({ "power-saver": "Power saver", "balanced": "Balanced", "performance": "Performance" })
                                current: SysState.profile
                                onPicked: v => SysState.setProfile(v)
                            }
                        }
                    }

                    Loader {   // only there while it is looked at: the track's place is polled
                        id: activity
                        width: parent.width
                        active: win.view === "activity" && win.visible
                        visible: active
                        sourceComponent: Column {
                            spacing: win.gap
                            PillFlyout { width: parent.width }
                            WeatherCard { width: parent.width; active: SysState.qsOpen }
                            Text {   // which Ultimit this is (was sideways on the rail)
                                text: "Ultimit " + (Config.versionShort !== "" ? Config.versionShort + " · " : "") + Theme.skinLabel
                                color: Theme.dim
                                font.family: Theme.ui; font.pixelSize: Theme.type.label
                            }
                        }
                    }

                    // ================= tray icons the bottom bar has no room for =================
                    Flow {
                        id: trayFlow
                        width: parent.width
                        visible: win.view === "tray"
                        property int at: 0   // the icon that has, or had, the focus
                        readonly property int cell: Math.floor(width / 2)
                        function icons() {
                            const a = [];
                            for (let i = 0; i < trayRep.count; i++) { const it = trayRep.itemAt(i); if (it && it.wanted) a.push(it); }
                            return a;
                        }
                        Keys.onPressed: event => {   // arrows walk the icons, Tab goes on to the rest of the panel
                            const d = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : event.key === Qt.Key_Up ? -2 : event.key === Qt.Key_Down ? 2 : 0;
                            if (d === 0 || event.modifiers & Qt.ControlModifier) return;
                            const a = icons(), to = a.findIndex(i => i.activeFocus) + d;
                            if (to >= 0 && to < a.length) a[to].forceActiveFocus(Qt.TabFocusReason);
                            event.accepted = true;
                        }
                        Repeater {
                            id: trayRep
                            model: SystemTray.items
                            delegate: TrayIcon {
                                id: trayIcon
                                required property var modelData
                                readonly property bool wanted: TrayUi.overflow.indexOf(modelData) >= 0
                                item: modelData
                                screenName: win.screenName
                                named: true
                                fromQs: true
                                visible: wanted
                                width: trayFlow.cell; height: Theme.space(10)
                                onActiveFocusChanged: if (activeFocus) trayFlow.at = Math.max(0, trayFlow.icons().indexOf(trayIcon))
                                onLeaving: SysState.closeQs()   // the panel holds the keyboard; the app or its menu needs it
                            }
                        }
                    }
                }
            }
            // there is more above / below: the edge fades, with a chevron to press; and where we are
            ScrollCue { id: lessCue; up: true; visible: flick.contentY > 1; anchors { left: flick.left; right: flick.right; top: flick.top } }
            ScrollCue { id: moreCue; visible: flick.contentY < flick.contentHeight - flick.height - 1; anchors { left: flick.left; right: flick.right; bottom: flick.bottom } }
            Rectangle {
                visible: flick.contentHeight > flick.height + 1
                x: flick.width + (win.pad - width) / 2
                y: flick.y + flick.height * flick.visibleArea.yPosition
                width: 3; height: flick.height * flick.visibleArea.heightRatio
                color: Theme.lineStrong
            }

            // ================= session =================
            Item {
                id: powerRow
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                function disarmAll() { outB.disarm(); rebB.disarm(); offB.disarm(); hibB.disarm(); }
                // Log out / Restart save the open windows to reopen (SysState.reopenCmd); Shut down never does.
                readonly property bool asking: outB.armed || rebB.armed
                height: Theme.space(10) + (asking ? reopenRow.height + Theme.space(2) : 0)
                Row {
                    id: pflow
                    width: parent.width
                    spacing: Theme.space(2)
                    readonly property int n: 5 + (SysState.canHibernate ? 1 : 0)
                    readonly property real bw: (width - spacing * (n - 1)) / n
                    IconBtn {
                        id: lockB; width: pflow.bw; glyph: "lock"; tip: "Lock"; enabled: SysState.lockAvailable
                        onActivated: { SysState.closeQs(); SysState.lock(); }
                    }
                    IconBtn {
                        id: outB; width: pflow.bw; glyph: "logout"; tip: "Log out"; confirm: true
                        onActivated: { SysState.closeQs(); SysState.logOut(); }
                        onArmedChanged: if (armed) { hibB.disarm(); rebB.disarm(); offB.disarm(); }
                    }
                    IconBtn {
                        id: susB; width: pflow.bw; glyph: "sleep"; tip: "Sleep"
                        onActivated: { SysState.closeQs(); SysState.suspend(); }
                    }
                    IconBtn {
                        id: hibB; width: pflow.bw; glyph: "hibernate"; tip: "Hibernate"; confirm: true
                        visible: SysState.canHibernate
                        onActivated: { SysState.closeQs(); SysState.hibernate(); }
                        onArmedChanged: if (armed) { outB.disarm(); rebB.disarm(); offB.disarm(); }
                    }
                    IconBtn {
                        id: rebB; width: pflow.bw; glyph: "restart"; tip: "Restart"; confirm: true
                        onActivated: { SysState.closeQs(); SysState.reboot(); }
                        onArmedChanged: if (armed) { outB.disarm(); hibB.disarm(); offB.disarm(); }
                    }
                    IconBtn {
                        id: offB; width: pflow.bw; glyph: "power"; tip: "Shut down"; confirm: true
                        onActivated: { SysState.closeQs(); SysState.powerOff(); }
                        onArmedChanged: if (armed) { outB.disarm(); hibB.disarm(); rebB.disarm(); }
                    }
                }
                // shown while Log out or Restart waits for its second click
                Act {
                    id: reopenRow
                    name: "Reopen windows"
                    onPressed: { Config.reopenWindows = !Config.reopenWindows; outB.keepArmed(); rebB.keepArmed(); }
                    visible: powerRow.asking
                    anchors { top: pflow.bottom; topMargin: Theme.space(2); left: parent.left; right: parent.right }
                    height: Theme.space(9)
                    Rectangle { anchors.fill: parent; color: rma.pressed ? Theme.press : (rma.containsMouse ? Theme.hover : Theme.field) }
                    Rectangle {
                        id: rbox
                        x: Theme.space(3); anchors.verticalCenter: parent.verticalCenter
                        width: Theme.space(4); height: width
                        color: Config.reopenWindows ? Theme.accent : "transparent"
                        border.width: 1; border.color: Config.reopenWindows ? Theme.accent : Theme.dim
                        Glyph { anchors.centerIn: parent; visible: Config.reopenWindows; path: "M5 12l5 5 9-10"; color: Theme.onAccent; size: Theme.space(4) }
                    }
                    Text {
                        anchors { left: rbox.right; leftMargin: Theme.space(3); right: parent.right; verticalCenter: parent.verticalCenter }
                        text: "Reopen windows" + (Config.reopenWindows ? " and browser tabs after " + (outB.armed ? "logging in" : "restarting") : "")
                        color: Theme.fg; elide: Text.ElideRight
                        font.family: Theme.ui; font.pixelSize: Theme.type.label
                    }
                    MouseArea {
                        id: rma
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: reopenRow.pressed()
                    }
                }
            }
        }

        // tooltip for the icon buttons
        Rectangle {
            id: tipBox
            z: 20
            visible: win.tipText !== ""
            width: tipLbl.implicitWidth + Theme.space(6); height: tipLbl.implicitHeight + Theme.space(3)
            x: Math.max(Theme.space(2), Math.min(win.tipCx - width / 2, panel.width - width - Theme.space(2)))
            y: win.tipTy - height - Theme.space(1)
            color: Qt.rgba(Theme.bg1.r, Theme.bg1.g, Theme.bg1.b, 0.96)
            Text {
                id: tipLbl
                anchors.centerIn: parent
                text: win.tipText; color: Theme.fg
                font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
        }
    }
}
