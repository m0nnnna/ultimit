pragma Singleton

// AppUsage.qml - how often each app is started from the launcher or a pin, for the launcher's
// "Frequent" list. Only a count per desktop id, halved every two weeks so old habits fade, kept in
// ~/.local/state/ultimit/app-usage.json (ULTIMIT_STATE_DIR moves it). Nothing runs in between.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string dir: Quickshell.env("ULTIMIT_STATE_DIR")
        || (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/ultimit"
    readonly property real halfLife: 14 * 24 * 3600 * 1000   // ms
    readonly property int keep: 60

    property var counts: ({})   // desktop id -> { n: count as of t, t: ms since the epoch }

    function init() {}   // shell.qml: makes the folder and reads the counts at startup
    function weight(c, now) { return c.n * Math.pow(2, -Math.max(0, now - c.t) / halfLife); }
    function ranked(now) { return Object.keys(counts).sort((a, b) => weight(counts[b], now) - weight(counts[a], now)); }

    function note(id) {
        if (!id) return;
        const now = Date.now(), old = counts[id];
        const c = Object.assign({}, counts);
        c[id] = { n: (old ? weight(old, now) : 0) + 1, t: now };
        counts = c;
        const ids = ranked(now);
        if (ids.length > keep) {
            const less = {};
            for (const k of ids.slice(0, keep)) less[k] = c[k];
            counts = less;
        }
        store.setText(JSON.stringify(counts));
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", dir]);
        try {
            const o = JSON.parse(store.text() || "{}"), out = {};
            for (const k in o) if (o[k] && o[k].n > 0 && o[k].t > 0) out[k] = { n: Number(o[k].n), t: Number(o[k].t) };
            counts = out;
        } catch (e) {}   // damaged: start over
    }
    FileView {
        id: store
        path: root.dir + "/app-usage.json"
        blockLoading: true   // small, and wanted before the first launcher opens
        printErrors: false
        atomicWrites: true
    }
}
