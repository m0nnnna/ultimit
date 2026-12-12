// Keys: your own shortcuts that run a command. Writes the [keys] section of
// ~/.config/ultimit/compositor.ini (format in compositor/src/config.c; the rest of the file is kept,
// see SetSys.iniSection) and runs `ultimitctl reload`. Afterwards it reads `ultimitctl keys` back to
// show which shortcuts the compositor took and which built-in shortcut each one replaces.
import QtQuick
import QtQuick.Layouts
import "../.."
import "../accessory"

Page {
    id: pg
    title: "Keys"
    subtitle: "Your own shortcuts: a key combination that runs a command. They show up in the Super+/ cheat sheet under Custom. " +
              "A shortcut here wins over a built-in one on the same keys, and none of them work on the lock screen."

    readonly property int maxKeys: 64                     // UL_CUSTOM_KEYS_MAX
    property var rows: []                                 // [{ combo, name, cmd }]
    property bool loaded: false
    property var status: []                               // per row, from `ultimitctl keys` after a reload
    property int recording: -1                            // row whose keys are being recorded
    property int rev: 0                                   // bumped on in-place edits (rows itself isn't reassigned)

    // same rules as config.c parse_custom_key: "[Name] " only when followed by a non-space, then "exec:"
    function parseVal(v) {
        let name = "";
        if (v[0] === "[" && v.length > 1 && !/\s/.test(v[1])) {
            const e = v.indexOf("]");
            if (e > 0) { name = v.slice(1, e).trim(); v = v.slice(e + 1).trim(); }
        }
        if (v.startsWith("exec:")) v = v.slice(5).trim();
        return { name: name, cmd: v };
    }
    function applyIni(text) {
        const out = [];
        let sec = "";
        for (let line of text.split("\n")) {
            line = line.trim();
            if (line === "" || line[0] === "#" || line[0] === ";") continue;
            if (line[0] === "[") { sec = line.slice(1, line.indexOf("]")); continue; }
            const i = line.indexOf("="); if (i < 0 || sec !== "keys") continue;
            const p = parseVal(line.slice(i + 1).trim());
            out.push({ combo: line.slice(0, i).trim(), name: p.name, cmd: p.cmd });
        }
        rows = out;
    }
    function lineFor(r) {
        const name = r.name.trim().replace(/[\[\]]/g, "");
        return r.combo.trim() + " = " + (name !== "" ? "[" + name + "] " : "") + r.cmd.trim();
    }
    function complete(r) { return r.combo.trim() !== "" && r.cmd.trim() !== ""; }
    function iniText(old) {
        const t = old.trim() === "" ? "# Written by Ultimit Settings. Re-read with: ultimitctl reload\n" : old;
        return SetSys.iniSection(t, "keys", rows.filter(complete).map(lineFor));
    }
    function changed() { if (loaded) save.restart(); }
    function setField(i, f, v) { if (rows[i][f] !== v) { rows[i][f] = v; rev++; changed(); } }   // in place: keeps focus
    function add() {
        if (rows.length >= maxKeys) return;
        rows = rows.concat([{ combo: "", name: "", cmd: "" }]);
        status = status.concat([null]);
    }
    function remove(i) {
        const a = rows.slice(); a.splice(i, 1); rows = a;
        const s = status.slice(); s.splice(i, 1); status = s;
        if (recording === i) recording = -1;
        changed();
    }

    // Match the compositor's Custom rows (file order, bad lines skipped) back to ours by command.
    function applyKeys(text) {
        let list = [];
        try { list = JSON.parse(text).bindings || []; } catch (e) { list = []; }
        const builtin = {};
        for (const b of list) if (!b.custom && !b.gesture) builtin[b.keys.toLowerCase()] = b.description;
        const custom = list.filter(b => b.custom);
        let at = 0;
        status = rows.map(r => {
            if (!complete(r)) return null;
            for (let j = at; j < custom.length; j++) {
                if (custom[j].command !== r.cmd.trim()) continue;
                at = j + 1;
                return { ok: true, keys: custom[j].keys, replaces: builtin[custom[j].keys.toLowerCase()] || "" };
            }
            return { ok: false };
        });
    }

    // Qt key event -> the names config.c reads (xkb keysym names, any case)
    readonly property var keyNames: ({
        [Qt.Key_Return]: "Return", [Qt.Key_Enter]: "KP_Enter", [Qt.Key_Tab]: "Tab", [Qt.Key_Backtab]: "Tab",
        [Qt.Key_Space]: "space", [Qt.Key_Backspace]: "BackSpace", [Qt.Key_Delete]: "Delete",
        [Qt.Key_Insert]: "Insert", [Qt.Key_Home]: "Home", [Qt.Key_End]: "End",
        [Qt.Key_PageUp]: "Prior", [Qt.Key_PageDown]: "Next", [Qt.Key_Left]: "Left", [Qt.Key_Right]: "Right",
        [Qt.Key_Up]: "Up", [Qt.Key_Down]: "Down", [Qt.Key_Print]: "Print", [Qt.Key_Pause]: "Pause",
        [Qt.Key_ScrollLock]: "Scroll_Lock", [Qt.Key_Menu]: "Menu",
        [Qt.Key_VolumeUp]: "XF86AudioRaiseVolume", [Qt.Key_VolumeDown]: "XF86AudioLowerVolume",
        [Qt.Key_VolumeMute]: "XF86AudioMute", [Qt.Key_MicMute]: "XF86AudioMicMute",
        [Qt.Key_MediaPlay]: "XF86AudioPlay", [Qt.Key_MediaTogglePlayPause]: "XF86AudioPlay",
        [Qt.Key_MediaPause]: "XF86AudioPause", [Qt.Key_MediaStop]: "XF86AudioStop",
        [Qt.Key_MediaNext]: "XF86AudioNext", [Qt.Key_MediaPrevious]: "XF86AudioPrev",
        [Qt.Key_Calculator]: "XF86Calculator", [Qt.Key_HomePage]: "XF86HomePage", [Qt.Key_Search]: "XF86Search",
        [Qt.Key_Minus]: "minus", [Qt.Key_Equal]: "equal", [Qt.Key_Comma]: "comma", [Qt.Key_Period]: "period",
        [Qt.Key_Slash]: "slash", [Qt.Key_Backslash]: "backslash", [Qt.Key_Semicolon]: "semicolon",
        [Qt.Key_Apostrophe]: "apostrophe", [Qt.Key_BracketLeft]: "bracketleft",
        [Qt.Key_BracketRight]: "bracketright", [Qt.Key_QuoteLeft]: "grave"
    })
    readonly property var modKeys: [Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_AltGr, Qt.Key_Meta,
                                    Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Hyper_L, Qt.Key_Hyper_R]
    function comboOf(ev) {
        if (modKeys.indexOf(ev.key) >= 0) return "";
        let key = keyNames[ev.key];
        if (key === undefined) {
            if (ev.key >= Qt.Key_F1 && ev.key <= Qt.Key_F35) key = "F" + (ev.key - Qt.Key_F1 + 1);
            else if (ev.key >= Qt.Key_A && ev.key <= Qt.Key_Z) key = String.fromCharCode(ev.key).toLowerCase();
            else if (ev.key >= Qt.Key_0 && ev.key <= Qt.Key_9) key = String.fromCharCode(ev.key);
            else if (ev.key > 0x20 && ev.key < 0x7f) key = String.fromCharCode(ev.key);
            else return "";
        }
        const m = [];
        if (ev.modifiers & Qt.MetaModifier) m.push("Super");
        if (ev.modifiers & Qt.ControlModifier) m.push("Ctrl");
        if (ev.modifiers & Qt.AltModifier) m.push("Alt");
        if (ev.modifiers & Qt.ShiftModifier) m.push("Shift");
        return m.concat([key]).join("+");
    }

    Timer {
        id: save
        interval: 600
        onTriggered: { ini.saving = true; ini.go(); }   // re-read first: another page may have written it
    }
    Timer { id: reload; interval: 150; onTriggered: { SetSys.reloadCompositor(); check.restart(); } }
    Timer { id: check; interval: 500; onTriggered: keys.go() }

    // dry-run reads back its own earlier output, falling back to the real file (read-only)
    Cmd {
        id: ini
        property bool saving: false
        argv: ["sh", "-c", 'cat "$1" 2>/dev/null || cat "$2" 2>/dev/null; true', "sh", SetSys.cfgPath("compositor.ini"), SetSys.home + "/.config/ultimit/compositor.ini"]
        onDone: out => {
            if (saving) { saving = false; SetSys.writeFile(SetSys.cfgPath("compositor.ini"), pg.iniText(out)); reload.start(); return; }
            pg.applyIni(out); pg.loaded = true; keys.go();
        }
    }
    Cmd { id: keys; argv: [SetSys.ctl, "keys"]; onDone: out => pg.applyKeys(out) }
    Component.onCompleted: ini.go()

    SectionLabel { text: "Shortcuts" }
    Text {
        Layout.fillWidth: true; wrapMode: Text.Wrap
        visible: pg.loaded && pg.rows.length === 0
        text: "No shortcuts of your own yet."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.body
    }

    Repeater {
        model: pg.rows.length
        delegate: ColumnLayout {
            id: row
            required property int index
            readonly property var st: pg.status[index] || null
            Layout.fillWidth: true
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                TextEntry {
                    id: combo
                    Layout.preferredWidth: 170
                    placeholder: "Super+F9"
                    text: pg.rows[row.index].combo
                    onTextChanged: pg.setField(row.index, "combo", text.trim())
                }
                ChamferButton {   // records the next key combination pressed
                    id: rec
                    text: pg.recording === row.index ? "Press keys…" : "Record"
                    primary: pg.recording === row.index
                    onClicked: {
                        if (pg.recording === row.index) { pg.recording = -1; return; }
                        pg.recording = row.index; grab.forceActiveFocus();
                    }
                    Item {
                        id: grab
                        focus: false
                        Keys.onPressed: ev => {
                            ev.accepted = true;
                            if (ev.key === Qt.Key_Escape && ev.modifiers === Qt.NoModifier) { pg.recording = -1; return; }
                            const c = pg.comboOf(ev);
                            if (c === "") return;
                            combo.text = c; pg.recording = -1;
                        }
                        onActiveFocusChanged: if (!activeFocus && pg.recording === row.index) pg.recording = -1
                    }
                }
                TextEntry {
                    Layout.preferredWidth: 150
                    placeholder: "Name (optional)"
                    text: pg.rows[row.index].name
                    onTextChanged: pg.setField(row.index, "name", text)
                }
                TextEntry {
                    Layout.fillWidth: true
                    placeholder: "Command, e.g. curl -s -X POST 127.0.0.1:8765/stream/clip"
                    text: pg.rows[row.index].cmd
                    onTextChanged: pg.setField(row.index, "cmd", text)
                }
                ChamferButton { text: "✕"; onClicked: pg.remove(row.index) }
            }
            Text {
                Layout.fillWidth: true; wrapMode: Text.Wrap
                readonly property var r: pg.rev, pg.rows[row.index]
                text: pg.recording === row.index
                      ? "Press the combination (Esc to cancel). Keys the desktop already uses may not reach this window: type those instead, e.g. Super+Shift+S."
                      : !pg.complete(r) ? (r.combo.trim() === "" ? "Needs keys." : "Needs a command.")
                      : !row.st ? ""
                      : !row.st.ok ? "Not taken: check the key name (modifiers Super, Ctrl, Alt, Shift plus one key like F9, a, slash, Print)."
                      : row.st.keys + (row.st.replaces ? "  ·  replaces the built-in “" + row.st.replaces + "”" : "  ·  active")
                color: pg.recording === row.index ? Theme.accent
                      : !pg.complete(r) || (row.st && !row.st.ok) ? Theme.warn
                      : row.st && row.st.replaces ? Theme.warn : Theme.dim
                font.family: Theme.ui; font.pixelSize: Theme.type.label
                visible: text !== ""
            }
        }
    }

    RowLayout {
        spacing: 8
        ChamferButton {
            text: "Add shortcut"
            enabled: pg.loaded && pg.rows.length < pg.maxKeys
            onClicked: pg.add()
        }
    }
    Text {
        Layout.fillWidth: true; wrapMode: Text.Wrap
        text: "Commands run with /bin/sh, so pipes, && and quotes work. Saved to the [keys] section of compositor.ini and applied straight away."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }
}
