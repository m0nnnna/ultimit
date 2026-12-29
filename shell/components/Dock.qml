// Dock.qml - the one-bar layout (Config.dock): a floating bar along the bottom that does the work of
// the rail and the top bar. The islands:
//   [ app menu ] [ pill ]      [ launcher | pins | other open windows ]        [ status, tray, time ]
// Other windows get an icon each while there is room, then one per application, and what still does not
// fit goes behind a button (docklayout.js decides). Both open the windows as a list (DockPeek.qml).
// Pins can be dragged into another order.
// The side ones are on the main display only; the middle one is on every display that has bars.
// The window is as wide as the screen (so BarButton.centerX() is a screen x) and taller than the
// islands, which gives grown icons room; its input region is only the islands. The space windows
// keep clear comes from a second, empty surface: the compositor would draw a box shadow round a
// full-width ultimit-* surface that reserves an edge.
// A fullscreen window covers it, except with the launcher open.
import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import ".."
import "bar"
import "docklayout.js" as DL

Scope {
    id: root
    property var screen: null
    readonly property string screenName: screen ? screen.name : ""
    readonly property bool shows: Config.showsBars(screenName)
    readonly property bool main: Config.isMainScreen(screenName)

    // for `qs ipc call dock state`
    property string registered: ""
    Component.onCompleted: { registered = screenName; DockUi.docks[registered] = root; }
    Component.onDestruction: if (DockUi.docks[registered] === root) delete DockUi.docks[registered]
    function describe() {
        const box = it => ({ x: Math.round(it.mapToItem(null, 0, 0).x), w: Math.round(it.width) });
        const list = ToplevelManager.toplevels.values;
        const find = it => it.objectName === "tray-more" && it.visible ? it : it.children.reduce((r, c) => r || find(c), null);
        const plus = root.main ? find(right) : null;
        return {
            width: win.width, slot: apps.slot, grouped: apps.plan.grouped, good: win.goodCells, most: win.mostCells,
            cells: apps.plan.cells.map((c, i) => { const it = apps.leadItem(i); return Object.assign({ n: c.wins.length, focused: !!it && it.focused, titles: c.wins.map(w => apps.free[w].title) }, it ? box(it) : {}); }),
            over: apps.plan.over.map(w => apps.free[w].title), more: more.visible ? box(more) : null,
            pins: Pins.list.map((p, i) => Object.assign({ id: p.id }, box(pinRep.itemAt(i)))),
            islands: (root.main ? [box(left), box(pill)] : []).concat([box(apps)], root.main ? [box(right)] : []),
            trayMore: plus ? box(plus) : null,
            keyboard: win.activeFocusItem && win.activeFocusItem.name || "", windows: list.length
        };
    }

    PanelWindow {   // keeps the bottom edge clear
        screen: root.screen
        visible: root.shows
        anchors { left: true; right: true; bottom: true }
        implicitHeight: 1
        exclusiveZone: Config.insetBottom + Config.dockGap   // (the same gap above the islands, or a maximized window's frame touches them)
        color: "transparent"
        mask: Region {}
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "ultidock-space"
    }

    PanelWindow {
        id: win
        screen: root.screen
        readonly property bool withLauncher: Config.launcherOpen && Config.isUiScreen(root.screenName)
        // Under a fullscreen window it stays mapped, like the rail: the window covers this layer. Never
        // tie `visible` to that: when a fullscreen window closes, Quickshell would send its icon
        // position (setRectangle below) again as the bar maps, to a window that is gone, and crash.
        visible: root.shows
        readonly property bool inSight: visible && (!Config.isRaisedOver(root.screenName) || withLauncher)
        anchors { left: true; right: true; bottom: true }
        implicitHeight: Config.insetBottom + 24
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: withLauncher ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.namespace: "ultimit-dock"
        // On demand, and for a moment by itself when it is given the keyboard (DockUi.focusBar): the
        // compositor leaves it there afterwards.
        property bool grab: false
        WlrLayershell.keyboardFocus: grab ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
        readonly property Item activeFocusItem: apps.Window.activeFocusItem
        Timer { id: grabEnd; interval: 200; onTriggered: win.grab = false }
        Connections {
            target: DockUi
            function onFocusBar(screen) {
                if (screen !== root.screenName || !win.inSight) return;
                win.grab = true; grabEnd.restart();
                if (!apps.lastFocus || !apps.lastFocus.visible) home.forceActiveFocus(Qt.TabFocusReason);
                else apps.lastFocus.forceActiveFocus(Qt.TabFocusReason);
            }
        }
        onActiveFocusItemChanged: if (activeFocusItem && activeFocusItem.visible) apps.lastFocus = activeFocusItem
        mask: Region {
            Region { item: apps }
            Region { item: root.main ? left : null }
            Region { item: root.main ? pill : null }
            Region { item: root.main ? right : null }
        }

        readonly property int gap: Config.dockGap
        readonly property int pillGood: 200     // kept for the pill, unless the narrowest slots need some of it
        readonly property real pillMin: {
            const over = menuBtn.width + pillGood + right.width + 5 * gap + apps.fixed + apps.cells * slotMin - width;
            return Math.max(pill.least, pillGood - Math.max(0, Math.ceil(over)));
        }
        readonly property real leftMin: root.main ? menuBtn.width + pillMin + 2 * gap : 0
        readonly property real rightW: root.main ? right.width + gap : 0

        // Who yields when it gets tight: first tray icons move behind "+N" (Tray.qml), then windows are
        // grouped by application, then the app slots narrow, then the app's name is cut shorter, then the
        // pill is squeezed (pillMin), last windows go behind the overflow button. The tray's room
        // must not depend on its own width or on the slots, or they would chase each other; nor on the
        // focused app's name, or icons would come and go with every focus change. So `spare` counts the
        // pill at its full pillGood, squeezed or not.
        readonly property int slotMin: 30
        readonly property int slotGood: 40      // the tray gives way to keep app slots this wide
        readonly property int trayMoreW: 36     // Tray.moreW
        readonly property real statusW: {       // the right island without the tray
            statusItems.tick;
            let w = 12;
            for (let i = 0; i < statusItems.count; i++) { const l = statusItems.itemAt(i); if (l && l.modelData !== "Tray") w += l.width; }
            return w;
        }
        // How many window icons there is room for, at a comfortable width and at the narrowest one with
        // everything else squeezed. Neither knows about the windows or the focused app's name, so nothing
        // chases its own tail and a focus change moves no icon.
        readonly property int menuLeast: 110
        readonly property real appsRoom: width - (root.main ? 5 * gap + statusW + (trayUp ? trayMoreW : 0) : 4 * gap) - apps.fixedMost
        readonly property bool trayUp: { statusItems.tick; for (let i = 0; i < statusItems.count; i++) { const l = statusItems.itemAt(i); if (l && l.modelData === "Tray") return l.width > 0; } return false; }
        readonly property int goodCells: Math.floor((appsRoom - (root.main ? menuLeast + pillGood : 0)) / slotGood) - apps.ownCells
        readonly property int mostCells: Math.floor((appsRoom - (root.main ? menuLeast + pill.least : 0)) / slotMin) - apps.ownCells
        // what is left for the app menu and the tray: the pill, all gaps, the dock's fixed parts and the status items are off
        readonly property real spare: width - 5 * gap - pillGood - apps.fixed - statusW
        readonly property real menuMax: Math.max(menuLeast, Math.min(260, Math.max(160, Math.round(width * 0.16)), Math.floor(spare - apps.cells * slotMin - trayMoreW)))
        readonly property real trayRoom: Math.max(0, spare - 2 * gap - menuMax - apps.cells * slotGood)

        // Keys no button took: the arrows go along the bar like Tab, Escape goes back to the window.
        function barKey(event) {
            const side = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0;
            if (side !== 0 && event.modifiers === Qt.NoModifier && activeFocusItem) {
                const it = activeFocusItem.nextItemInFocusChain(side > 0);
                if (it) it.forceActiveFocus(Qt.TabFocusReason);
            } else if (event.key === Qt.Key_Escape) {
                const t = ToplevelManager.activeToplevel;
                if (t && !t.minimized) t.activate();
            } else return;
            event.accepted = true;
        }

        // ---- left: focused app's menu, then the pill ----
        Island {
            id: left
            visible: root.main
            Keys.onPressed: event => win.barKey(event)
            x: win.gap
            y: win.height - height - win.gap
            width: menuBtn.width
            AppMenuButton {
                id: menuBtn
                anchors.verticalCenter: parent.verticalCenter
                maxWidth: win.menuMax   // long names leave the dock its room
                screenName: root.screenName
            }
        }
        Pill {
            id: pill
            visible: root.main
            Keys.onPressed: event => win.barKey(event)
            x: left.x + left.width + win.gap
            y: win.height - height - win.gap
            room: Math.min(520, apps.x - win.gap - x)
            live: win.inSight
            screenName: root.screenName
        }
        Binding {   // volume and brightness show in the pill, not in a window of their own
            when: root.main
            target: Osd; property: "pillScreen"
            value: win.inSight ? root.screenName : ""
        }

        // ---- middle: launcher, pins, other windows ----
        Island {
            id: apps
            strong: true
            Keys.onPressed: event => win.barKey(event)
            // The windows no pin owns, and how they are shown.
            readonly property var free: { RailWindows.tick; return ToplevelManager.toplevels.values.filter((t, i) => RailWindows.owners[i] === ""); }
            readonly property var freeKeys: {
                RailWindows.tick;
                return free.map(t => {
                    const e = t.appId && t.appId !== "org.quickshell" ? DesktopEntries.heuristicLookup(t.appId) : null;
                    return { key: DL.appKey(t.appId, t.title, Icons.windowIcon(t.appId || "", t.title || ""), e ? e.id : ""), focused: t.activated && !t.minimized };
                });
            }
            property var keepWin: null          // last window brought out of the overflow (docklayout.js, keep)
            readonly property var plan: DL.plan(freeKeys, win.goodCells, win.mostCells, free.indexOf(keepWin))
            readonly property int focusedFree: freeKeys.findIndex(k => k.focused)
            onFocusedFreeChanged: {
                if (focusedFree < 0) return;
                const still = DL.plan(freeKeys.map(k => ({ key: k.key, focused: false })), win.goodCells, win.mostCells, free.indexOf(keepWin));
                if (still.over.indexOf(focusedFree) >= 0) keepWin = free[focusedFree];
            }
            readonly property bool overflows: plan.over.length > 0
            readonly property int others: plan.cells.length + (overflows ? 1 : 0)
            readonly property int ownCells: 1 + Pins.list.length      // launcher, pins
            readonly property int cells: ownCells + others
            readonly property int homeSep: 17   // the launcher stands apart from the pins
            readonly property int fixed: 2 * 6 + homeSep + (others > 0 ? 13 : 0)   // side padding, dividers
            readonly property int fixedMost: 2 * 6 + homeSep + 13
            property Item lastFocus: null       // where the keyboard was in the bar

            function leadItem(cell) {           // the icon that stands for a cell
                const c = plan.cells[cell];
                return c ? winRep.itemAt(ToplevelManager.toplevels.values.indexOf(free[c.wins[0]])) : null;
            }
            // Minimizing flies into the icon a window is behind: tell the compositor, once things settle.
            readonly property string places: plan.cells.map(c => c.wins.join(",")).join("|") + "/" + plan.over.join(",")
            onPlacesChanged: placeTimer.restart()
            onXChanged: placeTimer.restart()
            onSlotChanged: placeTimer.restart()
            Connections { target: RailWindows; function onMapTickChanged() { placeTimer.restart(); } }
            Timer {
                id: placeTimer
                interval: 250; running: true
                onTriggered: {
                    const put = (it, wins) => {
                        if (!it || !win.visible) return;
                        const p = it.mapToItem(null, 0, 0);
                        for (const w of wins) if (apps.free[w]) apps.free[w].setRectangle(win, Qt.rect(Math.round(p.x), Math.round(p.y), it.width, it.height));
                    };
                    for (let i = 0; i < apps.plan.cells.length; i++) put(apps.leadItem(i), apps.plan.cells[i].wins);
                    put(more, apps.plan.over);
                }
            }

            // ---- pins being dragged ----
            property string dragId: ""
            property real dragDx: 0
            readonly property int dragFrom: dragId === "" ? -1 : Pins.indexOf(dragId)
            readonly property int dragTo: dragFrom < 0 ? -1 : DL.dropIndex(dragFrom, dragDx, slot, Pins.list.length)
            function drop() {
                const id = dragId, to = dragTo;
                dragId = ""; dragDx = 0;
                if (id !== "") Pins.moveTo(id, to);
            }
            property string refocus: ""         // the icons are made anew after a move: this pin had the keyboard
            function nudge(id, by) {
                const to = Pins.indexOf(id) + by;
                if (to < 0 || to >= Pins.list.length) return;
                refocus = id;
                Pins.moveTo(id, to);
                refocus = "";
            }
            // Slots narrow when many apps would run into the side islands.
            readonly property int slot: Math.max(win.slotMin, Math.min(52, Math.floor((win.width - 2 * win.gap - win.leftMin - win.rightW - 2 * win.gap - fixed) / cells)))
            width: row.width + 12
            x: Math.round(Math.max(win.gap + win.leftMin, Math.min((win.width - width) / 2, win.width - win.gap - win.rightW - width)))
            y: win.height - height - win.gap
            Behavior on width { NumberAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }

            HoverHandler { id: hov }

            Row {
                id: row
                x: 6
                readonly property real px: hov.hovered ? hov.point.position.x - x : -1

                Item {   // launcher
                    id: home
                    readonly property string name: "Launcher"
                    width: apps.slot; height: Config.dockHeight
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: name
                    Accessible.onPressAction: Config.toggleLauncher(root.screenName)
                    Keys.onReturnPressed: Config.toggleLauncher(root.screenName)
                    Keys.onSpacePressed: Config.toggleLauncher(root.screenName)
                    readonly property real artSize: Math.min(Theme.vista ? 46 : 42, width - 4)
                    readonly property bool lit: win.withLauncher
                    Item {
                        id: homeArt
                        anchors.centerIn: parent
                        width: home.artSize; height: width
                        scale: hm.pressed ? Theme.pressScale : 1
                        Behavior on scale { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                        transform: Translate {
                            y: hm.containsMouse && Config.motion ? -3 : 0
                            Behavior on y { NumberAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
                        }
                        VistaOrb { visible: Theme.vista; size: home.artSize; hovered: hm.containsMouse; pressed: hm.pressed || Config.launcherOpen }
                        Shape {   // the emblem's frame, cut like the islands
                            id: frame
                            visible: !Theme.vista
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer
                            readonly property real e: homeArt.width - 0.5
                            readonly property real cut: Math.round(homeArt.width * 0.18)
                            ShapePath {
                                strokeWidth: 1
                                strokeColor: home.lit ? Theme.accent : hm.containsMouse ? Theme.lineStrong : Theme.lineMid
                                fillColor: home.lit ? Theme.selection : hm.containsMouse ? Theme.press : Theme.hover
                                Behavior on strokeColor { ColorAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
                                Behavior on fillColor { ColorAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
                                joinStyle: ShapePath.MiterJoin
                                startX: 0.5; startY: 0.5
                                PathLine { x: frame.e - frame.cut; y: 0.5 }
                                PathLine { x: frame.e; y: 0.5 + frame.cut }
                                PathLine { x: frame.e; y: frame.e }
                                PathLine { x: 0.5 + frame.cut; y: frame.e }
                                PathLine { x: 0.5; y: frame.e - frame.cut }
                                PathLine { x: 0.5; y: 0.5 }
                            }
                        }
                        Emblem { visible: !Theme.vista; anchors.centerIn: parent; size: Math.round(home.artSize * 0.76); color: home.lit ? Theme.accent : Theme.fg }
                    }
                    Rectangle { anchors.fill: parent; anchors.margins: 3; color: "transparent"; border.width: 1; border.color: Theme.accent; visible: home.activeFocus }
                    MouseArea {
                        id: hm
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: homeTip.restart()
                        onExited: { homeTip.stop(); WindowUi.hideTip(); }
                        onClicked: { homeTip.stop(); WindowUi.hideTip(); Config.toggleLauncher(root.screenName); }
                    }
                    Timer { id: homeTip; interval: 350; onTriggered: if (!Config.launcherOpen) WindowUi.showBarTip("Launcher", home.mapToItem(null, home.width / 2, 0).x, root.screenName) }
                }

                Item { width: apps.homeSep; height: Config.dockHeight; Rectangle { anchors.centerIn: parent; width: 1; height: 28; color: Theme.line } }

                Repeater {
                    id: pinRep
                    model: Pins.list
                    delegate: DockIcon {
                        id: pin
                        required property var modelData
                        required property int index
                        readonly property var st: { RailWindows.tick; return RailWindows.stateFor(modelData.id); }
                        width: apps.slot
                        pointerX: row.px
                        screenName: root.screenName
                        name: modelData.name || modelData.label || ""
                        glyph: modelData.builtin ? modelData.id : ""
                        iconSrc: modelData.builtin || !modelData.icon ? "" : Icons.app(modelData.icon)
                        letter: (name || "?").charAt(0).toUpperCase()
                        missing: modelData.builtin ? !Config.available(modelData.app) : !modelData.found
                        badge: modelData.builtin && modelData.id === "mailer" ? Config.mailUnread : 0
                        open: st.open; focused: st.focused; minimized: st.minimized; count: st.count
                        tip: {   // its windows, or its name
                            RailWindows.tick;
                            const t = apps.titles(RailWindows.windowsFor(modelData.id));
                            return t !== "" ? t : name;
                        }
                        lit: DockUi.isOpen("pin:" + modelData.id, root.screenName)
                        function list(how, delta) {
                            const w = RailWindows.windowsFor(modelData.id);
                            if (how === "wheel") { if (w.length > 1) DockUi.wheel(delta, "pin:" + modelData.id, name, w, centerX(), root.screenName); }
                            else DockUi.toggle("pin:" + modelData.id, name, w, centerX(), root.screenName, byKey);
                        }
                        onListAsked: list("key", 0)
                        onWheeled: delta => list("wheel", delta)
                        movable: Pins.list.length > 1
                        shift: apps.dragId === modelData.id ? Math.max(-index * width, Math.min((Pins.list.length - 1 - index) * width, apps.dragDx))
                            : DL.aside(index, apps.dragFrom, apps.dragTo) * width
                        Behavior on shift { enabled: Config.motion && !pin.dragging && apps.dragId !== ""; NumberAnimation { duration: Config.dur(Theme.motion.dock); easing.type: Theme.easeBase } }
                        onDragMoved: dx => { DockUi.close(); apps.dragDx = dx; apps.dragId = modelData.id; }
                        onDropped: apps.drop()
                        onNudged: by => { const id = modelData.id; Qt.callLater(() => apps.nudge(id, by)); }
                        Component.onCompleted: if (apps.refocus === modelData.id) forceActiveFocus(Qt.TabFocusReason)
                        Component.onDestruction: if (pin.dragging) { apps.dragId = ""; apps.dragDx = 0; }   // the pins changed under the drag
                        onClicked: { DockUi.close(); if (!open) launchHop(); RailWindows.activate(modelData); }
                        onMiddleClicked: {
                            DockUi.close(); Config.closeLauncher();
                            if (RailWindows.canOpenNew(modelData) || !RailWindows.click(modelData.id)) { if (!open) launchHop(); RailWindows.launch(modelData); }
                        }
                        onRightClicked: { Config.closeLauncher(); Pins.openMenu(modelData.id, 0, root.screenName, centerX()); }
                        // Minimizing flies into this icon: report where it is once it settles.
                        Timer { id: rectTimer; interval: 250; running: true; onTriggered: RailWindows.pushRects(pin.modelData.id, pin, win) }
                        onXChanged: rectTimer.restart()
                        onCountChanged: rectTimer.restart()
                        Connections { target: RailWindows; function onMapTickChanged() { rectTimer.restart(); } }
                        Connections { target: apps; function onXChanged() { rectTimer.restart(); } }
                    }
                }

                Item { visible: apps.others > 0; width: 13; height: Config.dockHeight; Rectangle { anchors.centerIn: parent; width: 1; height: 28; color: Theme.divider } }

                Repeater {   // one per window; only the first of each cell shows
                    id: winRep
                    model: ToplevelManager.toplevels
                    delegate: DockIcon {
                        id: ent
                        required property var modelData
                        readonly property int at: apps.free.indexOf(modelData)
                        readonly property int cell: at >= 0 && at < apps.plan.lead.length ? apps.plan.lead[at] : -1
                        readonly property var wins: cell >= 0 && cell < apps.plan.cells.length ? apps.plan.cells[cell].wins.map(i => apps.free[i]).filter(w => w) : []
                        readonly property bool group: wins.length > 1
                        readonly property string listId: group ? apps.freeKeys[at].key : ""
                        readonly property var de: DesktopEntries.heuristicLookup(modelData.appId)
                        readonly property string ownIcon: Icons.windowIcon(modelData.appId, modelData.title)
                        readonly property string title: AppSearch.windowTitle(modelData.title, modelData.appId) || modelData.appId || "Untitled"
                        readonly property string appName: de && de.name ? de.name : (modelData.appId === "org.quickshell" ? String(modelData.title).split("\u2014").pop().trim() : modelData.appId) || title
                        visible: cell >= 0
                        width: apps.slot
                        pointerX: row.px
                        screenName: root.screenName
                        name: group ? appName + ", " + wins.length + " windows" : title
                        tip: group ? apps.titles(wins) : title
                        iconSrc: Icons.path(ownIcon || (de && de.icon ? de.icon : modelData.appId)) || ""
                        letter: (group ? appName : title).charAt(0).toUpperCase()
                        open: true; count: wins.length; stack: wins.length
                        focused: { RailWindows.tick; return wins.some(w => w.activated && !w.minimized); }
                        minimized: { RailWindows.tick; return wins.length > 0 && wins.every(w => w.minimized); }
                        lit: group && DockUi.isOpen(listId, root.screenName)
                        onClicked: {
                            if (group) { DockUi.toggle(listId, appName, wins, centerX(), root.screenName, byKey); return; }
                            DockUi.close(); Config.closeLauncher();
                            if (modelData.activated && !modelData.minimized) modelData.minimized = true;
                            else RailWindows.focusWindow(modelData);
                        }
                        onListAsked: DockUi.toggle(group ? listId : "win", appName, wins, centerX(), root.screenName, byKey)
                        onWheeled: delta => { if (group) DockUi.wheel(delta, listId, appName, wins, centerX(), root.screenName); }
                        onMiddleClicked: if (!group) modelData.close()      // a group is closed window by window, in its list
                        onRightClicked: {
                            if (group) { DockUi.toggle(listId, appName, wins, centerX(), root.screenName, byKey); return; }
                            Config.closeLauncher(); WindowUi.openMenu(modelData, 0, root.screenName, centerX());
                        }
                    }
                }

                DockIcon {   // the windows there is no room for: a stack of windows, unlike the tray's "+N"
                    id: more
                    readonly property var wins: apps.plan.over.map(i => apps.free[i]).filter(w => w)
                    function list() { DockUi.toggle("over", "More windows", wins, centerX(), root.screenName, byKey); }
                    visible: apps.overflows
                    width: apps.slot
                    pointerX: row.px
                    screenName: root.screenName
                    glyph: "windows"
                    name: wins.length + (wins.length === 1 ? " more window" : " more windows")
                    tip: name
                    stack: Math.max(2, wins.length)
                    stackText: String(wins.length)
                    lit: DockUi.isOpen("over", root.screenName)
                    onClicked: list()
                    onRightClicked: list()
                    onListAsked: list()
                    onWheeled: delta => DockUi.wheel(delta, "over", "More windows", wins, centerX(), root.screenName)
                }
            }
            function titles(wins) {   // for a tooltip: a long one says how many it leaves out
                const t = wins.map(w => w.title || w.appId || "Untitled");
                return (t.length > 8 ? t.slice(0, 7).concat(["and " + (t.length - 7) + " more"]) : t).join("\n");
            }
        }

        // ---- right: status, tray, time ----
        Island {
            id: right
            visible: root.main
            Keys.onPressed: event => win.barKey(event)
            x: win.width - width - win.gap
            y: win.height - height - win.gap
            width: status.width + 12
            Row {
                id: status
                x: 6
                anchors.verticalCenter: parent.verticalCenter
                height: Config.barHeight
                Repeater {
                    id: statusItems
                    property int tick: 0      // itemAt() tells nobody when an item arrives
                    onItemAdded: tick++
                    onItemRemoved: tick++
                    model: root.main ? Config.barItems : []
                    delegate: Loader {
                        required property string modelData
                        height: Config.barHeight
                        source: Qt.resolvedUrl("bar/" + modelData + "Item.qml")
                        onLoaded: {
                            if (item && "screenName" in item) item.screenName = root.screenName;
                            if (item && modelData === "Tray") item.room = Qt.binding(() => win.trayRoom);
                        }
                    }
                }
            }
        }
    }
}
