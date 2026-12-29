pragma Singleton

// TrayUi.qml - shared state between the rail tray (components/Tray.qml) and the tray menu
// overlay (components/TrayMenu.qml). y is a screen-global pixel position.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    property bool open: false
    property var item: null          // SystemTray item
    property var path: []            // submenu entries pushed on top of item.menu
    property real y: 0
    property string screen: ""
    property real x: -1              // >= 0: the menu opens above the bottom bar, centred on x (screen-global)

    property bool fromQs: false      // opened from quick settings' Tray view: Escape goes back there
    function openMenu(it, y, screen, x, fromQs) { this.fromQs = !!fromQs; item = it; path = []; this.y = y; this.x = x === undefined ? -1 : x; this.screen = screen; open = true; }
    function close() { open = false; item = null; path = []; }
    function push(entry) { path = path.concat([entry]); }
    function pop() { path = path.slice(0, -1); }

    // Icons the bottom bar has no room for (components/Tray.qml sets them, QuickSettings.qml shows them).
    property var overflow: []
    property var overflowBy: null    // the Tray that set them: only that one may clear them
    function setOverflow(by, items) {
        overflowBy = by;
        if (items.length !== overflow.length || items.some((it, i) => it !== overflow[i])) overflow = items;
    }
    function clearOverflow(by) { if (overflowBy === by) { overflowBy = null; overflow = []; } }

    // App-drawn menu (tray items without DBusMenu, e.g. Wine/Battle.net): bin/ultimit-tray-menu asks
    // the app for it, moves it under the icon and prints its window id and rect (global layout
    // pixels). While it runs, components/TrayAppCatcher.qml covers every screen except the menu, so
    // a click anywhere else closes it.
    property int appMenuId: -1
    property rect appMenuRect: Qt.rect(0, 0, 0, 0)
    function openAppMenu(id, x, y, left, right) {
        if (appProc.running) { closeAppMenu(); return; }
        appProc.command = [Quickshell.shellPath("bin/ultimit-tray-menu"), String(id),
            String(Math.round(x)), String(Math.round(y)), String(Math.round(left)), String(Math.round(right))];
        appProc.running = true;
    }
    function closeAppMenu() {
        if (appMenuId >= 0) Quickshell.execDetached(["ultimitctl", "close", String(appMenuId)]);
        appMenuId = -1;
    }
    Process {
        id: appProc
        stdout: SplitParser {
            onRead: line => {
                try {
                    const m = JSON.parse(line);
                    appMenuRect = Qt.rect(m.x, m.y, m.w, m.h);
                    appMenuId = m.id;
                } catch (e) {}
            }
        }
        onExited: appMenuId = -1
    }
}
