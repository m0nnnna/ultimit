//@ pragma Env __NV_DISABLE_EXPLICIT_SYNC=1
// reel-shell.qml - the REEL picker as its own Quickshell process (qs -p <shell>/reel-shell.qml), started on
// demand by bin/ultimit-reel; exits shortly after its window closes. Playback itself is mpv.
import QtQuick
import Quickshell
import Quickshell.Io
import "apps/reel"

ShellRoot {
    settings.watchFiles: false

    // Follow the desktop skin and accent (read-only; the desktop shell's Persist owns shell.json).
    FileView {
        path: Quickshell.env("HOME") + "/.config/ultimit/shell.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try { Theme.load(JSON.parse(text())); } catch (e) {}
        }
    }
    ReelApp {}
}
