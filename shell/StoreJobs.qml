pragma Singleton

// StoreJobs.qml - what STORE is installing or removing right now, for the pill of the bottom bar
// (components/Pill.qml) and its panel. STORE is a process of its own (store-shell.qml): while it has
// a job it is connected to the socket below and writes one JSON line per change (Store.qml, `report`):
//   {"kind":"install"|"remove","name":"GIMP","pct":45,"msg":"Installing 2 of 3…","waiting":1}
// pct is what flatpak said, for the step in `msg`; -1 = it has not said. The connection is the job:
// it closes when the last one ends, and when STORE exits or crashes. So nothing polls and nothing is
// left behind. Only the desktop shell may use this singleton, it owns the socket.
//   qs ipc call storejobs status
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool busy: false
    property string kind: "install"
    property string name: ""
    property string msg: ""
    property int pct: -1
    property int waiting: 0
    readonly property string detail: msg + (waiting > 0 ? "  ·  " + waiting + " waiting" : "")

    property var peer: null        // the connection the job came in on

    function init() {}   // shell.qml: listen from the start
    function take(from, line) {
        let j;
        try { j = JSON.parse(line); } catch (e) { return; }
        if (!j || typeof j.name !== "string") return;
        const n = Number(j.pct);
        peer = from;
        kind = j.kind === "remove" ? "remove" : "install";
        name = j.name.replace(/\s+/g, " ").slice(0, 200);
        msg = String(j.msg || "").slice(0, 200);
        pct = j.pct !== null && n >= 0 && n <= 100 ? Math.round(n) : -1;
        waiting = Math.max(0, Math.round(Number(j.waiting)) || 0);
        busy = true;
    }
    function drop(from) {
        if (peer && peer !== from) return;   // a newer connection has the job
        peer = null; busy = false;
        name = ""; msg = ""; pct = -1; waiting = 0;
    }

    function openStore() { Quickshell.execDetached([Quickshell.shellPath("bin/ultimit-store")]); }

    SocketServer {
        active: true
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ultimit-store-" + (Quickshell.env("WAYLAND_DISPLAY") || "0").replace(/\//g, "_") + ".sock"   // same in Store.qml
        handler: Component {
            Socket {
                id: conn
                onConnectedChanged: if (!connected) root.drop(conn)
                Component.onDestruction: root.drop(conn)
                parser: SplitParser { onRead: line => root.take(conn, line) }
            }
        }
    }

    IpcHandler {
        target: "storejobs"
        function status(): string {
            return JSON.stringify({ busy: root.busy, kind: root.kind, name: root.name, msg: root.msg, pct: root.pct, waiting: root.waiting });
        }
    }
}
