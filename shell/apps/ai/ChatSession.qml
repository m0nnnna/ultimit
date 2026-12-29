// ChatSession.qml - one chat: its history (items), and while the AI works, the running `ai.py session`
// with what it streams back. load(project, chat) shows a chat ("" = a new one); send() starts or
// resumes the CLI as needed. Claude.qml owns the sessions, not the windows: a window only borrows one
// (Claude.session / release), so switching chats or closing the window never stops a working chat.
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root

    property string projectId: ""
    property string chatId: ""          // "" = a new chat, not saved until its first message
    property var meta: ({})             // { title, account, session, ... } from ai.py
    property bool loading: false
    property string firstText: ""       // names a new chat until ai.py's title arrives
    readonly property string title: (meta && meta.title) || firstText
    property bool busy: false           // a turn is running
    property bool live: proc !== null   // Claude Code is running for this chat
    property string liveText: ""        // the reply as it streams in
    property bool thinking: false
    property string statusText: ""      // Claude Code's own one-line summary of what it is doing
    property var ask: null              // the permission request waiting for an answer
    property var askQueue: []
    property string info: ""            // after a turn: "2 turns · $0.01 · 4.1 s"
    property string limit: ""           // usage warning from Claude Code
    property var usage: null            // this chat's totals: { cost, input, output, cacheRead, cacheWrite, turns }
    property var context: null          // { used, window, compactAt }: how full the context was after the last turn
    property int compactions: 0         // how often Claude Code compacted this chat
    property string modelName: ""       // the model Claude Code reports
    property var proc: null
    property var pending: []            // messages typed before Claude Code was ready
    property bool sysinfoUsed: false    // the system summary went with a message in this chat
    property string account: ""         // a new chat: the account it starts with ("" = the project's)
    property var crew: []               // the helpers: [{ account, name, provider, goodAt }]
    property var crewWanted: null       // helpers picked before the chat's process was up: sent once it is
    property var helpersBusy: []        // the helpers working right now (account ids)
    property var tasks: []              // background agents the lead started: [{ id, type, name }]
    property int views: 0               // how many windows / panels show this chat (Claude.qml)
    // a turn running, a question waiting, or a message on its way: closing this would lose something
    readonly property bool working: busy || ask !== null || pending.length > 0 || tasks.length > 0 || helpersBusy.length > 0
    readonly property string activity: ask !== null ? "needs you" : working ? "working" : ""
    readonly property bool unseen: views <= 0 || (Claude.ids.length === 0 && !Claude.miniShown)
    onAskChanged: if (ask !== null && unseen) notify("Needs your answer")
    onWorkingChanged: if (!working && unseen) notify("Finished")
    function notify(what) {
        Quickshell.execDetached(["notify-send", "-a", "AI", "--", what, title || "A chat"]);
    }
    // an idle chat nobody looks at is let go after a while (its CLI process with it); it resumes on open
    Timer { interval: 5 * 60000; running: root.views <= 0 && !root.working; onTriggered: Claude.drop(root) }

    readonly property alias items: itemModel
    signal changed()                    // the chat list should reload (a new chat was saved, a title set)

    ListModel { id: itemModel }

    function addItem(o) {
        itemModel.append({ k: o.k || "note", text: o.text || o.task || "", name: o.name || "", summary: o.summary || "",
                       status: o.status || "", out: o.out || "", tid: o.id || "", kind: o.kind || "",
                       sysinfo: !!o.sysinfo, images: (o.images || []).join("\n"),
                       by: o.by || "", hidden: false, collapsed: false });
    }
    // ---- helpers' work: a "helper" item heads what that helper did; done, the block folds up
    function helperDone(by, error, text) {
        let h = -1;
        for (let i = itemModel.count - 1; i >= 0; i--)
            if (itemModel.get(i).k === "helper" && itemModel.get(i).by === by) { h = i; break; }
        if (h < 0) return;
        itemModel.setProperty(h, "status", error ? "error" : "ok");
        itemModel.setProperty(h, "out", text || "");
        setFolded(h, true);
    }
    function setFolded(h, fold) {
        itemModel.setProperty(h, "collapsed", fold);
        const by = itemModel.get(h).by;
        for (let i = h + 1; i < itemModel.count; i++) {   // helpers work side by side: their items interleave
            if (itemModel.get(i).by !== by) continue;
            if (itemModel.get(i).k === "helper") break;
            itemModel.setProperty(i, "hidden", fold);
        }
    }
    function toggleHelper(h) { if (h >= 0 && h < itemModel.count && itemModel.get(h).k === "helper") setFolded(h, !itemModel.get(h).collapsed); }
    function crewFromMeta(m) {
        return (m.helpers || []).map(h => Claude.account(h.account)).filter(a => !!a)
            .map(a => ({ account: a.id, name: a.name, provider: a.provider || "claude", goodAt: a.goodAt || "" }));
    }
    function setCrew(ids) {
        crew = ids.map(id => Claude.account(id)).filter(a => !!a)
            .map(a => ({ account: a.id, name: a.name, provider: a.provider || "claude", goodAt: a.goodAt || "" }));
        if (proc && proc.ready) proc.write(JSON.stringify({ op: "crew", helpers: ids }) + "\n");
        else if (chatId !== "") Claude.run(["chat-helpers", projectId, chatId, ids.join(",")], o => { if (o.ok) root.meta = o.meta; });
        else crewWanted = ids;
    }
    function toolResult(id, error, out) {
        for (let i = itemModel.count - 1; i >= 0; i--) {
            if (itemModel.get(i).k === "tool" && itemModel.get(i).tid === id) {
                itemModel.setProperty(i, "status", error ? "error" : "ok");
                itemModel.setProperty(i, "out", out || "");
                return;
            }
        }
    }

    // ---- which chat ----
    function load(pid, cid) {
        stopProc();
        projectId = pid; chatId = cid || ""; meta = ({}); itemModel.clear();
        liveText = ""; statusText = ""; info = ""; limit = ""; modelName = ""; ask = null; askQueue = [];
        usage = null; context = null; compactions = 0; crewWanted = null; helpersBusy = []; tasks = [];
        const pr = Claude.project(pid);
        crew = cid ? [] : crewFromMeta({ helpers: ((pr || {}).helpers || []).map(a => ({ account: a })) });
        busy = false; thinking = false; sysinfoUsed = false; pending = [];
        if (chatId === "") return;
        loading = true;
        const want = chatId;
        Claude.run(["chat", pid, cid], o => {
            if (root.chatId !== want) return;
            root.loading = false;
            if (!o.ok) { root.addItem({ k: "note", kind: "error", text: o.err }); return; }
            root.meta = o.meta;
            root.usage = o.meta.usage || null;
            root.context = o.meta.context || null;
            root.compactions = o.meta.compactions || 0;
            root.crew = root.crewFromMeta(o.meta);
            for (const it of o.items) {
                if (it.k === "helper_done") { root.helperDone(it.by, it.error, it.text); continue; }
                root.addItem(it);
                if (it.sysinfo) root.sysinfoUsed = true;
            }
        });
    }

    // ---- talking to Claude Code ----
    function send(text, withSysinfo, images) {
        text = text.trim();
        images = images || [];
        if (text === "" && images.length === 0) return;
        if (firstText === "") firstText = text.replace(/\s+/g, " ").slice(0, 60);
        addItem({ k: "user", text: text, sysinfo: withSysinfo, images: images });
        if (withSysinfo) sysinfoUsed = true;
        busy = true; info = ""; statusText = ""; liveText = "";
        const cmd = JSON.stringify({ op: "send", text: text, sysinfo: !!withSysinfo, images: images });
        if (proc && proc.ready) proc.write(cmd + "\n");
        else { pending = pending.concat([cmd]); if (!proc) startProc(); }
    }
    function interrupt() { if (proc) proc.write(JSON.stringify({ op: "interrupt" }) + "\n"); }
    function permit(allow, always) {
        if (!ask || !proc) return;
        proc.write(JSON.stringify({ op: "permit", rid: ask.rid, allow: allow, always: always }) + "\n");
        addItem({ k: "note", kind: "perm", text: (allow ? (always ? "Allowed (always)" : "Allowed") : "Declined") + ": " + ask.tool + " " + ask.summary });
        nextAsk();
    }
    function answer(answers) {        // AskUserQuestion: { question: answer }
        if (!ask || !proc) return;
        proc.write(JSON.stringify({ op: "permit", rid: ask.rid, allow: true, always: false, answers: answers }) + "\n");
        addItem({ k: "note", kind: "perm", text: "Answered: " + Object.keys(answers).map(k => answers[k]).join("; ") });
        nextAsk();
    }
    function nextAsk() { ask = askQueue.length ? askQueue[0] : null; askQueue = askQueue.slice(1); }
    // STOP: end the CLI and anything it has running; the next message resumes the chat
    function stop() {
        stopProc();
        busy = false; thinking = false; statusText = ""; liveText = ""; ask = null; askQueue = []; pending = [];
        helpersBusy = []; tasks = [];
    }
    function stopProc() {
        if (!proc) return;
        proc.write(JSON.stringify({ op: "close" }) + "\n");
        proc.onEvent = null;     // a closing chat no longer touches the screen
        proc = null;
    }

    function startProc() {
        const p = Claude.stream(["session", projectId, chatId === "" ? "new" : chatId].concat(chatId === "" && account !== "" ? [account] : []),
                                o => root.handle(o));
        p.ready = false;
        proc = p;
    }

    // what a helper does while the chat waits for it (its events carry helper: <account>)
    function handleHelper(o) {
        switch (o.ev) {
        case "text": addItem({ k: "claude", text: o.text, by: o.helper }); break;
        case "tool": addItem({ k: "tool", name: o.name, summary: o.summary, id: o.id, status: "run", by: o.helper }); break;
        case "tool_result": toolResult(o.id, o.error, o.out); break;
        case "note": addItem({ k: "note", kind: o.kind || "error", text: o.text, by: o.helper }); break;
        case "usage": Claude.setUsage(o.account, o); break;
        case "ask": if (ask) askQueue = askQueue.concat([o]); else ask = o; break;
        case "asked":
            if (o.cancelled) {
                if (ask && ask.rid === o.rid) nextAsk();
                else askQueue = askQueue.filter(a => a.rid !== o.rid);
            }
            break;
        }
    }

    function handle(o) {
        if (o.helper && o.ev !== "helper_start" && o.ev !== "helper_done") { handleHelper(o); return; }
        switch (o.ev) {
        case "started":
            proc.ready = true;
            if (chatId === "") chatId = o.chat;
            meta = o.meta;
            crew = o.crew || [];
            if (crewWanted !== null) { proc.write(JSON.stringify({ op: "crew", helpers: crewWanted }) + "\n"); crewWanted = null; }
            for (const c of pending) proc.write(c + "\n");
            pending = [];
            root.changed();
            break;
        case "crew":
            crew = o.crew || [];
            break;
        case "helper_start":
            liveText = ""; thinking = false;
            helpersBusy = helpersBusy.filter(a => a !== o.helper).concat([o.helper]);
            statusText = o.name + " is working";
            addItem({ k: "helper", by: o.helper, name: o.name, text: o.task, status: "run" });
            break;
        case "helper_done":
            helpersBusy = helpersBusy.filter(a => a !== o.helper);
            if (helpersBusy.length === 0) statusText = "";
            helperDone(o.helper, o.error, o.text);
            break;
        case "turn":                     // the lead started a turn by itself (a background agent finished)
            busy = true; info = "";
            break;
        case "tasks":
            tasks = o.tasks || [];
            break;
        case "init":
            modelName = o.model || "";
            break;
        case "delta":
            thinking = false;
            liveText += o.text;
            break;
        case "thinking":
            thinking = true;
            break;
        case "status":
            statusText = o.text || "";
            break;
        case "text":
            liveText = ""; thinking = false;
            addItem({ k: "claude", text: o.text });
            break;
        case "tool":
            liveText = ""; thinking = false;
            addItem({ k: "tool", name: o.name, summary: o.summary, id: o.id, status: "run" });
            break;
        case "tool_result":
            toolResult(o.id, o.error, o.out);
            break;
        case "ask":
            if (ask) askQueue = askQueue.concat([o]); else ask = o;
            break;
        case "asked":
            if (o.cancelled) {
                if (ask && ask.rid === o.rid) nextAsk();
                else askQueue = askQueue.filter(a => a.rid !== o.rid);
            }
            break;
        case "retry":
            statusText = "Connection trouble, trying again (" + o.attempt + " of " + o.max + ")";
            break;
        case "limit":
            limit = o.used ? Math.round(o.used * 100) + "% of the " + (o.type || "").replace(/_/g, "-") + " limit used" : "";
            break;
        case "usage":
            Claude.setUsage(o.account, o);
            break;
        case "result": {
            if (o.usage) usage = o.usage;
            if (o.context) context = o.context;
            busy = false; thinking = false; statusText = ""; liveText = "";
            if (o.error && o.text) addItem({ k: "note", kind: "error", text: o.text });
            const parts = [];
            if (o.turns) parts.push(o.turns + (o.turns === 1 ? " step" : " steps"));
            if (o.cost) parts.push("$" + Number(o.cost).toFixed(o.cost < 0.1 ? 3 : 2));
            if (o.ms) parts.push((o.ms / 1000).toFixed(1) + " s");
            if (o.denied) parts.push(o.denied + " declined");
            info = parts.join(" · ");
            root.changed();
            break;
        }
        case "compacted":
            addItem({ k: "note", kind: "compact", text: o.text });
            compactions = o.compactions || compactions + 1;
            break;
        case "note":
            addItem({ k: "note", kind: "error", text: o.text });
            break;
        case "exit":
            if (o.code !== 0 && (o.err || o.code === -1)) addItem({ k: "note", kind: "error", text: o.err || "Claude Code stopped." });
            busy = false; thinking = false; liveText = ""; ask = null; askQueue = []; helpersBusy = []; tasks = []; pending = [];
            proc = null;
            root.changed();
            break;
        }
    }
    Component.onDestruction: stopProc()
}
