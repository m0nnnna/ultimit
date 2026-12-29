pragma Singleton

// GameMode.qml - automatic Game Mode: while a game is in front the desktop gets out of the way.
//   GameMode.active     true while engaged (debounced: 1.5 s either way, so alt-tab or a fullscreen
//                       video does not flap)
//   GameMode.reason     "fullscreen" | "game-id" | "game-run" | "forced"
// Detection is apps/gamemode/detect.js (fullscreen window; steam_app_* / gamescope / wine / proton
// focused; a window of an ultimit-game-run game focused. Browsers, video players, terminals do not count).
// While active:
//   Config.gameModeActive  -> Config.desktopPaused: wallpaper, edge glow travel, rail spin, ticker,
//                             clock seconds, SysStats graphs, decode text and feed refresh all stop
//   Notifs.gameHold        -> toasts held (critical ones still show), summed up on exit
//   UiSounds               -> off
//   gamemode.py power on   -> power profile "performance", restored on exit (see gamemode.py)
// Also keeps the open game sessions (sessions) and reports each one that ends (sessionEnded).
// The compositor already turns on VRR and tearing and keeps direct scanout for a fullscreen window.
// Switches: Config.gameModeEnabled / gameModePower / gameModeHold (Settings > Power > Game Mode).
// IPC: qs ipc call gamemode status | force on|off|auto | launched <id>
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "apps/gamemode/detect.js" as Detect

Singleton {
    id: root

    property bool active: false
    property string reason: ""
    property string forced: ""          // "" (automatic) | "on" | "off", from IPC (tests, debugging)
    property bool powerOn: false        // the helper was asked to switch the profile
    property string profile: ""         // "performance" once the helper says it is set (not every machine has it)
    readonly property string helper: Quickshell.shellPath("apps/gamemode/gamemode.py")
    readonly property bool devbox: Quickshell.env("ULTIMIT_DEVBOX") === "1"

    // ultimit-game-run games (marker files): alive flag and the app ids learned for them
    property bool runAlive: false
    property var runPre: []
    property var runApps: []

    function windows() {
        const out = [];
        for (const t of ToplevelManager.toplevels.values)
            out.push({ appId: t.appId, fullscreen: t.fullscreen, minimized: t.minimized, focused: t.activated,
                       screens: t.screens.map(s => s ? s.name : "") });
        return out;
    }
    readonly property var wins: root.windows()
    onWinsChanged: { root.learn(); root.syncSessions(); }
    readonly property var verdict: Detect.classify(root.wins, { alive: root.runAlive, apps: root.runApps })
    readonly property bool wanted: root.forced === "on" ? true : (root.forced === "off" ? false : (Config.gameModeEnabled && root.verdict.active))

    onWantedChanged: {
        if (root.wanted === root.active) { settle.stop(); return; }
        if (root.forced !== "" || !Config.gameModeEnabled) root.apply(root.wanted);
        else settle.restart();
    }
    Timer { id: settle; interval: 1500; onTriggered: root.apply(root.wanted) }

    function init() {}   // referenced from shell.qml so the singleton (and its IPC) exist from the start

    function apply(on) {
        settle.stop();
        if (on === root.active) return;
        const why = root.forced === "on" ? "forced" : root.verdict.reason;
        if (on) {
            root.reason = why;
            // The toast first (before holding), and not over a game that owns the screen that carries toasts.
            const mainCovered = Quickshell.screens.some(s => Config.isMainScreen(s.name) && Config.isCovered(s.name));
            if (!mainCovered && root.announce) Toasts.show("GAME MODE · ON", Config.gameModeHold ? "Desktop quiet, notifications held" : "Desktop quiet", "", 2600);
            root.active = true;
            Config.gameModeActive = true;
            Notifs.gameHeld = 0;
            Notifs.gameHold = Config.gameModeHold;
            if (Config.gameModePower) root.setPower(true);
        } else {
            root.active = false;
            root.reason = "";
            Config.gameModeActive = false;
            Notifs.gameHold = false;
            root.setPower(false);
            const n = Notifs.gameHeld;
            Notifs.gameHeld = 0;
            // A game that just closed reports the held notifications in its own summary.
            const told = root.summarize && (root.sessions.some(s => s.lost > 0 && root.counts(s.start, s.lost))
                || root.ended.some(s => root.counts(s.start, s.end)));
            for (const s of root.sessions.concat(root.ended)) s.held += n;
            root.flushEnded();
            if (n > 0 && !told) Toasts.show("GAME MODE · OFF", n + (n === 1 ? " notification" : " notifications") + " while you played", "", 5000);
        }
    }

    // Settings switches act at once.
    Connections {
        target: Config
        function onGameModeHoldChanged() { if (root.active) { Notifs.gameHold = Config.gameModeHold; } }
        function onGameModePowerChanged() { if (root.active) root.setPower(Config.gameModePower); }
    }

    // ---- power profile (helper; restores the old one on off, at startup and if the shell dies) ----
    function setPower(on) {
        if (on) {
            if (root.powerOn) return;
            root.powerOn = true;
            // sh keeps qs as its parent: the helper's watcher restores the profile if the shell is killed
            powerOnProc.command = ["sh", "-c", "exec python3 \"$1\" power on --owner $PPID", "sh", root.helper];
            powerOnProc.running = true;
        } else if (root.powerOn) {
            root.powerOn = false;
            root.profile = "";
            if (!powerOnProc.running) { powerOffProc.command = ["python3", root.helper, "power", "off"]; powerOffProc.running = true; }
        }
    }
    Process {
        id: powerOnProc
        stdout: StdioCollector { onStreamFinished: root.profile = root.powerOn && text.trim() === "performance" ? "performance" : "" }
        onExited: if (!root.powerOn) { powerOffProc.command = ["python3", root.helper, "power", "off"]; powerOffProc.running = true; }
    }
    Process { id: powerOffProc }
    Process { id: staleProc; command: ["python3", root.helper, "power", "restore-stale"] }   // a crashed shell left it on

    // ---- ultimit-game-run games ----
    // ultimit-game-run tells us (launched) and leaves a marker (pid). "track" reports the live games
    // and then sleeps until one ends or we write a line, so nothing polls during a game.
    property var runs: []               // [{id, pid, since (s)}]
    function launched(id) { root.pollRun(); }
    function pollRun() {
        if (trackProc.running) { trackProc.asked = true; trackProc.write("\n"); }
        else trackProc.running = true;
    }
    Process {
        id: trackProc
        property bool asked: false      // a line was written and not answered yet
        command: ["python3", root.helper, "track"]
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                let list = [];
                try { list = JSON.parse(line); } catch (e) { console.warn("GameMode: bad track output:", line); }
                if (list.length > 0) trackProc.asked = false;   // after an empty list it exits: onExited asks again
                root.setRuns(list);
            }
        }
        onExited: {
            if (asked) { asked = false; running = true; }   // it was already leaving when we wrote
            else root.setRuns([]);
        }
    }
    function setRuns(list) {
        const alive = list.length > 0;
        if (alive && !root.runAlive) { root.runPre = root.wins.map(w => Detect.norm(w.appId)); root.runApps = []; }
        if (!alive) root.runApps = [];
        root.runs = list;
        root.runAlive = alive;
        root.syncSessions();
    }
    function learn() {   // which window is the game's
        if (!root.runAlive) return;
        const a = Detect.learn(root.wins, root.runPre, root.runApps);
        if (a !== root.runApps) root.runApps = a;
    }

    // ---- sessions: one per game we can name ----
    // A game is open while its ultimit-game-run process lives or a steam_app_<id> window exists. Other
    // fullscreen apps switch Game Mode on but are not recorded: nothing says they are games.
    // GamesWindow stores and announces what sessionEnded reports, and sets the two switches below.
    property bool announce: true        // the "Game Mode on" toast
    property bool summarize: true       // sessionEnded is shown as a summary
    property var sessions: []           // open: [{id, start (ms), lost (ms, 0 = open), held, title}]
    property var ended: []              // over, waiting for Game Mode to end: [{id, start, end, held, title}]
    property bool ready: false
    readonly property int minSession: root.devbox ? 2000 : 60000   // shorter ones were not played
    readonly property int grace: 5000   // a launcher window closing before the game's opens is one session
    signal sessionEnded(var session)

    function counts(start, end) { return end - start >= root.minSession; }
    function syncSessions() {
        if (!root.ready) return;
        const now = Date.now(), live = {};
        for (const r of root.runs) if (r.id !== "game") live[r.id] = { since: r.since * 1000, title: "" };
        const own = root.runs.some(r => !/^\d+$/.test(r.id));   // umu windows are called steam_app_* too
        for (const t of ToplevelManager.toplevels.values) {
            const id = Detect.steamId(t.appId);
            if (id === "" || (own && !live[id] && !root.sessions.some(s => s.id === id))) continue;
            live[id] = { since: live[id] ? live[id].since : now, title: t.title || "" };
        }
        const open = [], over = [];
        let changed = false;
        for (const s of root.sessions) {
            const l = live[s.id];
            if (l) {
                if (s.lost) { s.lost = 0; changed = true; }
                if (l.title) s.title = l.title;
            } else if (!s.lost) { s.lost = now; changed = true; }
            if (s.lost && now - s.lost >= root.grace) { over.push(s); changed = true; }
            else open.push(s);
        }
        for (const id in live)
            if (!open.some(s => s.id === id)) { open.push({ id: id, start: live[id].since, lost: 0, held: 0, title: live[id].title }); changed = true; }
        if (!changed) return;
        root.sessions = open;
        if (open.some(s => s.lost)) graceTimer.restart(); else graceTimer.stop();
        if (over.length === 0) return;
        root.ended = root.ended.concat(over.map(s => ({ id: s.id, start: s.start, end: s.lost, held: s.held, title: s.title })));
        if (!root.active) root.flushEnded();   // else after the hold, see apply()
    }
    function flushEnded() {
        const list = root.ended;
        root.ended = [];
        for (const s of list) if (root.counts(s.start, s.end)) root.sessionEnded(s);
    }
    Timer { id: graceTimer; interval: root.grace + 100; onTriggered: root.syncSessions() }

    Component.onCompleted: { staleProc.running = true; root.ready = true; root.pollRun(); root.syncSessions(); }
    Component.onDestruction: if (root.powerOn) { root.powerOn = false; Quickshell.execDetached(["python3", root.helper, "power", "off"]); }

    IpcHandler {
        target: "gamemode"
        function status(): string {
            return JSON.stringify({ active: root.active, reason: root.reason, forced: root.forced || "auto", wanted: root.wanted,
                enabled: Config.gameModeEnabled, power: Config.gameModePower, hold: Config.gameModeHold, held: Notifs.gameHeld,
                detected: root.verdict.reason, runAlive: root.runAlive, desktopPaused: Config.desktopPaused,
                profile: root.profile, sessions: root.sessions });
        }
        function force(mode: string): string {
            root.forced = mode === "on" ? "on" : (mode === "off" ? "off" : "");
            return root.forced || "auto";
        }
        function launched(id: string): void { root.launched(id); }
    }
}
