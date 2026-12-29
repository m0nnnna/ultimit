// Dock.qml - the one-bar layout (Config.dock): a floating bar along the bottom that does the work of
// the rail and the top bar. The islands:
//   [ app menu ] [ pill ]      [ launcher | pins | other open windows ]        [ status, tray, time ]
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

Scope {
    id: root
    property var screen: null
    readonly property string screenName: screen ? screen.name : ""
    readonly property bool shows: Config.showsBars(screenName)
    readonly property bool main: Config.isMainScreen(screenName)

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
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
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

        // Who yields when it gets tight: first tray icons move behind "+N" (Tray.qml), then the app slots
        // narrow, then the app's name is cut shorter, last the pill is squeezed (pillMin). The tray's room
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
        // what is left for the app menu and the tray: the pill, all gaps, the dock's fixed parts and the status items are off
        readonly property real spare: width - 5 * gap - pillGood - apps.fixed - statusW
        readonly property real menuMax: Math.max(110, Math.min(260, Math.max(160, Math.round(width * 0.16)), Math.floor(spare - apps.cells * slotMin - trayMoreW)))
        readonly property real trayRoom: Math.max(0, spare - 2 * gap - menuMax - apps.cells * slotGood)

        // ---- left: focused app's menu, then the pill ----
        Island {
            id: left
            visible: root.main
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
            readonly property int others: { RailWindows.tick; return RailWindows.unownedCount; }
            readonly property int cells: 1 + Pins.list.length + others
            readonly property int homeSep: 17   // the launcher stands apart from the pins
            readonly property int fixed: 2 * 6 + homeSep + (others > 0 ? 13 : 0)   // side padding, dividers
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
                    width: apps.slot; height: Config.dockHeight
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: "Launcher"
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
                    model: Pins.list
                    delegate: DockIcon {
                        id: pin
                        required property var modelData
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
                            const t = RailWindows.windowsFor(modelData.id).map(w => w.title || w.appId || "Untitled");
                            return t.length ? t.join("\n") : name;
                        }
                        onClicked: { if (!open) launchHop(); RailWindows.activate(modelData); }
                        onMiddleClicked: {
                            Config.closeLauncher();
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

                Repeater {
                    model: ToplevelManager.toplevels
                    delegate: DockIcon {
                        id: ent
                        required property var modelData
                        readonly property bool owned: { RailWindows.tick; return RailWindows.ownerOf(modelData) !== ""; }
                        readonly property var de: DesktopEntries.heuristicLookup(modelData.appId)
                        readonly property string ownIcon: Icons.windowIcon(modelData.appId, modelData.title)
                        visible: !owned
                        width: apps.slot
                        pointerX: row.px
                        screenName: root.screenName
                        name: AppSearch.windowTitle(modelData.title, modelData.appId) || modelData.appId || "Untitled"
                        tip: name
                        iconSrc: Icons.path(ownIcon || (de && de.icon ? de.icon : modelData.appId)) || ""
                        letter: name.charAt(0).toUpperCase()
                        open: true; count: 1
                        focused: modelData.activated && !modelData.minimized
                        minimized: modelData.minimized
                        onClicked: {
                            Config.closeLauncher();
                            if (modelData.activated && !modelData.minimized) modelData.minimized = true;
                            else RailWindows.focusWindow(modelData);
                        }
                        onMiddleClicked: modelData.close()
                        onRightClicked: { Config.closeLauncher(); WindowUi.openMenu(modelData, 0, root.screenName, centerX()); }
                        function pushRect() {
                            if (owned || !modelData) return;
                            const p = ent.mapToItem(null, 0, 0);
                            modelData.setRectangle(win, Qt.rect(Math.round(p.x), Math.round(p.y), ent.width, ent.height));
                        }
                        Timer { id: entRect; interval: 250; running: true; onTriggered: ent.pushRect() }
                        onXChanged: entRect.restart()
                        onOwnedChanged: entRect.restart()
                        Connections { target: apps; function onXChanged() { entRect.restart(); } }
                    }
                }
            }
        }

        // ---- right: status, tray, time ----
        Island {
            id: right
            visible: root.main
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
