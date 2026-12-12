pragma Singleton

// VaultKey.qml - the "touch the key" step for VAULT passkeys. When a browser or program asks the virtual
// security key (passkey.py in vaultd) to make or use a passkey, vaultd calls `qs ipc call vaultkey ask`;
// this fetches the waiting question (site, account names; never a secret) and VaultKeyPanel shows it.
// Allow/Deny goes back with the question's id, so an answer can't land on a newer question.
// IPC: qs ipc call vaultkey ask | close | dump
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string helper: Quickshell.shellPath("apps/vault/vault.py")
    property bool open: false
    property var prompt: null              // {id, kind: create|get|select|exists|none, rpId, ...}
    property int choice: 0                 // account picked for "get"
    readonly property string kind: prompt ? prompt.kind : ""
    readonly property var accounts: prompt && prompt.accounts ? prompt.accounts : []

    function run(args, input, cb) {
        procC.createObject(root, { command: ["python3", "-I", root.helper].concat(args), input: input || "", cb: cb });
    }
    Component {
        id: procC
        Process {
            id: p
            property string input: ""
            property var cb
            stdinEnabled: true
            onStarted: { write(input + "\n"); input = ""; stdinEnabled = false; }
            stdout: StdioCollector {
                onStreamFinished: {
                    let o;
                    try { o = JSON.parse(text); } catch (e) { o = { ok: false }; }
                    if (p.cb) p.cb(o);
                }
            }
            onExited: Qt.callLater(() => p.destroy())
            Component.onCompleted: running = true
        }
    }

    function fetch() {
        run(["key-pending"], "", o => {
            const q = o.ok ? o.prompt : null;
            if (!q) { open = false; prompt = null; return; }
            if (!prompt || prompt.id !== q.id) { prompt = q; choice = 0; }
            open = true;
        });
    }
    // the program may give up (or another question replaces this one) while it is on screen
    Timer { interval: 1000; repeat: true; running: root.open; onTriggered: root.fetch() }

    function answer(allow) {
        if (!prompt) return;
        const req = { id: prompt.id, allow: !!allow, choice: choice };
        open = false; prompt = null;
        run(["key-answer", "-"], JSON.stringify(req), o => {});
    }

    function dump() {
        return JSON.stringify({ open: open, kind: kind, rpId: prompt ? prompt.rpId : "", accounts: accounts.length, choice: choice });
    }

    IpcHandler {
        target: "vaultkey"
        function ask(): void { root.fetch(); }
        function close(): void { root.answer(false); }
        function dump(): string { return root.dump(); }
    }
}
