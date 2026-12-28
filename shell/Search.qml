pragma Singleton

// Search.qml - what the launcher finds: a sum, apps, open windows, Settings pages and files.
// With nothing typed it is the apps started most, the files opened last, then every app. Nothing here
// runs while the launcher is closed; files are looked up by a short-lived helper
// (apps/search/filesearch.py) once typing pauses, no index.
// Results are DesktopEntry objects (apps) or plain objects:
//   { id, kind: "app"|"calc"|"timer"|"window"|"setting"|"file", tag, name, sub, icon, sec?, ... }
// ("app" wraps a DesktopEntry in `entry`; `sec` is the idle list's heading it belongs under)
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "apps/calc/CalcEngine.js" as Calc
import "apps/data"

Singleton {
    id: root

    readonly property bool dryRun: Quickshell.env("ULTIMIT_DRY_RUN") === "1"
    readonly property string home: Quickshell.env("HOME") || ""

    property string query: ""
    property var files: []              // last answer of the helper; filter() drops what no longer matches
    readonly property bool searching: wait.running || proc.running
    signal filesFound()

    // ---- files ----
    readonly property string fileQuery: query.trim().length >= 2 ? query.trim() : ""
    onFileQueryChanged: {
        proc.running = false;           // the old search is of no use any more
        if (fileQuery === "") { wait.stop(); files = []; }
        else wait.restart();
    }
    Timer {
        id: wait
        interval: 160
        onTriggered: if (proc.running) restart(); else {
            proc.command = ["python3", "-I", Quickshell.shellPath("apps/search/filesearch.py"), "--", root.fileQuery];
            proc.running = true;
        }
    }
    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                let r = null;
                try { r = JSON.parse(text); } catch (e) { return; }   // stopped half way
                if (r.q !== root.fileQuery) return;
                root.files = r.files;
                root.filesFound();
            }
        }
    }

    // ---- files opened last (apps/search/recent.py), read again each time the launcher opens ----
    property var recent: []
    signal recentFound()
    Connections {
        target: Config
        function onLauncherOpenChanged() { if (Config.launcherOpen && !recentProc.running) recentProc.running = true; }
    }
    Process {
        id: recentProc
        command: ["python3", "-I", Quickshell.shellPath("apps/search/recent.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                let r = null;
                try { r = JSON.parse(text); } catch (e) { return; }
                if (JSON.stringify(r.files) === JSON.stringify(root.recent)) return;
                root.recent = r.files;
                root.recentFound();
            }
        }
    }

    // Nothing typed. An app under "Frequent" is in the whole list too, so it gets an id of its own.
    function idleResults(apps) {
        const byId = {};
        for (const e of apps) byId[e.id] = e;
        const often = AppUsage.ranked(Date.now()).filter(id => byId[id]).slice(0, 5)
            .map(id => ({ id: "often:" + id, kind: "app", sec: "Frequent", entry: byId[id], name: AppSearch.label(byId[id]), icon: byId[id].icon,
                          sub: byId[id].genericName || byId[id].comment || "" }));
        const files = recent.map(f => Object.assign(fileResult(f), { id: "recent:" + f.p, sec: "Recent" }));
        return often.concat(files, apps);
    }

    function tilde(p) { return home !== "" && (p === home || p.startsWith(home + "/")) ? "~" + p.slice(home.length) : p; }
    function fileIcon(f) {
        if (f.d) return "folder";
        const n = f.n.toLowerCase();
        if (/\.(png|jpe?g|gif|webp|svg|bmp|avif|heic|tiff?|kra|xcf|psd)$/.test(n)) return "image-x-generic";
        if (/\.(mp4|mkv|webm|mov|avi|m4v)$/.test(n)) return "video-x-generic";
        if (/\.(mp3|flac|ogg|opus|wav|m4a|aac)$/.test(n)) return "audio-x-generic";
        if (/\.pdf$/.test(n)) return "application-pdf";
        if (Data.archiveExtRe.test(n)) return "package-x-generic";
        return "text-x-generic";
    }
    function fileResults(q) {
        const words = q.split(/\s+/);
        return files.filter(f => { const n = f.n.toLowerCase(); return words.every(w => n.indexOf(w) >= 0); })
            .map(fileResult);
    }
    function fileResult(f) {
        return { id: "file:" + f.p, kind: "file", tag: f.d ? "Folder" : "File", name: f.n, dir: f.d, path: f.p,
                 sub: tilde(f.p.slice(0, f.p.length - f.n.length - 1)), icon: fileIcon(f) };
    }

    // ---- the rest ----
    // A sum: has a digit and something to work out, and isn't a date (2026-12-26).
    function calcResult(q) {
        const s = q.replace(/^=|=$/g, "").trim();
        if (!/\d/.test(s) || !/[-+*\/^%×÷−√]|\d\s*\(|sqrt|sin|cos|tan|log|ln|abs|exp/.test(s)) return null;
        if (/^[-+]?[\d.]+$/.test(s) || /^\d{4}-\d{1,2}(-\d{0,2})?$/.test(s)) return null;
        const r = Calc.calc(s, { deg: true });
        return r.ok ? { id: "calc", kind: "calc", tag: "Enter copies", name: r.text, sub: s + " =", icon: "ultimit-calc" } : null;
    }
    // "timer 10", "timer 1h 30m", "timer 90s": a bare number is minutes. (The lookahead keeps the
    // minutes from taking the 9 of "90s".)
    function timerResult(q) {
        const m = /^timer\s+(?:(\d+(?:\.\d+)?)\s*h(?:ours?|r)?)?\s*(?:(\d+(?:\.\d+)?)(?![\d.])\s*(?:m(?:in(?:utes?)?)?)?)?\s*(?:(\d+)\s*s(?:ec(?:onds?)?)?)?$/.exec(q);
        if (!m) return null;
        const min = (Number(m[1]) || 0) * 60 + (Number(m[2]) || 0) + (Number(m[3]) || 0) / 60;
        if (min <= 0 || min > 24 * 60) return null;
        return { id: "timer", kind: "timer", tag: "", name: "Timer: " + Countdown.span(min), minutes: min, icon: "ultimit-clock",
                 sub: "Ends at " + Countdown.clock(Date.now() + min * 60000) + (Countdown.active ? " · replaces the one that is set" : "") };
    }
    // The command for a timer `delta` minutes longer or shorter than `min` (the launcher's - and +).
    // Never down to nothing: at least a minute, or what was typed when that is less.
    function timerCommand(min, delta) {
        const s = Math.round(Math.min(24 * 60, Math.max(Math.min(min, 1), min + delta)) * 60);
        const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
        return "timer " + [h ? h + "h" : "", m ? m + "m" : "", s % 60 ? s % 60 + "s" : ""].filter(x => x).join(" ");
    }
    // How well a text matches, same steps as AppSearch.score's names.
    function match(text, q) {
        const t = text.toLowerCase();
        return t.startsWith(q) ? 3 : (t.indexOf(" " + q) >= 0 ? 2 : (t.indexOf(q) >= 0 ? 1 : 0));
    }
    function windowResults(q) {
        const out = [], wins = ToplevelManager.toplevels.values;
        for (let i = 0; i < wins.length; i++) {
            const tl = wins[i], de = tl.appId ? DesktopEntries.heuristicLookup(tl.appId) : null;
            const title = AppSearch.windowTitle(tl.title, tl.appId) || tl.appId || "Untitled";
            const app = de ? AppSearch.label(de) : "";
            const m = Math.max(match(title, q), match(app, q));
            if (m > 0) out.push({ s: 58 + m * 10, r: { id: "win:" + i, kind: "window", tag: "Open window", name: title, tl: tl,
                                  sub: app !== title ? app : "", icon: Icons.windowIcon(tl.appId, tl.title) || (de ? de.icon : "") || tl.appId } });
        }
        return out;
    }
    function settingResults(q) {
        const out = [];
        for (const p of SettingsPages.list) {
            const m = match(p.n, q);
            const hit = p.kw.split(", ").find(k => match(k, q) >= 2) || "";
            if (m < 2 && hit === "") continue;
            out.push({ s: m >= 2 ? 65 + m * 10 : 70, r: { id: "set:" + p.id, kind: "setting", tag: "Setting", name: p.n, page: p.id,
                       sub: m >= 2 ? "" : hit.charAt(0).toUpperCase() + hit.slice(1), icon: "ultimit-settings" } });
        }
        return out;
    }

    // Best first: the sum, good matches of every kind, files, then apps that match only loosely
    // (a word in the description, scattered letters).
    function results() {
        const q = query.trim().toLowerCase();
        const apps = AppSearch.filter(query);
        if (q === "") return idleResults(apps);
        const good = [], loose = [];
        for (const e of apps) {
            const s = AppSearch.score(e, q);
            if (s > 30) good.push({ s: s, r: e }); else loose.push(e);
        }
        const mixed = q.length < 2 ? good : good.concat(windowResults(q), settingResults(q));
        mixed.sort((a, b) => b.s - a.s);   // stable: apps stay in AppSearch's order
        const sum = timerResult(q) || calcResult(q);
        return (sum ? [sum] : []).concat(mixed.map(x => x.r), fileResults(q), loose);
    }

    // Enter / click. The launcher is still open (the clipboard needs its keyboard focus).
    function run(r) {
        switch (r.kind) {
        case "calc": Quickshell.clipboardText = r.name; Config.closeLauncher(); Toasts.show("Copied", r.name); return;
        case "timer": Config.closeLauncher(); Countdown.start(r.minutes); if (Osd.pillScreen === "") Toasts.show("Timer", Countdown.totalText + ", ends at " + Countdown.endText); return;
        case "window":
            Config.closeLauncher();
            if (ToplevelManager.toplevels.values.indexOf(r.tl) >= 0) RailWindows.focusWindow(r.tl);
            return;
        case "setting": Config.closeLauncher(); Config.openSettings(r.page); return;
        case "file": Config.closeLauncher(); openFile(r); return;
        }
        const e = r.kind === "app" ? r.entry : r;
        Config.closeLauncher();
        AppUsage.note(e.id);
        e.execute();
    }
    // As a double click in DATA, except that a script is shown in its folder: Enter in a search
    // should not run one by accident.
    function openFile(r) {
        if (r.dir) Data.show(r.path);
        else if (/\.(sh|desktop)$/i.test(r.name) || Data.archiveExtRe.test(r.name)) Data.showFile(r.path);
        else if (dryRun) console.log("[dry-run] xdg-open " + r.path);
        else Quickshell.execDetached(["xdg-open", r.path]);
    }
}
