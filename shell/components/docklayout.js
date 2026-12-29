.pragma library
// docklayout.js - how the bottom bar (Dock.qml) shows the windows that belong to no pin, by the room
// there is. Pure functions (no Qt), unit-tested by docklayout_test.js under node.
//   plenty of room   one cell per window
//   tight            one cell per application
//   tighter still    the last cells go behind the overflow button; the focused window keeps its cell

// What groups a window with others: its application. "" = nothing known, so it stays on its own.
// Ultimit's own windows share one app_id: they go by their icon name (Icons.windowIcon), else the title.
function appKey(appId, title, ownIcon, desktopId) {
    var a = String(appId || "").trim().toLowerCase().replace(/\.desktop$/, "");
    if (a === "") return "";
    if (a === "org.quickshell") return "own:" + (ownIcon || title || "");
    return "app:" + String(desktopId || a).toLowerCase();
}

// wins  [{ key, focused }] in map order
// good  cells that fit at a comfortable width: more windows than this are grouped by application
// most  cells that fit at the narrowest width, the overflow button included
// keep  index of the window that was last brought out of the overflow (-1 = none). It keeps its cell
//       until another one needs it, so icons do not come and go with every focus change.
// -> { grouped, cells: [{ key, wins: [index...] }], over: [index...], lead: [cell index or -1 per window] }
//    `cells` are the ones shown, `lead` marks the first window of each: that one draws the cell.
function plan(wins, good, most, keep) {
    var n = wins.length, cells = [], i, c;
    var grouped = n > Math.max(0, good);
    var at = {};
    for (i = 0; i < n; i++) {
        var k = wins[i].key;
        if (grouped && k !== "" && at[k] !== undefined) { cells[at[k]].wins.push(i); continue; }
        if (grouped && k !== "") at[k] = cells.length;
        cells.push({ key: k, wins: [i] });
    }
    var over = [];
    var room = Math.max(2, most);      // never less than the focused window and the button
    if (cells.length > room) {
        var must = -1, kept = -1;
        for (c = 0; c < cells.length; c++) {
            for (i = 0; i < cells[c].wins.length; i++) {
                if (wins[cells[c].wins[i]].focused) must = c;
                if (cells[c].wins[i] === keep) kept = c;
            }
        }
        var first = room - 1;          // these fit beside the button
        var extra = must >= first ? must : kept >= first ? kept : -1;
        var shown = [];
        for (c = 0; c < cells.length; c++) {
            if (c === extra || c < (extra >= 0 ? first - 1 : first)) shown.push(cells[c]);
            else over = over.concat(cells[c].wins);
        }
        // the focused window is the one that would have to make place for the kept one
        if (must >= 0 && must === first - 1 && extra === kept && kept >= 0) {
            shown = []; over = [];
            for (c = 0; c < cells.length; c++) {
                if (c < first) shown.push(cells[c]); else over = over.concat(cells[c].wins);
            }
        }
        cells = shown;
    }
    var lead = [];
    for (i = 0; i < n; i++) lead.push(-1);
    for (c = 0; c < cells.length; c++) lead[cells[c].wins[0]] = c;
    over.sort(function (a, b) { return a - b; });
    return { grouped: grouped, cells: cells, over: over, lead: lead };
}

// Where a dragged pin lands: it was at `from`, moved by `dx` over slots of `slot` px, `n` pins.
function dropIndex(from, dx, slot, n) {
    if (!(slot > 0)) return from;
    return Math.max(0, Math.min(n - 1, from + Math.round(dx / slot)));
}
// How far pin `i` steps aside (in slots: -1, 0, 1) while the one at `from` would land at `to`.
function aside(i, from, to) {
    if (from < 0 || i === from) return 0;
    if (i > from && i <= to) return -1;
    if (i < from && i >= to) return 1;
    return 0;
}
