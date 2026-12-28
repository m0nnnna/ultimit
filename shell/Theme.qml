pragma Singleton

// Theme.qml - design tokens for every Ultimit skin.
// Mirrors the :root / [data-skin] blocks in docs/design/mockup.html.
// Components never hardcode colors or fonts; they read them from here.
// Switch skins at runtime with `Theme.skin = "amber"`, or start the shell with
// ULTIMIT_SKIN=silver in the environment.

import QtQuick
import Quickshell

Singleton {
    id: root

    // One of: "mine", "amber", "silver", "verdant", "sakura", "paper", "void", "frostbite", "blizzard", "vista",
    // "obsidian", "ember", "amethyst", "solaris"
    property string skin: {
        const e = Quickshell.env("ULTIMIT_SKIN");
        return (e && e in root.skins) ? e : "mine";
    }

    // Raw per-skin token table. Colors are CSS-like strings; alpha colors are
    // [r, g, b, a] with r/g/b in 0..255. "shard", "edge", "shade", "hexc" are
    // "r,g,b" strings for the wallpaper canvas, which composes its own alphas.
    readonly property var skins: ({
        mine: {
            bg1: "#050607", bg2: "#1c2026",
            panel: [13, 15, 18, 0.82], panel2: [255, 255, 255, .05], rail: [7, 8, 10, 0.88],
            fg: "#eef1f4", dim: "#8d949e",
            line: [235, 240, 245, .16], lineStrong: [235, 240, 245, .48],
            accent: "#d4ebff", onAccent: "#07090b",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "246,248,251", edge: "255,255,255", shade: "0,0,0", hexc: "255,255,255",
            light: false
        },
        amber: {
            bg1: "#b84d05", bg2: "#f8cf96",
            panel: [34, 17, 5, 0.82], panel2: [255, 220, 180, .07], rail: [28, 13, 3, 0.88],
            fg: "#fff4e6", dim: "#dcb48c",
            line: [255, 226, 196, .2], lineStrong: [255, 226, 196, .55],
            accent: "#ffb04a", onAccent: "#2a1404",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "255,250,242", edge: "255,255,255", shade: "120,50,0", hexc: "255,240,220",
            light: false
        },
        silver: {
            bg1: "#f6f7f9", bg2: "#aeb5bf",
            panel: [248, 249, 251, 0.84], panel2: [20, 30, 45, .05], rail: [232, 235, 239, 0.90],
            fg: "#14171b", dim: "#5a626d",
            line: [20, 24, 30, .16], lineStrong: [20, 24, 30, .5],
            accent: "#2c5b88", onAccent: "#ffffff",
            ok: "#1f8a52", warn: "#a66b00", bad: "#c0392b",
            shard: "255,255,255", edge: "70,82,98", shade: "60,72,90", hexc: "40,50,65",
            light: true
        },
        verdant: {
            bg1: "#062a0c", bg2: "#79d24f",
            panel: [5, 20, 8, 0.82], panel2: [200, 255, 180, .06], rail: [3, 14, 5, 0.88],
            fg: "#effbe9", dim: "#a3cc95",
            line: [220, 255, 205, .18], lineStrong: [220, 255, 205, .5],
            accent: "#b9ff8c", onAccent: "#082008",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "242,255,236", edge: "255,255,255", shade: "0,40,0", hexc: "230,255,220",
            light: false
        },
        sakura: {
            bg1: "#14040d", bg2: "#8c2a5c",
            panel: [30, 9, 21, 0.82], panel2: [255, 190, 220, .06], rail: [21, 6, 14, 0.88],
            fg: "#fff0f6", dim: "#d29bb6",
            line: [255, 205, 228, .18], lineStrong: [255, 205, 228, .5],
            accent: "#ff5fa2", onAccent: "#2a0715",
            ok: "#9be8c0", warn: "#ffd9a0", bad: "#ff9a6b",
            shard: "255,232,242", edge: "255,205,228", shade: "92,10,52", hexc: "255,214,232",
            light: false
        },
        paper: {
            bg1: "#fbf8f1", bg2: "#d6cdb6",
            panel: [251, 248, 241, 0.84], panel2: [60, 45, 20, .05], rail: [238, 233, 220, 0.90],
            fg: "#1e1b15", dim: "#675f4e",
            line: [40, 32, 16, .16], lineStrong: [40, 32, 16, .5],
            accent: "#0e7c70", onAccent: "#ffffff",
            ok: "#2f7d32", warn: "#9a6200", bad: "#b3261e",
            shard: "255,253,247", edge: "96,80,52", shade: "110,92,58", hexc: "70,58,36",
            light: true
        },
        frostbite: {
            bg1: "#040913", bg2: "#14304c",
            panel: [9, 20, 36, 0.82], panel2: [190, 225, 255, .06], rail: [5, 12, 24, 0.88],
            fg: "#eaf4ff", dim: "#8aa5c0",
            line: [190, 225, 255, .18], lineStrong: [190, 225, 255, .55],
            accent: "#7fe0ff", onAccent: "#04101c",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "225,242,255", edge: "190,225,255", shade: "0,20,50", hexc: "170,220,255",
            light: false, snow: "240,248,255"
        },
        blizzard: {
            bg1: "#f4f9fe", bg2: "#b7cde3",
            panel: [250, 253, 255, 0.84], panel2: [30, 70, 120, .05], rail: [236, 244, 251, 0.90],
            fg: "#10202f", dim: "#54687d",
            line: [30, 70, 110, .16], lineStrong: [30, 70, 110, .5],
            accent: "#1f6aa8", onAccent: "#ffffff",
            ok: "#1f8a52", warn: "#a66b00", bad: "#c0392b",
            shard: "255,255,255", edge: "60,100,145", shade: "70,110,155", hexc: "40,80,120",
            light: true, snow: "120,168,215"
        },
        // Ultimit Vista: not just a palette. `style: "vista"` turns on the glass-and-light
        // treatment (components/Vista*.qml): aurora wallpaper, glossy hex orb, glass rail and bar
        // with a specular split, glow tiles, desktop gadgets, reflective wordmark.
        // aurora = the three ribbon colours of the wallpaper (r,g,b).
        vista: {
            bg1: "#01040a", bg2: "#08243f",
            panel: [6, 18, 32, 0.58], panel2: [170, 225, 255, .08], rail: [3, 9, 17, 0.64],
            fg: "#f3f9ff", dim: "#9fb8cd",
            line: [190, 232, 255, .22], lineStrong: [205, 240, 255, .58],
            accent: "#4fd4ff", onAccent: "#021019",
            ok: "#7cf0a8", warn: "#ffd27a", bad: "#ff7a7a",
            shard: "205,242,255", edge: "225,247,255", shade: "0,16,34", hexc: "150,220,255",
            light: false, style: "vista",
            aurora: ["40,235,190", "45,140,255", "140,95,255"]
        },
        void: {
            bg1: "#000000", bg2: "#06080e",
            panel: [0, 0, 0, 0.84], panel2: [255, 255, 255, .04], rail: [0, 0, 0, 0.90],
            fg: "#e8ecf2", dim: "#7c8596",
            line: [160, 185, 225, .14], lineStrong: [160, 185, 225, .42],
            accent: "#4f9dff", onAccent: "#00101f",
            ok: "#5fe0b0", warn: "#ffcf70", bad: "#ff6b7a",
            shard: "150,185,255", edge: "120,160,255", shade: "0,0,0", hexc: "110,150,230",
            light: false
        },
        obsidian: {
            bg1: "#060708", bg2: "#23292b",
            panel: [12, 15, 16, 0.82], panel2: [215, 240, 235, .05], rail: [6, 8, 9, 0.88],
            fg: "#edf1f0", dim: "#8b9795",
            line: [205, 230, 225, .15], lineStrong: [205, 230, 225, .46],
            accent: "#8fd6c8", onAccent: "#06110f",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "214,234,230", edge: "214,240,234", shade: "0,0,0", hexc: "180,220,212",
            light: false
        },
        // The accent is red-ish, so "bad" is a rose: close / error must not read as the accent.
        ember: {
            bg1: "#0c0605", bg2: "#5a1d0e",
            panel: [24, 11, 8, 0.82], panel2: [255, 200, 180, .06], rail: [16, 7, 5, 0.88],
            fg: "#fff1ea", dim: "#cc9c8a",
            line: [255, 212, 196, .18], lineStrong: [255, 212, 196, .5],
            accent: "#ff7847", onAccent: "#210a04",
            ok: "#9be8c0", warn: "#ffd98f", bad: "#ff5c7a",
            shard: "255,226,212", edge: "255,212,196", shade: "70,14,0", hexc: "255,190,165",
            light: false
        },
        amethyst: {
            bg1: "#0b0616", bg2: "#43286e",
            panel: [19, 12, 34, 0.82], panel2: [220, 200, 255, .06], rail: [12, 7, 23, 0.88],
            fg: "#f5f0ff", dim: "#ab9cc8",
            line: [222, 206, 255, .18], lineStrong: [222, 206, 255, .5],
            accent: "#b794ff", onAccent: "#140829",
            ok: "#8fe3b0", warn: "#ffd98f", bad: "#ff8a8a",
            shard: "236,226,255", edge: "222,206,255", shade: "30,8,70", hexc: "210,190,255",
            light: false
        },
        solaris: {
            bg1: "#fffaf0", bg2: "#f0c468",
            panel: [255, 251, 240, 0.84], panel2: [80, 55, 10, .05], rail: [247, 238, 216, 0.90],
            fg: "#241a08", dim: "#5f4c2a",
            line: [70, 48, 10, .16], lineStrong: [70, 48, 10, .5],
            accent: "#8f5600", onAccent: "#ffffff",
            ok: "#2f7d32", warn: "#a64b00", bad: "#b3261e",
            shard: "255,253,244", edge: "120,84,20", shade: "140,100,30", hexc: "100,68,12",
            light: true
        }
    })

    // "panel" is the frosted glass every app window, menu, flyout and the window chrome are
    // filled with; "rail" is the rail and ticker. The compositor blurs what is behind them
    // (Aero-strength); the tint over that blur is strong enough that text never competes with
    // the wallpaper. Only Ultimit Vista stays properly glassy.
    readonly property var cur: skins[skin]

    // Your own accent (Settings > Appearance, "accent" in shell.json), "" = the skin's own.
    // It replaces the accent on every skin: focus frames, selections, toggles, the cursor.
    // The text on it turns dark or light by its brightness, and "bad" moves to orange when
    // the accent is red-ish so close/error never reads as the accent. Same rules as
    // accented() in theme/gtk/build-gtk.py, which colours GTK, Discord and the cursor.
    property string accentOverride: ""
    readonly property var accentPresets: [
        { n: "Pink", c: "#ff3d7f" }, { n: "Vermilion", c: "#ff5a36" }, { n: "Gold", c: "#ffc23d" },
        { n: "Acid", c: "#c6ff3d" }, { n: "Mint", c: "#3dffb0" }, { n: "Cyan", c: "#3dd8ff" },
        { n: "Blue", c: "#4d7cff" }, { n: "Violet", c: "#a66bff" }
    ]
    function validAccent(a) { return typeof a === "string" && /^#[0-9a-fA-F]{6}$/.test(a); }
    readonly property var eff: _accented(cur, accentOverride)
    function _accented(s, a) {
        if (!validAccent(a)) return { accent: s.accent, onAccent: s.onAccent, bad: s.bad };
        const ch = i => parseInt(a.substr(i, 2), 16) / 255;
        const lin = c => c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
        const lum = 0.2126 * lin(ch(1)) + 0.7152 * lin(ch(3)) + 0.0722 * lin(ch(5));
        const q = Qt.color(a), h = q.hsvHue;
        const reddish = h >= 0 && (h <= 20 / 360 || h >= 330 / 360) && q.hsvSaturation >= 0.4;
        return {
            accent: a.toLowerCase(),
            onAccent: lum > 0.18 ? "#08090b" : "#ffffff",
            bad: reddish ? (s.light ? "#b35400" : "#ff9a52") : s.bad
        };
    }

    // Without the blur (the Light effects level) translucent panels would show raw text through, so
    // they go all but opaque.
    function _solid(a) { return Config.fxBlur ? a : [a[0], a[1], a[2], Math.max(a[3], 0.97)]; }

    // Settings from shell.json for the apps that run as their own process (MEMO, CLAUDE...).
    function load(o) {
        if (!Quickshell.env("ULTIMIT_SKIN") && o.skin in skins) skin = o.skin;
        Config.effects = Config.effectsLevels.indexOf(o.effects) >= 0 ? o.effects : "auto";
        accentOverride = validAccent(o.accent) ? o.accent.toLowerCase() : "";
        if (!Quickshell.env("ULTIMIT_FONTSET") && o.fontSet in fontSets) fontSet = o.fontSet;
    }

    // Day/night skin switching (Settings > Appearance, "skinAuto" in shell.json). The schedule
    // runs in the main shell (Persist.qml); this is only the data and its validation.
    property var skinAuto: defaultAuto
    readonly property var defaultAuto: ({ enabled: false, day: "paper", night: "mine", dayStart: "07:00", nightStart: "19:00" })
    function validTime(t) { return typeof t === "string" && /^([01]\d|2[0-3]):[0-5]\d$/.test(t); }
    function cleanAuto(o) {
        const d = defaultAuto, a = (o && typeof o === "object") ? o : {};
        return {
            enabled: a.enabled === true,
            day: a.day in skins ? a.day : d.day,
            night: a.night in skins ? a.night : d.night,
            dayStart: validTime(a.dayStart) ? a.dayStart : d.dayStart,
            nightStart: validTime(a.nightStart) ? a.nightStart : d.nightStart
        };
    }
    // The skin the schedule asks for at `now` ("day" from dayStart up to nightStart, wrapping midnight).
    function autoSkin(a, now) {
        const m = t => parseInt(t.substr(0, 2), 10) * 60 + parseInt(t.substr(3, 2), 10);
        const n = now.getHours() * 60 + now.getMinutes(), d = m(a.dayStart), k = m(a.nightStart);
        const day = d <= k ? (n >= d && n < k) : (n >= d || n < k);
        return day ? a.day : a.night;
    }

    function _rgba(a) { return Qt.rgba(a[0] / 255, a[1] / 255, a[2] / 255, a[3]); }

    // ---- colors ----
    property color bg1: cur.bg1
    property color bg2: cur.bg2
    property color panel: _rgba(_solid(cur.panel))
    property color panel2: _rgba(cur.panel2)
    // For full reading surfaces (the shortcut sheet): the panel colour, all but opaque.
    readonly property color panelSolid: Qt.rgba(panel.r, panel.g, panel.b, 0.96)
    property color rail: _rgba(_solid(cur.rail))
    property color fg: cur.fg
    property color dim: cur.dim
    property color line: _rgba(cur.line)
    property color lineStrong: _rgba(cur.lineStrong)
    property color accent: eff.accent
    property color onAccent: eff.onAccent
    property color ok: cur.ok
    property color warn: cur.warn
    property color bad: eff.bad

    // Skin change crossfade: the base colour tokens glide to the new skin over motion.skin instead
    // of snapping, and everything derived from them (hover, press, selection...) follows. The
    // Behaviors stay off until startup is done (so the loaded skin does not fade in from the
    // default) and cost nothing while the skin is not changing.
    property bool fadeSkin: false
    Timer { interval: 2500; running: true; onTriggered: root.fadeSkin = true }
    Behavior on bg1 { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on bg2 { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on panel { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on panel2 { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on rail { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on fg { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on dim { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on line { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on lineStrong { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on accent { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    // (no Behavior on onAccent: a property named on<Capital> crashes the QML engine's Behavior)
    Behavior on ok { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on warn { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }
    Behavior on bad { enabled: root.fadeSkin; ColorAnimation { duration: Config.dur(root.motion.skin); easing.type: root.easeSlow } }

    // ---- wallpaper palette (see components/Wallpaper.qml) ----
    readonly property string shard: cur.shard
    readonly property string edge: cur.edge
    readonly property string shade: cur.shade
    readonly property string hexc: cur.hexc
    readonly property bool light: cur.light
    // Falling snow on the wallpaper (components/SnowLayer.qml): the flakes' "r,g,b", "" = none.
    readonly property string snow: cur.snow ?? ""

    // ---- Ultimit Vista (style: "vista") ----
    // Components check `Theme.vista` and swap in the glass treatment; every other skin is untouched.
    readonly property bool vista: (cur.style ?? "") === "vista"
    readonly property var aurora: (cur.aurora ?? ["40,235,190", "45,140,255", "140,95,255"]).map(s => { const c = _csv(s); return Qt.rgba(c[0] / 255, c[1] / 255, c[2] / 255, 1); })
    // Specular gloss of glass surfaces: the upper "lit" half and the darker lower half.
    readonly property color glossHi: Qt.rgba(1, 1, 1, 0.16)
    readonly property color glossLo: Qt.rgba(1, 1, 1, 0.045)
    readonly property color glassRim: Qt.rgba(1, 1, 1, 0.22)    // inner light border
    readonly property color glassEdge: Qt.rgba(0, 0, 0, 0.55)   // outer dark border

    // ---- fonts (installed system-wide via fontconfig) ----
    // The family triple comes from the chosen font set (Settings > Appearance, "fontSet" in
    // shell.json, ULTIMIT_FONTSET for one run). Keys are quoted so the skin scanners
    // (install-cursors.sh, build-cursors.py) do not mistake them for skins.
    property string fontSet: {
        const e = Quickshell.env("ULTIMIT_FONTSET");
        return (e && e in root.fontSets) ? e : "neo";
    }
    readonly property var fontSets: ({
        "hud":   { n: "HUD",   display: "Michroma",      scale: 1.0,  track: 1.0, trackAdd: 0,   ui: "Chakra Petch", mono: "Share Tech Mono" },
        "neo":   { n: "Neo",   display: "Oxanium",       scale: 1.15, track: 1.2, trackAdd: 0.6, ui: "Saira",        mono: "JetBrains Mono" },
        "clean": { n: "Clean", display: "Space Grotesk", scale: 1.1,  track: 1.0, trackAdd: 0.4, ui: "Inter",        mono: "JetBrains Mono" }
    })
    readonly property string display: fontSets[fontSet].display
    // Michroma is very wide; the call sites of Theme.display were sized for it. ds() scales a
    // display pixel size and dt() a display letter spacing per set, so Oxanium / Space Grotesk
    // keep the HUD weight instead of looking small or cramped (hud: both unchanged).
    readonly property real displayScale: fontSets[fontSet].scale
    readonly property real displayTracking: fontSets[fontSet].track
    readonly property real displayTrackingAdd: fontSets[fontSet].trackAdd
    function ds(px) { return Math.round(px * displayScale); }
    function dt(sp) { return sp * displayTracking + (sp > 0 ? displayTrackingAdd : 0); }
    readonly property string ui: fontSets[fontSet].ui
    readonly property string mono: fontSets[fontSet].mono

    // Window-chrome colors for the compositor ("ultimitctl skin ..."), as
    // #rrggbbaa: panel fg dim line lineStrong accent bad hl.
    // The 8th is the top highlight (hl).
    readonly property var chromeArgs: [_solid(cur.panel), cur.fg, cur.dim, cur.line, cur.lineStrong, eff.accent, eff.bad, hlHex].map(_hex)
    function _hex(v) {
        if (typeof v === "string") return v;
        return "#" + [v[0], v[1], v[2], Math.round(v[3] * 255)].map(n => n.toString(16).padStart(2, "0")).join("");
    }


    // ---- polish tokens (docs/design/polish.md) ----
    // Surface fills: field = L2 inset (inputs, tiles), hover/press = fg tints, selection = accent
    // tint, divider = the one hairline between list rows, scrim = what dims the screen behind
    // a modal. hl = the 1px top highlight of every L1 surface (skin edge colour; dark skins .14,
    // light skins .55).
    function _csv(s) { const p = s.split(","); return [parseInt(p[0]), parseInt(p[1]), parseInt(p[2])]; }
    function _fgA(a) { const c = fg; return Qt.rgba(c.r, c.g, c.b, a); }
    readonly property color field: cur.light ? Qt.rgba(0.08, 0.1, 0.14, 0.05) : Qt.rgba(0, 0, 0, 0.20)
    readonly property color hover: _fgA(0.06)
    readonly property color press: _fgA(0.10)
    readonly property color selection: Qt.rgba(accent.r, accent.g, accent.b, 0.18)
    readonly property color divider: _fgA(0.08)
    readonly property color scrim: { const c = _csv(cur.shade); return Qt.rgba(c[0] / 255, c[1] / 255, c[2] / 255, 0.55); }
    readonly property real hlAlpha: cur.light ? 0.55 : 0.14
    readonly property color hl: { if (light) return Qt.rgba(1, 1, 1, hlAlpha); const c = _csv(cur.edge); return Qt.rgba(c[0] / 255, c[1] / 255, c[2] / 255, hlAlpha); }
    // Window-chrome highlight for the compositor, #rrggbbaa.
    readonly property string hlHex: light ? _hex([255, 255, 255, hlAlpha]) : _hex([_csv(cur.edge)[0], _csv(cur.edge)[1], _csv(cur.edge)[2], hlAlpha])

    // Smoked crystal (components/Island.qml): the rail tint, lit at the top and darker at the bottom;
    // lineMid = the edge of the strongest island, glint = the light caught on a cut corner.
    function _mix(c, rgb, t) { return Qt.rgba(c.r + (rgb[0] / 255 - c.r) * t, c.g + (rgb[1] / 255 - c.g) * t, c.b + (rgb[2] / 255 - c.b) * t, c.a); }
    readonly property color railHi: light ? _mix(rail, [255, 255, 255], 0.35) : _mix(rail, _csv(cur.edge), 0.07)
    readonly property color railLo: _mix(rail, [0, 0, 0], light ? 0.05 : 0.30)
    readonly property color lineMid: Qt.rgba(lineStrong.r, lineStrong.g, lineStrong.b, lineStrong.a * 0.6)
    readonly property color glint: { const c = light ? [255, 255, 255] : _csv(cur.edge); return Qt.rgba(c[0] / 255, c[1] / 255, c[2] / 255, light ? 0.95 : 0.50); }

    // The same colour fully transparent, so a hover fade does not pass through grey.
    function clear(c) { return Qt.rgba(c.r, c.g, c.b, 0); }

    // Type scale: label = uppercase tracked mono, body = everything readable, title = card
    // titles, head = page headings, hero = clocks and wordmarks (display font, so it scales).
    readonly property var type: ({ label: 12, body: 14, title: 17, head: 24, hero: ds(64) })
    // Icon sizes: tray and rail use md, launcher rows lg.
    readonly property var icon: ({ sm: 16, md: 20, lg: 24, xl: 32 })
    // Motion: durations in ms (wrap in Config.dur() so reduced motion is honoured) and easings.
    // ambient = deliberately long (breathing pulses, lock dim, skin crossfade); still via Config.dur.
    // panel = panels and flyouts showing (ShowBehavior.qml), dock = the dock's lift and plates.
    readonly property var motion: ({ fast: 100, dock: 140, base: 180, panel: 200, slow: 280, skin: 400, ambient: 900 })
    readonly property int easeFast: Easing.OutCubic
    readonly property int easeBase: Easing.OutCubic
    readonly property int easeSlow: Easing.OutQuint
    readonly property int easeIn: Easing.InCubic     // leaving: gets out of the way
    // Panel open recipe: fade + scale from showScale to 1 (+ showOffset px from an anchored edge).
    readonly property real showScale: 0.96
    readonly property real showOffset: 8
    // Press feedback: icon buttons / large surfaces and cards.
    readonly property real pressScale: 0.94
    readonly property real pressScaleLarge: 0.98
    // Elevation: drop shadows (blur radius px, y offset px, colour).
    readonly property var elev1: ({ blur: 16, y: 2, color: Qt.rgba(0, 0, 0, 0.30) })
    readonly property var elev2: ({ blur: 32, y: 8, color: Qt.rgba(0, 0, 0, 0.45) })

    // ---- spacing and type scale ----
    // Components read these instead of bare numbers: space(n) is n steps of a 4 px grid
    // (space(2) = 8), size.* the pixel sizes of text. Changing numbers (clocks, rates, counters)
    // use tabular digits, `font.features: Theme.tnum`, so they don't jitter as the digits change.
    function space(n) { return n * 4; }
    // Old names, kept for existing users and mapped onto the scale (nothing under 12).
    readonly property var size: ({ xs: 12, sm: 12, md: 12, lg: 14, xl: 26 })
    readonly property var tnum: ({ "tnum": 1 })

    // Display name used in captions, e.g. "MINE"
    readonly property string skinLabel: skin.toUpperCase()
}
