// ReelApp.qml - REEL, the Ultimit media player window: the picker. Instantiated once by reel-shell.qml.
//   qs -p <shell>/reel-shell.qml ipc call reel show
// (shell/bin/ultimit-reel wraps it; with a file it plays straight away without the picker.)
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    IpcHandler {
        target: "reel"
        function show(): void { Reel.show(); }
    }
    LazyLoader {
        active: Reel.open
        ReelWindow {}
    }
}
