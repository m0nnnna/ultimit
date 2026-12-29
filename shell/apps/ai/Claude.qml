pragma Singleton

// Claude.qml - state of CLAUDE, the Ultimit Claude app: Claude Code (the CLI it runs on), the accounts,
// the projects, which window is open, and the helper (ai.py). One ClaudeWindow, see ClaudeApp.qml.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string helper: Quickshell.shellPath("apps/ai/ai.py")

    // ---- Claude Code ----
    property string cliPath: ""
    property string cliVersion: ""
    property bool cliChecked: false
    property string codexPath: ""       // the Codex CLI, for Codex accounts
    property string codexVersion: ""
    property string agyPath: ""         // Antigravity's CLI (agy), for the art helper
    property string agyVersion: ""
    function checkCli() {
        run(["cli"], o => {
            root.cliPath = o.path || ""; root.cliVersion = o.version || ""; root.cliChecked = true;
            root.codexPath = (o.codex || {}).path || ""; root.codexVersion = (o.codex || {}).version || "";
            root.agyPath = (o.agy || {}).path || ""; root.agyVersion = (o.agy || {}).version || "";
        });
    }

    // ---- accounts and projects (ai.py state) ----
    property var accounts: []           // [{ id, name, dir, provider: claude|codex, goodAt }]  dir "" = ~/.claude or ~/.codex
    property var projects: []           // [{ id, name, dir, account, model, perm, notes, builtin? }]
    property bool defaultUsed: false    // an account already uses ~/.claude
    property bool defaultCodexUsed: false   // an account already uses ~/.codex
    property var status: ({})           // account id -> { loggedIn, method, email, org } (or { checking: true })
    property bool loaded: false
    function reload(cb) {
        run(["state"], o => {
            if (!o.ok) return;
            root.accounts = o.accounts; root.projects = o.projects; root.defaultUsed = o.defaultUsed; root.defaultCodexUsed = !!o.defaultCodexUsed;
            root.loaded = true;
            for (const a of o.accounts) if (!(a.id in root.status)) root.checkAccount(a.id);
            if (cb) cb();
        });
    }
    function setStatus(id, s) { const all = Object.assign({}, status); all[id] = s; status = all; }
    function checkAccount(id) {
        setStatus(id, Object.assign({}, status[id] || {}, { checking: true }));
        run(["auth-status", id], o => root.setStatus(id, o.ok ? o : { loggedIn: false, err: o.err }));
    }
    function account(id) { return accounts.find(a => a.id === id) || null; }
    function accountName(id) { const a = account(id); return a ? a.name : ""; }
    // Antigravity only ever helps; every other account can lead a chat
    function canLead(a) { return !!a; }
    readonly property var leads: accounts.filter(a => canLead(a))
    function project(id) { return projects.find(p => p.id === id) || null; }
    // The account a project's new chats use: its own, else the first one signed in, else the first one.
    function accountFor(p) {
        if (p && canLead(account(p.account))) return p.account;
        const inn = leads.find(a => (status[a.id] || {}).loggedIn);
        return inn ? inn.id : (leads.length ? leads[0].id : "");
    }
    function saveProject(p, cb) {
        run(["project-save"], o => { if (o.ok) reload(() => cb && cb(o)); else if (cb) cb(o); }, JSON.stringify(p));
    }

    // ---- plan usage: each account's limits as Claude Code last reported them (with every turn) ----
    property var usage: ({})            // account id -> { windows: { five_hour: { used 0-1, resets }, ... }, overage, t }
    function loadUsage() {
        run(["usage"], o => {
            if (!o.ok) return;
            const all = Object.assign({}, o.accounts);
            for (const id in root.usage) if (!all[id] || all[id].t < root.usage[id].t) all[id] = root.usage[id];
            root.usage = all;
        });
    }
    function setUsage(id, u) { const all = Object.assign({}, usage); all[id] = u; usage = all; }

    // ---- the chats that are open or working: owned here so no window can cut one off ----
    property var live: []               // ChatSession objects
    readonly property int workingCount: live.filter(c => c.working).length
    onWorkingCountChanged: if (workingCount === 0) maybeQuit()
    signal listChanged()                // saved chat lists should reload
    Component { id: sessionC; ChatSession {} }
    function find(pid, cid) { return live.find(c => c.projectId === pid && c.chatId === cid) || null; }
    // the chat's session, made if needed; give it back with release()
    function session(pid, cid) {
        let c = cid ? find(pid, cid) : null;
        if (!c) {
            c = sessionC.createObject(root);
            c.changed.connect(root.listChanged);
            live = live.concat([c]);
            c.load(pid, cid);
        }
        c.views++;
        return c;
    }
    function release(c) {
        if (!c || live.indexOf(c) < 0) return;
        c.views--;
        if (c.views <= 0 && c.chatId === "" && !c.working) drop(c);   // an empty new chat
        else listChanged();
    }
    function drop(c) {
        if (!c || live.indexOf(c) < 0) return;
        live = live.filter(x => x !== c);
        c.stopProc();
        c.destroy();
    }
    onProjectsChanged: {
        for (const c of live.slice()) if (loaded && !project(c.projectId)) drop(c);
    }

    // ---- the window (IPC) ----
    property var ids: []
    property int raise: 0
    property string wantProject: ""     // a project to show when the window opens / is raised
    property string wantDir: ""         // a folder to open as a project ("Ask Claude about this folder")
    function open() { quitTimer.stop(); if (ids.length === 0) ids = [1]; else raise++; }
    function openProject(id) { wantProject = id; open(); }
    function openDir(d) { wantDir = d; open(); }
    function closeWin() { ids = []; maybeQuit(); }
    function stateJson() { return JSON.stringify({ open: ids.length > 0, mini: miniShown, cli: cliVersion, accounts: accounts.length, projects: projects.length, working: workingCount }); }

    // ---- the corner panel (MiniPanel.qml, from the tray's Claude button) ----
    property bool miniMade: false       // created on first use, then kept while the process lives
    property bool miniShown: false
    property int miniRaise: 0
    property string miniScreen: ""      // the output it sits on (the bottom bar's)
    function showMini(screen) {
        quitTimer.stop();
        if (screen) miniScreen = screen;
        miniMade = true; miniShown = true; miniRaise++;
    }
    function toggleMini(screen) { if (miniShown) hideMini(); else showMini(screen); }
    function hideMini() { miniShown = false; maybeQuit(); }
    // EXPAND: the full window takes over the mini's chat (still running) and its draft
    property var handoff: null          // { chat: ChatSession, draft }
    function expand(chat, draft) { handoff = { chat: chat, draft: draft || "" }; miniShown = false; open(); }

    // AI runs as its own quickshell process; it exits shortly after its window and corner panel close
    // and no chat is still working.
    function maybeQuit() { quitTimer.restart(); }
    Timer {
        id: quitTimer; interval: 800
        onTriggered: if (root.ids.length === 0 && !root.miniShown && root.workingCount === 0) Qt.quit()
    }

    Component.onCompleted: { checkCli(); reload(); loadUsage(); }
    // Re-check every 6 h: picks up a new version and lets ai.py run `claude update` (it only
    // updates itself in interactive sessions, never under -p).
    Timer { interval: 6 * 3600 * 1000; repeat: true; running: true; onTriggered: root.checkCli() }

    // ---- helper process: run(args, callback(parsedJson), stdinLine?) ----
    function run(args, cb, input) {
        procC.createObject(root, { command: ["python3", root.helper].concat(args), cb: cb, input: input || "" });
    }
    Component {
        id: procC
        Process {
            id: p
            property var cb
            property string input: ""
            stdinEnabled: input !== ""
            onStarted: if (input !== "") write(input + "\n")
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
    // A long-running helper command with JSON-line events: stream(args, onEvent(o)) -> the Process
    // (write() a line to it; set running = false to stop it).
    function stream(args, onEvent) {
        return streamC.createObject(root, { command: ["python3", root.helper].concat(args), onEvent: onEvent });
    }
    Component {
        id: streamC
        Process {
            id: s
            property var onEvent
            property bool ready: false      // free for the caller (ChatSession: Claude Code has started)
            stdinEnabled: true
            stdout: SplitParser {
                onRead: line => {
                    let o = null;
                    try { o = JSON.parse(line); } catch (e) { return; }
                    if (s.onEvent) s.onEvent(o);
                }
            }
            onExited: Qt.callLater(() => s.destroy())
            Component.onCompleted: running = true
        }
    }
}
