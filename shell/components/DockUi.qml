pragma Singleton

// DockUi.qml - shared state of the bottom bar's window list (DockPeek.qml): the windows of one group,
// of one pin, or the ones behind the overflow button (Dock.qml opens it). One list at a time; the
// launcher, quick settings, flyouts and menus close it, and it closes them.
//   peekId     what it belongs to: "over", "app:<key>" or "pin:<id>"; the same button closes it again
//   peekWins   its toplevels, in the order they opened. A window that closes leaves the list, one that
//              opens meanwhile does not join it
//   cur        the highlighted one, the only one that gets a picture
//   byKey      opened from the keyboard: Escape gives the focus back to the bar, not to the window
// IPC: qs ipc call dock state | focus | close
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import ".."

Singleton {
    id: root
    property bool open: false
    property string peekId: ""
    property string title: ""
    property var peekWins: []
    property int cur: 0
    property real x: 0             // screen x of the button's centre
    property string screen: ""
    property bool byKey: false
    signal focusBar(string screen)  // the bar takes the keyboard

    property var docks: ({})       // screen name -> its Dock (they register themselves), for `state`

    function show(id, title, wins, x, screen, byKey) {
        if (wins.length === 0) return;
        WindowUi.hideTip(); WindowUi.closeMenu(); Pins.closeMenu(); FlyoutState.close(); SysState.closeQs(); TrayUi.close();
        BarUi.closeAppMenu(); Config.closeLauncher(); Config.closeMenu();
        peekId = id; root.title = title; peekWins = wins; root.x = x; root.screen = screen; root.byKey = byKey;
        cur = Math.max(0, wins.findIndex(w => w.activated && !w.minimized));
        open = true;
    }
    function isOpen(id, screen) { return open && peekId === id && root.screen === screen; }
    function toggle(id, title, wins, x, screen, byKey) {
        if (isOpen(id, screen)) close(); else show(id, title, wins, x, screen, byKey);
    }
    // The wheel over a button: the first notch opens its list, the next ones move the highlight.
    property real wheelSum: 0
    function wheel(delta, id, title, wins, x, screen) {
        if (!isOpen(id, screen)) { wheelSum = 0; show(id, title, wins, x, screen, false); return; }
        wheelMove(delta);
    }
    function wheelMove(delta) {
        wheelSum += delta;         // (touchpads send small steps)
        const n = Math.trunc(wheelSum / 120);
        if (n === 0) return;
        wheelSum -= n * 120;
        move(-n);
    }
    function move(d) { const n = peekWins.length; if (n > 0) cur = ((cur + d) % n + n) % n; }
    function close() { open = false; }
    function dismiss() {           // Escape
        const back = byKey && open;
        open = false;
        if (back) focusBar(screen);
    }
    function pick(tl) {
        close();
        if (tl) RailWindows.focusWindow(tl);
    }

    Connections {
        target: ToplevelManager.toplevels
        function onValuesChanged() {
            if (root.peekWins.length === 0) return;
            const all = ToplevelManager.toplevels.values;
            const left = root.peekWins.filter(w => all.indexOf(w) >= 0);
            if (left.length === root.peekWins.length) return;
            const was = root.peekWins[root.cur], at = left.indexOf(was);
            root.cur = at >= 0 ? at : Math.max(0, Math.min(root.cur, left.length - 1));
            root.peekWins = left;
            if (left.length === 0) root.close();
        }
    }
    Connections { target: SysState; function onQsOpenChanged() { if (SysState.qsOpen) root.close(); } }
    Connections { target: FlyoutState; function onOpenChanged() { if (FlyoutState.open) root.close(); } }
    Connections { target: TrayUi; function onOpenChanged() { if (TrayUi.open) root.close(); } }
    Connections { target: BarUi; function onAppMenuOpenChanged() { if (BarUi.appMenuOpen) root.close(); } }
    Connections { target: Pins; function onMenuOpenChanged() { if (Pins.menuOpen) root.close(); } }
    Connections { target: WindowUi; function onMenuOpenChanged() { if (WindowUi.menuOpen) root.close(); } }
    Connections { target: Config; function onLauncherOpenChanged() { if (Config.launcherOpen) root.close(); }
                                  function onMenuOpenChanged() { if (Config.menuOpen) root.close(); } }

    IpcHandler {
        target: "dock"
        function state(): string {   // where everything is, for the tests
            const out = { peek: root.open ? { id: root.peekId, screen: root.screen, cur: root.cur, wins: root.peekWins.map(w => w.title), picture: root.picture } : null, screens: {} };
            for (const s in root.docks) if (root.docks[s]) out.screens[s] = root.docks[s].describe();
            return JSON.stringify(out);
        }
        function focus(): string {   // the keyboard goes to the bar (Tab and the arrows move in it, Escape leaves)
            for (const s in root.docks) if (root.docks[s] && Config.isMainScreen(s)) { root.focusBar(s); return "ok"; }
            return "error: the bottom bar is off";
        }
        function close(): void { root.close(); }
    }
    property bool picture: false   // the highlighted window's picture has arrived (DockPeek.qml)
}
