pragma Singleton

// Countdown.qml - the one kitchen timer of the desktop. Shown in the pill of the bottom bar
// (components/Pill.qml) and set in its panel (flyout/PillFlyout.qml), from the launcher ("timer 10")
// or over IPC. Runs on the wall clock, so it is right after a suspend, and is kept in
// $XDG_RUNTIME_DIR, so a restarted shell picks it up again. Nothing ticks while no timer runs.
//   qs ipc call timer start MINUTES [fractions work] | add MINUTES | pause | stop | status
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property real endAt: 0         // ms since the epoch; 0 = not counting
    property real heldMs: 0        // what was left when it was paused
    property real totalMs: 0
    property bool ringing: false
    property real now: 0
    readonly property bool running: endAt > 0
    readonly property bool paused: heldMs > 0
    readonly property bool active: running || paused || ringing
    readonly property int leftSec: running ? Math.max(0, Math.ceil((endAt - now) / 1000)) : Math.ceil(heldMs / 1000)
    readonly property real frac: totalMs > 0 ? Math.max(0, Math.min(1, leftSec * 1000 / totalMs)) : 0
    readonly property string text: fmt(leftSec)
    readonly property string totalText: span(totalMs / 60000)

    readonly property string endText: clock(endAt)
    function clock(ms) { const d = new Date(ms); return ((d.getHours() % 12) || 12) + ":" + String(d.getMinutes()).padStart(2, "0") + (d.getHours() < 12 ? " AM" : " PM"); }
    function fmt(s) {
        const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, p = n => String(n).padStart(2, "0");
        return h > 0 ? h + ":" + p(m) + ":" + p(s % 60) : m + ":" + p(s % 60);
    }
    function span(min) {   // 90 -> "1 h 30 min"
        const s = Math.round(min * 60), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
        return [h ? h + " h" : "", m ? m + " min" : "", s % 60 ? s % 60 + " s" : ""].filter(x => x).join(" ");
    }

    function init() {}   // shell.qml: loads this at startup, for the IPC and a timer kept over a restart
    function start(min) {
        if (!(min > 0) || min > 24 * 60) return false;
        ringing = false; heldMs = 0;
        totalMs = min * 60000;
        now = Date.now(); endAt = now + totalMs;
        save();
        return true;
    }
    function add(min) {
        if (!running && !paused) return start(min);
        if (!(min > 0) || leftSec / 60 + min > 24 * 60) return false;
        if (paused) heldMs += min * 60000; else endAt += min * 60000;
        totalMs = Math.max(totalMs, leftSec * 1000);
        save();
        return true;
    }
    function togglePause() {
        if (running) { heldMs = Math.max(1, endAt - Date.now()); endAt = 0; }
        else if (paused) { now = Date.now(); endAt = now + heldMs; heldMs = 0; }
        save();
    }
    function stop() { endAt = 0; heldMs = 0; totalMs = 0; ringing = false; save(); }

    function check() {
        now = Date.now();
        if (!running || now < endAt) return;
        endAt = 0; ringing = true;
        save();
        // Critical: it also shows over a fullscreen window and while a game holds notifications back.
        Notifs.toast("Timer", "Your " + totalText + " timer is done.", "", 15000, 2, () => root.stop());
        beeps.left = 3; beeps.triggered();
    }

    SystemClock { precision: SystemClock.Seconds; enabled: root.running; onDateChanged: root.check() }
    Timer {
        id: beeps
        property int left: 0
        interval: 1500
        onTriggered: if (root.ringing && left > 0) { left--; UiSounds.play("notify", true); restart(); }
    }
    Timer { interval: 60000; running: root.ringing; onTriggered: root.stop() }   // nobody came

    // ---- kept over a shell restart ----
    function save() { store.setText(JSON.stringify({ endAt: endAt, heldMs: heldMs, totalMs: totalMs })); }
    FileView {
        id: store
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/ultimit-timer-" + (Quickshell.env("WAYLAND_DISPLAY") || "0").replace(/\//g, "_") + ".json"
        printErrors: false
        atomicWrites: true
        onLoaded: {
            if (root.active) return;
            try {
                const t = JSON.parse(text());
                root.now = Date.now();
                root.totalMs = Number(t.totalMs) || 0; root.heldMs = Number(t.heldMs) || 0; root.endAt = Number(t.endAt) || 0;
                root.check();
            } catch (e) {}
        }
    }

    IpcHandler {
        target: "timer"
        function start(minutes: real): string { return root.start(minutes) ? "ok" : "error: 0 to 1440 minutes"; }
        function add(minutes: real): string { return root.add(minutes) ? "ok" : "error: 0 to 1440 minutes"; }
        function pause(): string { root.togglePause(); return root.paused ? "paused" : root.running ? "running" : "off"; }
        function stop(): void { root.stop(); }
        function status(): string { return root.ringing ? "ringing" : root.active ? (root.paused ? "paused " : "running ") + root.text : "off"; }
    }
}
