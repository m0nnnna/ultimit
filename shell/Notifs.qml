pragma Singleton

// Notifs.qml - notification server (replaces GNOME Shell's) + popup/history state.
//   Notifs.popups   ListModel of live popups (rendered by components/ToastOverlay.qml)
//   Notifs.list     ListModel of history, newest first, max 50 (alias: Notifs.history)
//   Notifs.count    history length
//   Notifs.dnd      do-not-disturb: suppresses popups (critical ones still show), history is kept
//   Notifs.clear()  / Notifs.dismiss(id) / Notifs.toggleDnd()
// Row roles (both models): nid, kind ("notif"|"toast"), app, title, body (sanitized StyledText),
// icon, image, urgency (0 low, 1 normal, 2 critical), timeout (ms, 0 = sticky), actions (JSON
// [{id,text}] without "default"), hasDefault, command, time (epoch ms), rev.
// Toasts.show() feeds the same popups (kind "toast", negative nid, not kept in history).
// Notifs.tickerItems  notifications crawling in the top bar's ticker, newest first: { nid, app, icon,
//                 title, body (plain text), urgency, hasDefault, entry }. Added with a popup (so not
//                 while do-not-disturb or a Game Mode hold, unless critical); stays until clicked, closed,
//                 dismissed, or a window of the sending app gets focus (clearApp).
// IPC: qs ipc call notifs toggleDnd|dnd <bool>|clear|count|ticker
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Wayland

Singleton {
    id: root

    property bool dnd: false
    // Game Mode (GameMode.qml): popups are held while a game is in front, critical ones still show.
    property bool gameHold: false
    property int gameHeld: 0
    readonly property int maxHistory: 50
    readonly property int maxPopups: 5
    readonly property alias popups: popupModel
    readonly property alias list: historyModel
    readonly property alias history: historyModel
    readonly property int count: historyModel.count
    readonly property int popupCount: popupModel.count

    ListModel { id: popupModel }
    ListModel { id: historyModel }

    property var live: ({})      // nid -> Notification (tracked while its popup is up)
    property var watchers: ({})  // nid -> Connections holder
    property int _toastSeq: 0
    property var _toastClicks: ({})   // toast nid -> function run when the card is clicked

    // ---------- the ticker's notification items ----------
    property var tickerItems: []
    signal tickerAdded()
    function plain(s) {   // sanitized StyledText -> one line of plain text
        return String(s || "").replace(/<br>/g, " ").replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
            .replace(/&quot;/g, "\"").replace(/&amp;/g, "&").replace(/\s+/g, " ").trim();
    }
    function tickerItem(e) {
        return { nid: e.nid, app: e.app, icon: e.icon, title: e.title, body: plain(e.body), urgency: e.urgency,
                 hasDefault: e.hasDefault, entry: e.entry || "" };
    }
    function tickerAdd(e) {
        tickerItems = [tickerItem(e)].concat(tickerItems.filter(t => t.nid !== e.nid)).slice(0, 12);
        tickerAdded();
    }
    function tickerUpdate(e) {
        const i = tickerItems.findIndex(t => t.nid === e.nid);
        if (i < 0) return;
        const t = tickerItem(e);
        const a = tickerItems.slice(); a[i] = t; tickerItems = a;
    }
    function tickerRemove(nid) {
        if (tickerItems.some(t => t.nid === nid)) tickerItems = tickerItems.filter(t => t.nid !== nid);
    }
    // Opening the app that sent a notification reads it: when one of its windows gets focus, its
    // ticker items and popups go (history keeps them). Matched on desktop entry / app name vs app id.
    function appKeys(s) {
        s = String(s || "").toLowerCase().replace(/\.desktop$/, "");
        if (!s) return [];
        const k = [s, s.replace(/[\s_]+/g, "-")];
        const d = s.split("."); if (d.length > 1) k.push(d[d.length - 1]);
        return k;
    }
    function clearApp(appId) {
        if (!appId) return;
        const win = appKeys(appId), e = DesktopEntries.heuristicLookup(appId);
        if (e) for (const k of appKeys(e.id)) win.push(k);
        const hit = t => appKeys(t.entry).concat(appKeys(t.app)).some(k => win.indexOf(k) >= 0);
        const gone = tickerItems.filter(hit).map(t => t.nid);
        for (let i = popupModel.count - 1; i >= 0; i--) {
            const p = popupModel.get(i);
            if (p.kind === "notif" && hit(p) && gone.indexOf(p.nid) < 0) gone.push(p.nid);
        }
        for (const nid of gone) { tickerRemove(nid); if (live[nid]) release(nid, true); }
    }
    Connections {
        target: ToplevelManager
        function onActiveToplevelChanged() { focusCheck.restart(); }
    }
    Connections {
        target: ToplevelManager.activeToplevel
        ignoreUnknownSignals: true
        function onAppIdChanged() { focusCheck.restart(); }
    }
    Timer {   // let the app id settle after a focus change
        id: focusCheck
        interval: 250
        onTriggered: { const t = ToplevelManager.activeToplevel; if (t) root.clearApp(t.appId); }
    }
    // Click on a ticker item: the sender's default action while its notification is live.
    function invokeDefault(nid) {
        const n = live[nid];
        tickerRemove(nid);
        if (!n) return false;
        const a = n.actions || [];
        for (let i = 0; i < a.length; i++)
            if (a[i].identifier === "default") { a[i].invoke(); release(nid, true); return true; }
        return false;
    }

    // ---------- helpers ----------
    function esc(s) {
        return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }
    // Body markup (freedesktop subset) -> Qt StyledText: everything escaped, then only
    // <b> <i> <u> <br> and <a href="http(s)://..."> are re-enabled. Images/other tags stay inert text.
    function sanitize(s) {
        let t = esc(s || "");
        t = t.replace(/&lt;(\/?)(b|i|u)&gt;/gi, "<$1$2>");
        t = t.replace(/&lt;br\s*\/?&gt;/gi, "<br>");
        t = t.replace(/&lt;a\s+href=(?:"|&quot;)?(https?:\/\/[^"'\s<>&]*)(?:"|&quot;)?[^&]*?&gt;/gi, '<a href="$1">');
        t = t.replace(/&lt;\/a&gt;/gi, "</a>");
        t = t.replace(/\r?\n/g, "<br>");
        return t;
    }
    function iconUrl(name) {
        if (!name) return "";
        if (name.startsWith("/")) return "file://" + name;
        if (name.startsWith("file:") || name.startsWith("image:")) return name;
        return Icons.path(name);
    }
    function entryFrom(n, prev) {
        const acts = [];
        let hasDefault = false;
        const a = n.actions || [];
        for (let i = 0; i < a.length; i++) {
            if (a[i].identifier === "default") { hasDefault = true; continue; }
            if (acts.length < 3) acts.push({ id: a[i].identifier, text: a[i].text || a[i].identifier });
        }
        const urg = n.urgency === NotificationUrgency.Critical ? 2 : (n.urgency === NotificationUrgency.Low ? 0 : 1);
        const t = n.expireTimeout;                     // seconds; -1 = server default, 0 = never
        const ms = urg === 2 ? 0 : (t > 0 ? Math.round(t * 1000) : (t === 0 ? 0 : 6000));
        return {
            nid: n.id, kind: "notif",
            app: n.appName || n.desktopEntry || "", entry: n.desktopEntry || "",
            title: n.summary || "", body: sanitize(n.body),
            icon: iconUrl(n.appIcon), image: n.image || "",
            urgency: urg, timeout: ms,
            actions: JSON.stringify(acts), hasDefault: hasDefault, command: "",
            time: prev ? prev.time : Date.now(), rev: prev ? prev.rev + 1 : 0
        };
    }
    function indexOfNid(model, nid) {
        for (let i = 0; i < model.count; i++) if (model.get(i).nid === nid) return i;
        return -1;
    }

    // ---------- notification intake ----------
    NotificationServer {
        id: server
        keepOnReload: true
        actionsSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        bodyImagesSupported: false
        imageSupported: true
        persistenceSupported: true
        actionIconsSupported: false
        inlineReplySupported: false

        onNotification: n => root.intake(n)
    }

    Component {
        id: watcherComp
        Connections {
            id: w
            property int nid: 0
            function upd() { if (target) root.refresh(target); }
            function onSummaryChanged() { upd(); }
            function onBodyChanged() { upd(); }
            function onAppIconChanged() { upd(); }
            function onImageChanged() { upd(); }
            function onActionsChanged() { upd(); }
            function onUrgencyChanged() { upd(); }
            function onExpireTimeoutChanged() { upd(); }
            function onClosed(reason) { root.closedByApp(nid); }
        }
    }

    function intake(n) {
        const critical = n.urgency === NotificationUrgency.Critical;
        const held = gameHold && !critical && !dnd;   // dnd already hides it: nothing "missed" to report
        if (held) gameHeld++;
        const show = (!dnd && !gameHold) || critical;
        const e = entryFrom(n, null);
        if (!n.transient) {
            historyModel.insert(0, e);
            while (historyModel.count > maxHistory) historyModel.remove(historyModel.count - 1);
        }
        if (!show) return;               // not tracked -> server drops it (history keeps a copy)
        n.tracked = true;
        live[n.id] = n;
        watchers[n.id] = watcherComp.createObject(root, { target: n, nid: n.id });
        popupModel.append(e);
        if (Config.tickerNotifs && !n.transient) tickerAdd(e);
        while (popupModel.count > maxPopups) release(popupModel.get(0).nid, false);
    }

    // In-place update (replaces_id).
    function refresh(n) {
        let i = indexOfNid(popupModel, n.id);
        const prevP = i >= 0 ? popupModel.get(i) : null;
        const e = entryFrom(n, prevP ? { time: prevP.time, rev: prevP.rev } : null);
        if (i >= 0) popupModel.set(i, e);
        tickerUpdate(e);
        const h = indexOfNid(historyModel, n.id);
        if (h >= 0) {
            const old = historyModel.get(h);
            e.time = old.time; e.rev = old.rev + 1;
            historyModel.set(h, e);
        }
    }

    function forget(nid) {
        const w = watchers[nid];
        if (w) { w.target = null; w.destroy(); }
        delete watchers[nid];
        delete live[nid];
    }
    function closedByApp(nid) {              // CloseNotification from the sender
        forget(nid);
        tickerRemove(nid);
        const i = indexOfNid(popupModel, nid);
        if (i >= 0) popupModel.remove(i);
    }

    // Remove a popup (history stays). dismissed = user closed it, else it timed out.
    function release(nid, dismissed) {
        const i = indexOfNid(popupModel, nid);
        if (i >= 0) popupModel.remove(i);
        delete _toastClicks[nid];
        const n = live[nid];
        if (n) {
            forget(nid);
            if (dismissed) n.dismiss(); else n.expire();
        }
    }
    function expirePopup(nid) { release(nid, false); }
    function closePopup(nid) { tickerRemove(nid); release(nid, true); }

    function invoke(nid, actionId) {
        tickerRemove(nid);
        const f = _toastClicks[nid];
        if (f) { release(nid, true); f(); return; }
        const n = live[nid];
        if (!n) return;
        const a = n.actions || [];
        for (let i = 0; i < a.length; i++) {
            if (a[i].identifier === actionId) { a[i].invoke(); break; }
        }
        release(nid, true);
    }

    // ---------- public API ----------
    function dismiss(id) {
        tickerRemove(id);
        release(id, true);
        const h = indexOfNid(historyModel, id);
        if (h >= 0) historyModel.remove(h);
    }
    function clear() {
        while (popupModel.count > 0) release(popupModel.get(0).nid, true);
        tickerItems = [];
        historyModel.clear();
    }
    function toggleDnd() { dnd = !dnd; }

    // Toasts.show() lands here.
    // urgency 2 = critical (red card). onClick: run when the card is clicked. Returns the toast's
    // nid, for release(nid).
    function toast(title, message, command, timeoutMs, urgency, onClick) {
        if (gameHold && urgency !== 2) { gameHeld++; return 0; }   // held while a game is in front
        const nid = -(++_toastSeq);
        popupModel.append({
            nid: nid, kind: "toast", app: title || "", entry: "", title: "",
            body: esc(message || ""), icon: "", image: "", urgency: urgency === undefined ? 1 : urgency,
            timeout: timeoutMs === 0 ? 0 : (timeoutMs || (command ? 12000 : 4200)),   // 0 = sticky
            actions: "[]", hasDefault: !!onClick, command: command || "",
            time: Date.now(), rev: 0
        });
        if (onClick) _toastClicks[nid] = onClick;
        while (popupModel.count > maxPopups) release(popupModel.get(0).nid, false);
        return nid;
    }

    IpcHandler {
        target: "notifs"
        function toggleDnd(): void { root.toggleDnd(); }
        function dnd(on: bool): void { root.dnd = on; }
        function clear(): void { root.clear(); }
        function count(): int { return root.count; }
        // Test hook: a notification as the D-Bus server would hand it over (toast card + ticker item),
        // honouring do-not-disturb and the game hold. The devbox shares the live session bus, so the
        // real org.freedesktop.Notifications name is not ours there and notify-send can't be used.
        function inject(app: string, title: string, body: string): string {
            if (root.dnd || root.gameHold) return "held";
            const nid = root.toast(title, body, "", 6000, 1, null);
            if (Config.tickerNotifs) root.tickerAdd({ nid: nid, app: app, icon: "", title: title, body: body, urgency: 1, hasDefault: false });
            return String(nid);
        }
        function clearApp(appId: string): void { root.clearApp(appId); }
        function ticker(): string { return JSON.stringify(root.tickerItems.map(t => ({ nid: t.nid, app: t.app, title: t.title, body: t.body }))); }
    }
}
