pragma Singleton

// Vault.qml - state of VAULT, the Ultimit Bitwarden app. Everything goes through vault.py -> vaultd (which runs
// Bitwarden's official `bw` tool and keeps the unlocked vault in its own memory). Secrets travel to vault.py on
// stdin, never on a command line. The item being viewed (with its password) is dropped when the window closes
// or the vault locks.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string helper: Quickshell.shellPath("apps/vault/vault.py")

    // ---- window ----
    property bool open: false
    function show() { quitTimer.stop(); open = true; refresh(); }

    // ---- service state ----
    property bool loaded: false
    property var st: ({})                  // vaultd status
    property string busy: ""               // "" | login | code | unlock | lock | logout | server | sync
    property string note: ""
    property string noteKind: "info"       // info | error
    readonly property bool installed: st.installed !== false
    readonly property string state: st.state || ""          // unauthenticated | locked | unlocked
    readonly property bool unlocked: state === "unlocked"

    // login round trip: bw asked for a two-step / new-device code
    property string codeToken: ""
    property string codePrompt: ""

    // ---- items ----
    property string query: ""
    property var items: []
    property string selectedId: ""
    property var detail: null              // full item incl. secrets, only while shown
    property bool reveal: false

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
    function say(text, kind) { note = text; noteKind = kind || "info"; }
    function fail(o) { say(o.error || "That did not work.", "error"); }

    // ---- status ----
    function refresh() {
        run(["status"], "", o => {
            loaded = true;
            if (o.ok === false && o.installed !== false) { fail(o); return; }
            const was = st.state;
            st = o;
            if (o.state !== "unlocked") { forgetItems(); }
            else if (was !== "unlocked" || items.length === 0 || o.count !== countSeen) search();
        });
    }
    property int countSeen: -1
    Timer { interval: 4000; repeat: true; running: root.open && root.busy === ""; onTriggered: root.refresh() }

    // VAULT is its own process: exit shortly after the window closes. The vault itself stays unlocked in vaultd
    // (so Super+P keeps working) until it times out or the screen locks.
    Timer { id: quitTimer; interval: 800; onTriggered: if (!root.open) Qt.quit() }
    onOpenChanged: if (!open) { forgetDetail(); quitTimer.restart(); }

    function forgetDetail() { detail = null; reveal = false; }
    function forgetItems() { items = []; selectedId = ""; forgetDetail(); countSeen = -1; mappings = []; }

    // ---- sign in / unlock ----
    function setServer(url, cb) {
        busy = "server";
        run(["server", "-"], JSON.stringify({ url: url }), o => {
            busy = "";
            if (!o.ok) fail(o); else say("");
            refresh();
            if (cb) cb(o);
        });
    }
    function afterLogin(o) {
        busy = "";
        if (o.need === "code") {
            codeToken = o.token; codePrompt = o.prompt || "Enter the code Bitwarden sent you";
            say("");
            return;
        }
        codeToken = ""; codePrompt = "";
        if (!o.ok) { fail(o); refresh(); return; }
        say(o.state === "unlocked" ? "" : "Signed in. Unlock with your master password.");
        refresh();
    }
    function login(email, password, method) {
        busy = "login"; say("Signing in…");
        run(["login", "-"], JSON.stringify({ email: email, password: password, method: method }), afterLogin);
    }
    function sendCode(code) {
        busy = "code"; say("Checking the code…");
        run(["login-code", "-"], JSON.stringify({ token: codeToken, code: code }), afterLogin);
    }
    function cancelCode() { codeToken = ""; codePrompt = ""; say(""); }
    function loginApiKey(id, secret) {
        busy = "login"; say("Signing in…");
        run(["login-apikey", "-"], JSON.stringify({ clientId: id, clientSecret: secret }), afterLogin);
    }
    function unlock(password) {
        busy = "unlock"; say("Unlocking…");
        run(["unlock", "-"], JSON.stringify({ password: password }), o => {
            busy = "";
            if (!o.ok) fail(o); else say("");
            refresh();
        });
    }
    function lock() {
        forgetItems();
        busy = "lock";
        run(["lock"], "", o => { busy = ""; say("Locked."); refresh(); });
    }
    function logout() {
        forgetItems();
        busy = "logout";
        run(["logout"], "", o => { busy = ""; say("Signed out. The vault copy on this PC was removed from use."); refresh(); });
    }
    function sync() {
        run(["sync"], "", o => { if (!o.ok) fail(o); else say("Syncing with Bitwarden…"); });
    }

    // ---- items ----
    function search() {
        run(["list", "-"], JSON.stringify({ query: query }), o => {
            if (o.locked) { refresh(); return; }
            if (!o.ok) { fail(o); return; }
            items = o.items;
            countSeen = st.count !== undefined ? st.count : -1;
            if (selectedId !== "" && !items.some(i => i.id === selectedId)) { selectedId = ""; forgetDetail(); }
        });
    }
    onQueryChanged: if (unlocked) searchDelay.restart()
    Timer { id: searchDelay; interval: 150; onTriggered: root.search() }

    // ---- app mappings (Super+P remembers which login goes with which app) ----
    property var mappings: []
    function loadMappings() {
        run(["mappings"], "", o => { if (o.ok) mappings = o.mappings; });
    }
    function unmap(m) {
        run(["unmap", "-"], JSON.stringify({ app: m.app, title: m.title || "", id: m.id }), o => {
            if (!o.ok) fail(o); else say("VAULT won't offer it first in " + m.app + " any more.");
            loadMappings();
        });
    }

    function select(id) {
        selectedId = id; reveal = false;
        loadMappings();
        run(["get", "-"], JSON.stringify({ id: id }), o => {
            if (selectedId !== id) return;
            if (!o.ok) { fail(o); detail = null; return; }
            detail = o.item;
        });
    }
    function copy(field, label) {
        if (selectedId === "") return;
        run(["copy", "-"], JSON.stringify({ id: selectedId, field: field }), o => {
            if (!o.ok) fail(o);
            else say(label + " copied." + (o.clearIn > 0 ? " The clipboard clears in " + o.clearIn + " s." : ""));
        });
    }
    // TOTP: refresh the shown code every second while it is on screen
    Timer {
        interval: 1000; repeat: true
        running: root.open && root.detail !== null && root.detail.totp !== undefined
        onTriggered: {
            const t = root.detail.totp;
            if (t && t.left > 1) {     // count down locally; ask vaultd for the next code when it rolls over
                root.detail = Object.assign({}, root.detail, { totp: Object.assign({}, t, { left: t.left - 1 }) });
                return;
            }
            const id = root.selectedId;
            root.run(["totp", "-"], JSON.stringify({ id: id }), o => {
                if (o.ok && root.detail && root.selectedId === id)
                    root.detail = Object.assign({}, root.detail, { totp: { code: o.code, left: o.left, period: o.period } });
            });
        }
    }

    function dump() {
        return JSON.stringify({ loaded: loaded, open: open, state: state, server: st.server || "", email: st.email || "",
            busy: busy, note: note, items: items.length, selected: selectedId, code: codeToken !== "" });
    }
}
