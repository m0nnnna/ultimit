// ReelWindow.qml - the REEL picker: local video folders and a Jellyfin library on the left, their contents
// on the right. Picking a video starts it in the player (mpv, pinned above everything by the compositor)
// and closes the picker. A normal xdg toplevel (the compositor draws the frame).
import QtQuick
import QtQuick.Layouts
import Quickshell
import "../.."
import "../accessory"

FloatingWindow {
    id: win

    title: "REEL"
    implicitWidth: 980
    implicitHeight: 640
    minimumSize: Qt.size(560, 360)
    color: "transparent"
    visible: true

    // "local": a folder; "resume": Jellyfin Continue Watching; "items": a Jellyfin folder; "login"
    property string mode: "local"
    property var rows: []               // what the list shows (see load functions)
    property string err: ""
    property bool busy: false

    // local
    property string dir: ""
    property string parentDir: ""
    property var places: []

    // Jellyfin
    property var jf: ({ ok: false, server: "", user: "" })
    property var views: []
    property var stack: []              // [{ id, n }] the Jellyfin folders walked into

    readonly property string where: mode === "local" ? dir
        : mode === "resume" ? "Jellyfin · Continue watching"
        : mode === "login" ? "Jellyfin · Log in"
        : "Jellyfin · " + stack.map(s => s.n).join(" / ")

    function fmtSize(b) {
        if (b >= 1073741824) return (b / 1073741824).toFixed(1) + " GB";
        if (b >= 1048576) return Math.round(b / 1048576) + " MB";
        return Math.max(1, Math.round(b / 1024)) + " KB";
    }

    // ---- loading ----
    function loadLocal(d) {
        mode = "local"; busy = true;
        Reel.run(["local", d || ""], o => {
            win.busy = false;
            win.dir = o.dir || d;
            win.parentDir = o.parent || "";
            win.places = o.places || [];
            win.err = o.ok ? "" : (o.err || "Cannot open");
            win.rows = (o.dirs || []).map(x => ({ kind: "dir", p: x.p, n: x.n, sub: "" }))
                .concat((o.files || []).map(x => ({ kind: "file", p: x.p, n: x.n, sub: win.fmtSize(x.size) })));
            list.currentIndex = 0; list.positionViewAtBeginning(); list.forceActiveFocus();
        });
    }
    function jfRows(o) {
        win.busy = false;
        if (!o.ok) { win.err = o.err || "Jellyfin failed"; win.rows = []; if (o.login) { win.jf = { ok: false, server: win.jf.server, user: win.jf.user }; win.mode = "login"; } return; }
        win.err = "";
        win.rows = o.items.map(x => ({ kind: "jf", id: x.id, n: x.n, folder: x.folder, playable: x.playable,
            img: x.img, pct: x.pct, played: x.played,
            sub: [x.sub, x.mins > 0 ? x.mins + " min" : "", x.folder ? x.type : ""].filter(s => s !== "").join(" · ") }));
        list.currentIndex = 0; list.positionViewAtBeginning(); list.forceActiveFocus();
    }
    function loadResume() { mode = "resume"; stack = []; busy = true; rows = []; Reel.run(["jf", "resume"], jfRows); }
    function openJfFolder(id, n, fresh) {
        stack = (fresh ? [] : stack).concat([{ id: id, n: n }]);
        mode = "items"; busy = true; rows = [];
        Reel.run(["jf", "items", id], jfRows);
    }
    function jfUp() {
        if (stack.length <= 1) return;
        const s = stack.slice(0, -1);
        const last = s[s.length - 1];
        stack = s.slice(0, -1);
        openJfFolder(last.id, last.n, false);
    }
    function jfStatus() {
        Reel.run(["jf", "status"], o => {
            win.jf = o;
            if (o.ok) Reel.run(["jf", "views"], v => { win.views = v.ok ? v.items : []; });
            else win.views = [];
        });
    }
    function up() {
        if (mode === "local" && parentDir !== "") loadLocal(parentDir);
        else if (mode === "items") jfUp();
    }

    // ---- playing ----
    function activate(i) {
        const r = rows[i];
        if (!r) return;
        if (r.kind === "dir") { loadLocal(r.p); return; }
        if (r.kind === "file") { busy = true; Reel.run(["play", r.p], played); return; }
        if (r.folder) { openJfFolder(r.id, r.n, false); return; }
        if (r.playable) { busy = true; Reel.run(["jf", "play", r.id], played); }
    }
    function played(o) {
        busy = false;
        if (o.ok) Reel.close();
        else err = o.err || "Could not play";
    }

    Component.onCompleted: { loadLocal(""); jfStatus(); }
    Connections { target: Reel; function onRaiseChanged() { win.requestActivate(); } }

    Shortcut { sequences: ["Escape", "Ctrl+W"]; onActivated: { if (win.mode === "login" && win.jf.ok) win.loadResume(); else Reel.close(); } }
    Shortcut { sequences: ["Backspace", "Alt+Up"]; enabled: win.mode !== "login"; onActivated: win.up() }
    property bool closing: false
    onClosed: if (!closing) { closing = true; Reel.close(); }

    Rectangle { anchors.fill: parent; color: Theme.panel }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ---- sources ----
        Rectangle {
            Layout.preferredWidth: 200; Layout.fillHeight: true
            color: "transparent"
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.line }
            Flickable {
                anchors.fill: parent
                contentHeight: side.implicitHeight + 32
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                Column {
                    id: side
                    x: 12; y: 16; width: parent.width - 24
                    spacing: 2
                    SectionLabel { text: "Local"; bottomPadding: 8 }
                    Repeater {
                        model: win.places
                        delegate: SideItem {
                            required property var modelData
                            label: modelData.n
                            here: win.mode === "local" && win.dir === modelData.p
                            onClicked: win.loadLocal(modelData.p)
                        }
                    }
                    Item { width: 1; height: 14 }
                    SectionLabel { text: "Jellyfin"; bottomPadding: 8 }
                    SideItem {
                        visible: win.jf.ok
                        label: "Continue watching"
                        here: win.mode === "resume"
                        onClicked: win.loadResume()
                    }
                    Repeater {
                        model: win.jf.ok ? win.views : []
                        delegate: SideItem {
                            required property var modelData
                            label: modelData.n
                            here: win.mode === "items" && win.stack.length > 0 && win.stack[0].id === modelData.id
                            onClicked: win.openJfFolder(modelData.id, modelData.n, true)
                        }
                    }
                    SideItem {
                        label: win.jf.ok ? "Log out " + win.jf.user : "Log in…"
                        here: win.mode === "login"
                        dim: true
                        onClicked: {
                            if (!win.jf.ok) { win.err = ""; win.mode = "login"; return; }
                            Reel.run(["jf", "logout"], () => { win.jfStatus(); win.loadLocal(""); });
                        }
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true; Layout.fillHeight: true
            spacing: 0

            // where we are
            Rectangle {
                Layout.fillWidth: true; Layout.preferredHeight: 44
                color: "transparent"
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.line }
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                    spacing: 6
                    ChamferButton {
                        implicitHeight: 30; text: "Up"
                        visible: (win.mode === "local" && win.parentDir !== "") || (win.mode === "items" && win.stack.length > 1)
                        onClicked: win.up()
                    }
                    Text {
                        Layout.fillWidth: true; Layout.leftMargin: 6
                        text: win.where
                        elide: Text.ElideLeft
                        color: Theme.fg; font.family: Theme.mono; font.pixelSize: 12
                    }
                    Text {
                        visible: win.busy
                        text: "…"
                        color: Theme.dim; font.family: Theme.mono; font.pixelSize: 12
                    }
                }
            }

            // ---- list ----
            Item {
                Layout.fillWidth: true; Layout.fillHeight: true
                visible: win.mode !== "login"
                clip: true

                ListView {
                    id: list
                    anchors.fill: parent; anchors.margins: 8
                    model: win.rows
                    focus: true
                    keyNavigationEnabled: true
                    boundsBehavior: Flickable.StopAtBounds
                    spacing: 2
                    Keys.onReturnPressed: win.activate(currentIndex)
                    Keys.onEnterPressed: win.activate(currentIndex)

                    delegate: Item {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool isCur: ListView.isCurrentItem && list.activeFocus
                        readonly property bool jfRow: modelData.kind === "jf"
                        width: list.width; height: jfRow ? 72 : 38

                        Rectangle {
                            anchors.fill: parent
                            color: row.isCur ? Theme.selection : (rowMa.containsMouse ? Theme.hover : "transparent")
                        }
                        Rectangle { visible: row.isCur; width: 2; height: parent.height; color: Theme.accent }

                        Rectangle {
                            id: poster
                            visible: row.jfRow
                            x: 10; anchors.verticalCenter: parent.verticalCenter
                            width: 42; height: 62
                            color: Theme.panel2
                            clip: true
                            Image {
                                anchors.fill: parent
                                source: row.jfRow ? row.modelData.img : ""
                                sourceSize: Qt.size(84, 124)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true; cache: true
                            }
                            Rectangle {   // resume progress
                                visible: row.jfRow && row.modelData.pct > 0
                                anchors.bottom: parent.bottom
                                width: parent.width * (row.jfRow ? row.modelData.pct : 0) / 100; height: 3
                                color: Theme.accent
                            }
                        }
                        Text {
                            id: mark
                            visible: !row.jfRow
                            x: 12; anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            text: row.modelData.kind === "dir" ? "▸" : "▶"
                            color: row.modelData.kind === "dir" ? Theme.dim : Theme.accent
                            font.family: Theme.mono; font.pixelSize: 11
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            x: row.jfRow ? 64 : 34
                            width: parent.width - x - 16
                            spacing: 3
                            Text {
                                width: parent.width
                                text: row.modelData.n + (row.jfRow && row.modelData.played ? "  ✓" : "")
                                elide: Text.ElideRight
                                color: Theme.fg; font.family: Theme.ui; font.pixelSize: 14
                            }
                            Text {
                                visible: text !== ""
                                width: parent.width
                                text: row.modelData.sub
                                elide: Text.ElideRight
                                color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                            }
                        }
                        MouseArea {
                            id: rowMa
                            anchors.fill: parent; hoverEnabled: true
                            onClicked: { list.currentIndex = row.index; list.forceActiveFocus(); }
                            onDoubleClicked: win.activate(row.index)
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    visible: !win.busy && (win.err !== "" || win.rows.length === 0)
                    text: win.err !== "" ? win.err : (win.mode === "local" ? "No videos here" : "Nothing here")
                    color: win.err !== "" ? Theme.bad : Theme.dim
                    font.family: Theme.ui; font.pixelSize: 14
                }
            }

            // ---- Jellyfin login ----
            Item {
                Layout.fillWidth: true; Layout.fillHeight: true
                visible: win.mode === "login"
                onVisibleChanged: if (visible) (server.text === "" ? server : (user.text === "" ? user : pass)).forceActiveFocus()

                Column {
                    anchors.centerIn: parent
                    width: Math.min(360, parent.width - 48)
                    spacing: 10
                    SectionLabel { text: "Jellyfin server"; bottomPadding: 6 }
                    Field { id: server; hint: "https://jellyfin.example:8096"; text: win.jf.server; KeyNavigation.tab: user }
                    Field { id: user; hint: "User name"; text: win.jf.user; KeyNavigation.tab: pass }
                    Field { id: pass; hint: "Password"; secret: true; onAccepted: login.clicked() }
                    Text {
                        visible: win.err !== ""
                        width: parent.width; wrapMode: Text.Wrap
                        text: win.err
                        color: Theme.bad; font.family: Theme.ui; font.pixelSize: 12
                    }
                    ChamferButton {
                        id: login
                        text: win.busy ? "Logging in…" : "Log in"
                        primary: true
                        onClicked: {
                            if (win.busy) return;
                            win.busy = true; win.err = "";
                            Reel.run(["jf", "login", server.text, user.text], o => {
                                win.busy = false;
                                pass.text = "";
                                if (!o.ok) { win.err = o.err || "Login failed"; return; }
                                win.jfStatus();
                                win.loadResume();
                            }, { REEL_PASS: pass.text });
                        }
                    }
                }
            }

            // hint: how the player window works
            Rectangle {
                Layout.fillWidth: true; Layout.preferredHeight: 30
                color: "transparent"
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Text {
                    anchors.verticalCenter: parent.verticalCenter; x: 12; width: parent.width - 24
                    elide: Text.ElideRight
                    text: "Player: hold Super+Alt to move · resize · close   ·   Super+Alt+G see-through   ·   Super+Alt+Space pause"
                    color: Theme.dim; font.family: Theme.mono; font.pixelSize: Theme.type.label
                }
            }
        }
    }

    // ---- small parts ----
    component SideItem: Item {
        id: si
        property string label: ""
        property bool here: false
        property bool dim: false
        signal clicked()
        width: parent ? parent.width : 0; height: 30
        Rectangle {
            anchors.fill: parent
            color: si.here ? Theme.panel2 : (siMa.containsMouse ? Theme.hover : "transparent")
        }
        Rectangle { visible: si.here; width: 2; height: parent.height; color: Theme.accent }
        Text {
            x: 12; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 16
            text: si.label
            elide: Text.ElideRight
            color: si.here ? Theme.accent : (siMa.containsMouse ? Theme.fg : Theme.dim)
            font.family: Theme.ui; font.pixelSize: 13; font.italic: si.dim
        }
        MouseArea { id: siMa; anchors.fill: parent; hoverEnabled: true; onClicked: si.clicked() }
    }

    component Field: FocusScope {
        id: fld
        property alias text: input.text
        property string hint: ""
        property bool secret: false
        signal accepted()
        width: parent ? parent.width : 0; height: 34
        Rectangle {
            anchors.fill: parent
            color: Theme.panel2; border.color: input.activeFocus ? Theme.accent : Theme.line
        }
        TextInput {
            id: input
            focus: true
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            verticalAlignment: TextInput.AlignVCenter
            echoMode: fld.secret ? TextInput.Password : TextInput.Normal
            passwordCharacter: "•"
            color: Theme.fg; font.family: Theme.ui; font.pixelSize: 14; clip: true
            selectByMouse: true
            onAccepted: fld.accepted()
            Text {
                visible: parent.text === ""; anchors.verticalCenter: parent.verticalCenter
                text: fld.hint; color: Theme.dim; font: parent.font
            }
        }
    }
}
