pragma Singleton

// Reel.qml - state of the REEL picker (local videos and Jellyfin) and its helper, reel.py. The player
// itself is mpv (pinned by the compositor, app_id ultimit-reel); this process only picks what to play.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string helper: Quickshell.shellPath("apps/reel/reel.py")
    property bool open: true
    property int raise: 0               // bumped to ask the window to come forward

    function show() { quitTimer.stop(); if (open) raise++; else open = true; }
    function close() { open = false; quitTimer.restart(); }

    // The picker exits shortly after its window closes (a new `show` cancels that).
    Timer { id: quitTimer; interval: 800; onTriggered: if (!root.open) Qt.quit() }

    // ---- helper process: run(args, callback(parsedJson), env) ----
    function run(args, cb, env) {
        procC.createObject(root, { command: ["python3", root.helper].concat(args), cb: cb, environment: env || ({}) });
    }
    Component {
        id: procC
        Process {
            id: p
            property var cb
            stdout: StdioCollector {
                onStreamFinished: {
                    let o;
                    try { o = JSON.parse(text); } catch (e) { o = { ok: false, err: "helper failed" }; }
                    if (p.cb) p.cb(o);
                }
            }
            onExited: Qt.callLater(() => p.destroy())
            Component.onCompleted: running = true
        }
    }
}
