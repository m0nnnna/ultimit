// HitMarkerRow.qml - Appearance > Mouse cursor: the hit marker popped on a link click. Lives in
// ~/.config/ultimit/compositor.ini ([effects] hit_marker, see compositor/src/config.c), so it
// reads and writes that file itself (SetSys.iniSet keeps every other key) and runs
// `ultimitctl reload` so it applies live.
import QtQuick
import QtQuick.Layouts
import "../.."
import "../accessory"

ToggleRow {
    id: row
    text: "Hit marker when clicking links"
    checked: true                       // default matches config.c
    property bool loaded: false

    onToggled: value => { checked = value; if (loaded) save.restart(); }

    Timer { id: save; interval: 350; onTriggered: { ini.saving = true; ini.go(); } }   // re-read first: another page may have written it
    Timer { id: reload; interval: 150; onTriggered: SetSys.reloadCompositor() }

    function parse(text) {
        let sec = "";
        for (let line of text.split("\n")) {
            line = line.trim();
            if (line === "" || line[0] === "#" || line[0] === ";") continue;
            if (line[0] === "[") { sec = line.slice(1, line.indexOf("]")); continue; }
            const i = line.indexOf("="); if (i < 0) continue;
            if (sec === "effects" && line.slice(0, i).trim() === "hit_marker") {
                const v = line.slice(i + 1).trim();
                row.checked = v === "true" || v === "1" || v === "yes";
            }
        }
    }

    // dry-run reads back its own earlier output, falling back to the real file (read-only)
    Cmd {
        id: ini
        property bool saving: false
        argv: ["sh", "-c", 'cat "$1" 2>/dev/null || cat "$2" 2>/dev/null; true', "sh", SetSys.cfgPath("compositor.ini"), SetSys.home + "/.config/ultimit/compositor.ini"]
        onDone: out => {
            if (saving) {
                saving = false;
                const t = out.trim() === "" ? "# Written by Ultimit Settings. Re-read with: ultimitctl reload\n" : out;
                SetSys.writeFile(SetSys.cfgPath("compositor.ini"), SetSys.iniSet(t, "effects", { hit_marker: row.checked }));
                reload.start();
                return;
            }
            row.parse(out); row.loaded = true;
        }
    }
    Component.onCompleted: ini.go()
}
