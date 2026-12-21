// ClaudeApp.qml - AI (once CLAUDE): Claude and Codex accounts working in one chat. Instantiated once by ai-shell.qml.
//   qs -p <shell>/ai-shell.qml ipc call ai open | project <id> | folder <path> | troubleshoot | state
//   | mini <screen> (toggle the corner panel) | miniShow <screen> | miniHide
// (shell/bin/ultimit-ai [--troubleshoot | FOLDER] wraps these; ultimit-claude still calls ultimit-ai.)
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    IpcHandler {
        target: "ai"
        function open(): void { Claude.open(); }
        function project(id: string): void { Claude.openProject(id); }
        function folder(path: string): void { Claude.openDir(path); }
        function troubleshoot(): void { Claude.openProject("system"); }
        function state(): string { return Claude.stateJson(); }
        function mini(screen: string): void { Claude.toggleMini(screen); }
        function miniShow(screen: string): void { Claude.showMini(screen); }
        function miniHide(): void { Claude.hideMini(); }
    }
    // the old name, for keybinds and scripts from before the rename (one release)
    IpcHandler {
        target: "claude"
        function open(): void { Claude.open(); }
        function project(id: string): void { Claude.openProject(id); }
        function folder(path: string): void { Claude.openDir(path); }
        function troubleshoot(): void { Claude.openProject("system"); }
        function state(): string { return Claude.stateJson(); }
        function mini(screen: string): void { Claude.toggleMini(screen); }
        function miniShow(screen: string): void { Claude.showMini(screen); }
        function miniHide(): void { Claude.hideMini(); }
    }
    Variants {
        model: Claude.ids
        ClaudeWindow { required property var modelData }
    }
    LazyLoader {
        active: Claude.miniMade
        MiniPanel {}
    }
}
