pragma Singleton

// VaultFill.qml - Super+P: fill a login from the Bitwarden vault into the focused window (desktop apps, game
// launchers, anything with a password box). Remembers which window it was opened over, asks vaultd for the
// entries mapped to that app (and ones that look like it), and on a pick closes and lets vaultd type the
// username, Tab, password (wtype, secrets never pass through here). "Remember" maps the entry to the app so it
// is first next time; VAULT lists and removes mappings. Searching also finds Ente Auth codes (VAULT's CODES):
// Enter types the current code, Ctrl+C copies it.
// IPC: qs ipc call vaultfill toggle | open | close | dump
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../.."

Singleton {
    id: root

    readonly property string helper: Quickshell.shellPath("apps/vault/vault.py")
    property bool open: false
    property string app: ""                // window the popup was opened over
    property string title: ""
    property string state: ""              // "" (asking) | unauthenticated | locked | unlocked | error
    property string error: ""
    property bool busy: false
    property string query: ""
    property var mapped: []
    property var suggested: []
    property var results: []               // search results while query isn't empty
    property var codeResults: []           // Ente Auth codes matching the query (kind: "code")
    property bool remember: true
    readonly property var rows: query !== "" ? results.concat(codeResults)
        : mapped.map(i => Object.assign({ mapped: true }, i)).concat(suggested)

    function show() {
        const t = ToplevelManager.activeToplevel;
        app = t ? (t.appId || "") : "";
        title = t ? (t.title || "") : "";
        query = ""; error = ""; mapped = []; suggested = []; results = []; codeResults = []; remember = true;
        state = "";
        open = true;
        refresh();
    }
    function toggle() { if (open) open = false; else show(); }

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
                    try { o = JSON.parse(text); } catch (e) { o = { ok: false, error: "The vault service failed." }; }
                    if (p.cb) p.cb(o);
                }
            }
            onExited: Qt.callLater(() => p.destroy())
            Component.onCompleted: running = true
        }
    }

    function refresh() {
        run(["status"], "", o => {
            if (!open) return;
            if (o.ok === false) { state = "error"; error = o.installed === false
                ? "Bitwarden's tool isn't installed yet (run the Ultimit update)." : (o.error || "The vault service failed."); return; }
            state = o.state;
            if (state === "unlocked") match();
        });
    }
    function match() {
        run(["match", "-"], JSON.stringify({ app: app, title: title }), o => {
            if (!open) return;
            if (o.locked) { state = "locked"; return; }
            if (!o.ok) { state = "error"; error = o.error || ""; return; }
            mapped = o.mapped; suggested = o.suggested;
        });
    }
    onQueryChanged: if (open && state === "unlocked") searchDelay.restart()
    Timer {
        id: searchDelay; interval: 120
        onTriggered: {
            if (root.query === "") { root.results = []; root.codeResults = []; return; }
            const q = root.query;
            root.run(["list", "-"], JSON.stringify({ query: q }), o => {
                if (o.ok && root.query === q) root.results = o.items.filter(i => i.type === "login");
            });
            root.run(["codes", "-"], JSON.stringify({ query: q }), o => {
                if (o.ok && root.query === q)
                    root.codeResults = o.codes.filter(c => c.code !== "").map(c => ({ kind: "code", id: c.id,
                        name: c.issuer || c.name, username: c.account || (c.issuer ? c.name : ""), uris: [] }));
            });
        }
    }

    function unlock(password) {
        busy = true; error = "";
        run(["unlock", "-"], JSON.stringify({ password: password }), o => {
            busy = false;
            if (!o.ok) { error = o.error || "That did not work."; return; }
            state = "unlocked"; match();
        });
    }
    function openVault() { open = false; Quickshell.execDetached(["ultimit-vault"]); }

    // what: login | username | password | totp. Closes first so the window gets the keyboard back; vaultd
    // waits for that window to have focus again and refuses to type anywhere else.
    function fill(item, what, enter) {
        if (!item) return;
        if (item.kind === "code") {                // an Ente code: Enter / Ctrl+T type it
            if (what !== "login" && what !== "totp") return;
            open = false;
            run(["code-fill", "-"], JSON.stringify({ id: item.id, app: app, enter: !!enter }), o => {
                if (!o.ok) Toasts.show("Vault", o.error || "Couldn't type the code.");
            });
            return;
        }
        if (what === "totp" && !item.hasTotp) return;
        const req = { id: item.id, what: what, app: app, title: title, enter: !!enter,
                      remember: remember && app !== "" && !item.mapped };
        open = false;
        run(["fill", "-"], JSON.stringify(req), o => {
            if (!o.ok) Toasts.show("Vault", o.error || "Couldn't fill that in.");
        });
    }

    function copyCode(item) {
        if (!item || item.kind !== "code") return;
        open = false;
        run(["code-copy", "-"], JSON.stringify({ id: item.id }), o => {
            Toasts.show("Vault", o.ok ? item.name + " code copied." : (o.error || "Couldn't copy the code."));
        });
    }

    function dump() {
        return JSON.stringify({ open: open, app: app, state: state, error: error, query: query,
            mapped: mapped.map(i => i.name), suggested: suggested.map(i => i.name), rows: rows.length,
            codes: codeResults.map(c => c.name) });
    }

    IpcHandler {
        target: "vaultfill"
        function toggle(): void { root.toggle(); }
        function open(): void { root.show(); }
        function close(): void { root.open = false; }
        function dump(): string { return root.dump(); }
    }
}
