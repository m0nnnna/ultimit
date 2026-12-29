// node components/docklayout_test.js: docklayout.js grouping, overflow and pin dragging.
const fs = require("fs"), vm = require("vm"), assert = require("assert");
const src = fs.readFileSync(__dirname + "/docklayout.js", "utf8").replace(/^\.pragma library/m, "");
const ctx = vm.createContext({});
vm.runInContext(src + "\nthis.DL = { appKey, plan, dropIndex, aside };", ctx);
const DL = ctx.DL, J = x => JSON.parse(JSON.stringify(x));
let n = 0;
function t(name, fn) { try { fn(); } catch (e) { console.error("FAIL " + name); throw e; } n++; }

// "a a b*": one window per word, * = focused
const W = s => s.split(" ").filter(x => x).map(x => ({ key: x.replace("*", ""), focused: x.endsWith("*") }));
const P = (s, good, most, keep) => J(DL.plan(W(s), good, most, keep === undefined ? -1 : keep));
const cells = p => p.cells.map(c => c.wins);

t("application keys", () => {
    assert.strictEqual(DL.appKey("Foot", "x", "", ""), "app:foot");
    assert.strictEqual(DL.appKey("foot.desktop", "x", "", ""), "app:foot");
    assert.strictEqual(DL.appKey("footclient", "x", "", "foot"), "app:foot");
    assert.strictEqual(DL.appKey("org.quickshell", "a - MEMO", "ultimit-memo", ""), "own:ultimit-memo");
    assert.notStrictEqual(DL.appKey("org.quickshell", "DATA", "", ""), DL.appKey("org.quickshell", "CALC", "", ""));
    assert.strictEqual(DL.appKey("", "x", "", ""), "");
});
t("no windows", () => assert.deepStrictEqual(P("", 5, 9), { grouped: false, cells: [], over: [], lead: [] }));
t("room for all: one cell each, even of one app", () => {
    const p = P("a a b*", 3, 9);
    assert.strictEqual(p.grouped, false);
    assert.deepStrictEqual(cells(p), [[0], [1], [2]]);
});
t("tight: grouped by app, first window leads", () => {
    const p = P("a b a* c b", 4, 9);
    assert.deepStrictEqual(cells(p), [[0, 2], [1, 4], [3]]);
    assert.deepStrictEqual(p.lead, [0, 1, -1, 2, -1]);
    assert.deepStrictEqual(p.over, []);
});
t("windows without an app_id are never grouped", () => {
    assert.deepStrictEqual(J(DL.plan([{ key: "" }, { key: "" }, { key: "a" }], 1, 9, -1)).cells.length, 3);
});
t("overflow takes the last cells", () => {
    const p = P("a* b c d e", 2, 4);
    assert.deepStrictEqual(cells(p), [[0], [1], [2]]);
    assert.deepStrictEqual(p.over, [3, 4]);
});
t("exactly full needs no button", () => assert.deepStrictEqual(P("a b c d", 2, 4).over, []));
t("the focused window comes out of the overflow, in its own place", () => {
    const p = P("a b c d* e", 2, 4);
    assert.deepStrictEqual(cells(p), [[0], [1], [3]]);
    assert.deepStrictEqual(p.over, [2, 4]);
});
t("it stays there when an already visible one gets the focus", () => {
    assert.deepStrictEqual(cells(P("a* b c d e", 2, 4, 3)), [[0], [1], [3]]);
});
t("but never at the cost of the focused one", () => {
    const p = P("a b c* d e", 2, 4, 3);
    assert.deepStrictEqual(cells(p), [[0], [1], [2]]);
    assert.deepStrictEqual(p.over, [3, 4]);
});
t("very narrow: focused window and the button", () => {
    const p = P("a b c*", 0, 0);
    assert.deepStrictEqual(cells(p), [[2]]);
    assert.deepStrictEqual(p.over, [0, 1]);
});
t("every window is reachable and the focused one visible, up and down through 20", () => {
    for (const apps of [1, 3, 99]) for (let most = 0; most < 12; most++) for (let count = 0; count <= 20; count++)
        for (let f = -1; f < count; f++) for (let keep = -1; keep < count; keep += 3) {
            const wins = []; for (let i = 0; i < count; i++) wins.push({ key: "k" + i % apps, focused: i === f });
            const p = J(DL.plan(wins, Math.floor(most / 2), most, keep));
            const seen = [].concat(...p.cells.map(c => c.wins), p.over).sort((a, b) => a - b);
            assert.deepStrictEqual(seen, wins.map((_, i) => i));
            assert.ok(p.cells.length + (p.over.length ? 1 : 0) <= Math.max(2, most, count <= Math.floor(most / 2) ? count : 0));
            if (f >= 0) assert.ok(p.over.indexOf(f) < 0, "focused window hidden");
        }
});
t("dragging a pin", () => {
    assert.strictEqual(DL.dropIndex(2, 24, 50, 8), 2);
    assert.strictEqual(DL.dropIndex(2, 26, 50, 8), 3);
    assert.strictEqual(DL.dropIndex(2, -900, 50, 8), 0);
    assert.strictEqual(DL.dropIndex(2, 900, 50, 8), 7);
    assert.strictEqual(DL.dropIndex(2, 40, 0, 8), 2);
    assert.deepStrictEqual([0, 1, 2, 3, 4].map(i => DL.aside(i, 1, 3)), [0, 0, -1, -1, 0]);
    assert.deepStrictEqual([0, 1, 2, 3, 4].map(i => DL.aside(i, 3, 1)), [0, 1, 1, 0, 0]);
});
console.log("docklayout: " + n + " ok");
