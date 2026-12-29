// GamesWindow.qml - the Games app: a normal xdg toplevel (the compositor draws the titlebar/frame).
// Library of Steam titles + desktop-entry games + manually added games, with per-game launch
// options. Instantiate once from shell.qml:  GamesWindow {}
// Open/close: Games.toggle() or  `qs -p <shell> ipc call games toggle`.
//
// Keyboard: arrows move the selection, Enter launches, "/" or Ctrl+F searches, Esc leaves search,
// Tab changes the tab, F6 goes into the detail pane (up/down, left/right, Enter) and Esc back.
// Gamepad (pad.py, only while this window has focus): D-pad or stick, A launches or activates,
// Start enters and leaves the pane, B goes back, LB/RB change the tab.
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "../.."
import "../../components"

FloatingWindow {
    id: win
    title: Config.gamesTitle
    visible: Games.open
    implicitWidth: 900
    implicitHeight: 620
    minimumSize: Qt.size(640, 440)
    color: "transparent"   // the Theme.panel glass below fills it

    onVisibleChanged: {
        if (visible !== Games.open) Games.open = visible;
        if (visible) Qt.callLater(() => grid.forceActiveFocus());
    }

    // qs -p <shell> ipc call games <fn>   (select/tab/search/sort/launchSelected/addDialog/dump are for scripting + tests)
    IpcHandler {
        target: "games"
        function toggle(): void { Games.toggle(); }
        function open(): void { Games.show(); }
        function close(): void { Games.hide(); }
        function rescan(): void { Games.rescan(); }
        function select(id: string): void { Games.selectedId = id; }
        function tab(name: string): void { win.tab = win.tabIds.indexOf(name) >= 0 ? name : "overview"; }
        function pad(key: string): void { win.padKey(key); }   // as if a gamepad sent it: ignored unless padActive
        function search(text: string): void { Games.query = text; }
        function sort(mode: string): void { Games.setSort(mode === "name" ? "name" : "recent"); }
        function launchSelected(): void { if (Games.selected) Games.launch(Games.selected.id); }
        function addDialog(): void { addDlg.open(); }
        function scroll(y: int): void { detail.contentY = Math.max(0, Math.min(y, detail.contentHeight - detail.height)); }
        function dump(): string {
            return JSON.stringify({
                steamState: Games.steamState, count: Games.games.length, query: Games.query, sort: Games.sortMode,
                selected: Games.selectedKey, tab: win.tab, inPane: win.inPane, pads: win.pads, padActive: win.padWanted,
                dryRun: Games.dryRun, launching: Games.launching,
                playing: GameMode.sessions.filter(s => !s.lost).map(s => s.id),
                ids: Games.games.map(g => g.id),
                steamOptions: Games.selected && Games.selected.source === "steam" ? Games.steamLaunchOptions(Games.selected.id) : ""
            });
        }
    }

    property string tab: "overview"            // overview | options | prefs
    readonly property var tabIds: ["overview", "options", "prefs"]
    function cycleTab(d) { tab = tabIds[(tabIds.indexOf(tab) + d + tabIds.length) % tabIds.length]; }
    readonly property var sel: Games.selected
    readonly property var cfg: sel ? Games.setting(sel.id) : null
    readonly property bool isSteam: sel !== null && sel.source === "steam"
    readonly property bool isWine: Games.isWine(sel)
    readonly property bool anyGames: Games.allGames.length > 0

    property alias content: panelRoot   // root item (used for screenshots/tests)

    function sourceChip(g) { return g.source === "steam" ? "Steam" : "App"; }

    // ---- sessions: GameMode sees them, Games stores them ----
    Connections {
        target: GameMode
        function onSessionEnded(session) { Games.recordSession(session); }
        function onSessionsChanged() { if (win.playing(Games.launching)) Games.launching = ""; }
    }
    Binding { target: GameMode; property: "announce"; value: Games.pref("modeToast") }
    Binding { target: GameMode; property: "summarize"; value: Games.pref("summary") }
    function playing(id) { return GameMode.sessions.find(s => s.id === id && !s.lost) || null; }
    readonly property var selSession: sel ? playing(sel.id) : null
    function play() { if (sel && Games.launching !== sel.id) Games.launch(sel.id); }
    function infoRows(g) {
        if (!g) return [];
        const s = Games.settings.games[g.id] || {}, rows = [];
        if (g.source === "steam") rows.push(["Size", Games.fmtSize(g.size)]);
        rows.push(["Last", Games.fmtLast(Games.lastTs(g))]);
        if (s.session) rows.push(["Latest", Games.fmtSpan(s.session.end - s.session.start) + " session"
            + (s.session.held > 0 ? ", " + Games.heldText(s.session.held) : "")]);
        if (s.sessions > 1) rows.push(["Total", Games.fmtSpan(s.played) + " in " + s.sessions + " sessions seen by Ultimit"]);
        if (g.source === "steam") rows.push(["App ID", g.id]);
        else rows.push([Games.isWine(g) ? "Program" : "Runs", g.target || (g.exec ? g.exec.join(" ") : "")], ["ID", g.id]);
        return rows;
    }

    // ---- focus: the grid, the detail pane, or a dialog ----
    readonly property Item focusItem: panelRoot.Window.activeFocusItem
    readonly property bool inPane: inside(detailBox, focusItem)
    onFocusItemChanged: if (inside(detail.contentItem, focusItem)) reveal(focusItem)
    function inside(scope, item) {
        for (let p = item; p; p = p.parent) if (p === scope) return true;
        return false;
    }
    function reveal(item) {   // scroll the detail pane to the focused control
        const y = item.mapToItem(detail.contentItem, 0, 0).y;
        if (y < detail.contentY + 8) detail.contentY = Math.max(0, y - 28);
        else if (y + item.height > detail.contentY + detail.height - 8)
            detail.contentY = Math.max(0, Math.min(detail.contentHeight - detail.height, y + item.height - detail.height + 28));
    }
    function enterPane() { if (detailBox.visible) tabs.forceActiveFocus(Qt.TabFocusReason); }
    // The controls inside scope, in order: GSeg (step), GButton / GToggle / rows (activate), GInput (input).
    // Collected here, not with activeFocusOnTab: these components are shared with other apps.
    function controls(scope, out) {
        for (const c of scope.children) {
            if (!c.visible || !c.enabled || c.available === false) continue;
            if (c.step || c.activate || c.input) out.push(c);
            else controls(c, out);
        }
        return out;
    }
    function focusStep(scope, forward) {   // next control inside scope, wrapping
        const list = controls(scope, []), n = list.length;
        if (n === 0) return;
        const at = list.findIndex(c => inside(c, focusItem));
        const to = list[at < 0 ? (forward ? 0 : n - 1) : (at + (forward ? 1 : n - 1)) % n];
        (to.input || to).forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
    }

    // ---- gamepad ----
    property int pads: 0
    // Not while locked or dimmed either: the compositor leaves the window activated under the lock screen.
    readonly property bool padWanted: visible && panelRoot.Window.active && !Config.desktopIdle && Games.pref("gamepad")
    onPadWantedChanged: { if (padWanted) padProc.running = true; else { padProc.stopped = true; padProc.running = false; } }
    Process {
        id: padProc
        property bool stopped: false       // we ended it (it does not come back by itself after a crash)
        command: ["python3", Quickshell.shellPath("apps/games/pad.py")]
        stdinEnabled: true                 // closing with the shell is the helper's cue to exit
        onStarted: stopped = false
        stdout: SplitParser {
            onRead: line => {
                const w = line.trim().split(" ");
                if (w[0] === "pads") win.pads = parseInt(w[1]) || 0;
                else if (w[0] === "key" && !padProc.stopped) win.padKey(w[1]);   // not from a helper on its way out
            }
        }
        onExited: {
            win.pads = 0;
            if (stopped && win.padWanted) Qt.callLater(() => { if (win.padWanted) padProc.running = true; });
        }
    }
    function padKey(k) {   // the one way in for pad.py and IPC, so the guard is here
        if (!padWanted) return;
        const dlg = addDlg.visible ? addDlg : (removeDlg.visible ? removeDlg : null);
        const f = !dlg || inside(dlg, focusItem) ? focusItem : null;   // never a control behind the dialog
        if (!dlg && (k === "lb" || k === "rb")) {
            const pane = inPane;
            cycleTab(k === "lb" ? -1 : 1);
            if (pane) enterPane();
            return;
        }
        if (!dlg && !inPane) {
            if (k === "start") enterPane();
            else if (!grid.activeFocus) grid.forceActiveFocus();   // from the toolbar back to the library
            else if (k === "a") play();
            else grid.go(k);
            return;
        }
        if (k === "up" || k === "down") focusStep(dlg || detailBox, k === "down");
        else if (k === "left" || k === "right") {
            if (f && f.step) f.step(k === "left" ? -1 : 1);
            else if (dlg) focusStep(dlg, k === "right");
            else if (k === "left") grid.forceActiveFocus();
        }
        else if (k === "a") { if (f && f.activate) f.activate(); }
        else if (k === "b" || k === "start") {
            if (!dlg) grid.forceActiveFocus();
            else if (k === "b" && !(dlg.phase > 0)) dlg.close();   // an installer is not dropped by accident
        }
    }

    Rectangle {
        id: panelRoot
        anchors.fill: parent
        color: Theme.panel

        // ---- section label (.lbl) ----
        Item {
            id: lbl
            x: 16; y: 14
            width: parent.width - 32
            height: 16
            Rectangle { id: sq; width: 6; height: 6; anchors.verticalCenter: parent.verticalCenter; color: Theme.accent }
            GLabel {
                id: libLbl
                anchors.left: sq.right; anchors.leftMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: "Library"
                strong: true
            }
            GLabel {
                anchors.left: libLbl.right; anchors.leftMargin: 18
                anchors.right: count.left; anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                visible: win.pads > 0 && win.anyGames
                elide: Text.ElideRight
                text: win.inPane ? "A select · B back · LB RB tabs" : "A launch · Start details · LB RB tabs"
            }
            GLabel {
                id: count
                anchors.right: hiddenChip.left; anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                text: win.anyGames
                    ? (Games.games.length === Games.allGames.length ? Games.allGames.length + (Games.allGames.length === 1 ? " title" : " titles")
                                                                    : Games.games.length + " of " + Games.allGames.length)
                    : ""
            }
            GLabel {
                id: hiddenChip
                anchors.right: rescan.left; anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                visible: (Games.settings.hidden || []).length > 0
                color: hiddenMouse.containsMouse || Games.showHidden ? Theme.accent : Theme.dim
                text: "Hidden: " + (Games.settings.hidden || []).length + (Games.showHidden ? " · showing" : "")
                MouseArea {
                    id: hiddenMouse
                    anchors.fill: parent; anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Games.showHidden = !Games.showHidden
                }
            }
            GLabel {
                id: rescan
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: "Rescan"
                color: rescanMouse.containsMouse ? Theme.accent : Theme.dim
                Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                MouseArea {
                    id: rescanMouse
                    anchors.fill: parent; anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Games.rescan()
                }
            }
        }

        // ---- toolbar: search / sort / add ----
        Item {
            id: toolbar
            x: 16; y: 40
            width: parent.width - 32
            height: 32
            GInput {
                id: search
                width: Math.min(260, parent.width - sortSeg.width - addBtn.width - 32)
                height: parent.height
                placeholder: "Search  ( / )"
                value: Games.query
                onEdited: v => Games.query = v
                onCommitted: grid.forceActiveFocus()
                onEscaped: { Games.query = ""; grid.forceActiveFocus(); }
                onDownPressed: grid.forceActiveFocus()
            }
            GSeg {
                id: sortSeg
                anchors.left: search.right; anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                options: [{ id: "recent", label: "Recent" }, { id: "name", label: "Name" }]
                current: Games.sortMode
                onPicked: id => Games.setSort(id)
            }
            GButton {
                id: addBtn
                anchors.right: parent.right
                height: parent.height
                text: "Add game…"
                onClicked: addDlg.open()
            }
        }

        // ---- Steam status strip (not installed / not set up) above the library ----
        SteamCard {
            id: steamStrip
            x: 16; y: toolbar.y + toolbar.height + 10
            width: parent.width - 32
            visible: win.anyGames && Games.loaded && Games.steamState !== "ready"
            mode: Games.steamState
            compact: true
        }

        // ---- empty state: no games at all ----
        Item {
            id: emptyState
            anchors { left: parent.left; right: parent.right; top: toolbar.bottom; bottom: parent.bottom; margins: 16 }
            visible: Games.loaded && !win.anyGames
            Column {
                anchors.centerIn: parent
                width: Math.min(parent.width, 460)
                spacing: 14
                Icon { anchors.horizontalCenter: parent.horizontalCenter; name: "games"; color: Theme.dim; size: 40 }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No games yet"
                    color: Theme.fg
                    font.family: Theme.display; font.pixelSize: Theme.ds(16); font.letterSpacing: Theme.dt(0.5)
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "Ultimit lists your installed Steam games and any app with a Game desktop entry. You can also add a Windows program (run with Wine) or any command by hand."
                    color: Theme.dim
                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                }
                GButton { anchors.horizontalCenter: parent.horizontalCenter; primary: true; text: "Add game…"; onClicked: addDlg.open() }
                SteamCard { width: parent.width; mode: Games.steamState === "ready" ? "tip" : Games.steamState }
            }
        }

        // ---- library + detail ----
        Item {
            id: body
            anchors { left: parent.left; right: parent.right; leftMargin: 16; rightMargin: 16 }
            y: steamStrip.visible ? steamStrip.y + steamStrip.height + 12 : toolbar.y + toolbar.height + 12
            height: parent.height - y - 16
            visible: win.anyGames
            readonly property real leftW: Math.min(width * 0.46, 440)

            // no matches for the search
            GLabel {
                visible: win.anyGames && Games.games.length === 0
                x: 4; y: 8
                text: "No games match “" + Games.query + "”"
            }

            // library grid
            GridView {
                id: grid
                width: body.leftW
                height: parent.height
                clip: true
                focus: true
                model: Games.games
                readonly property int cols: Math.max(2, Math.floor(width / 128))
                cellWidth: Math.floor(width / cols)
                cellHeight: Math.round(cellWidth * 4 / 3) + 10
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                function move(to) {
                    const n = Games.games.length;
                    if (!n) return;
                    const i = Math.max(0, Math.min(n - 1, to));
                    Games.selectedId = Games.games[i].id;
                    positionViewAtIndex(i, GridView.Contain);
                }
                function go(dir) {   // arrows and gamepad; up and down keep the column at the ends
                    const i = Math.max(0, Games.indexOfSelected()), n = Games.games.length, c = cols;
                    if (dir === "left") move(i - 1);
                    else if (dir === "right") move(i + 1);
                    else if (dir === "up") { if (i >= c) move(i - c); }
                    else if (dir === "down" && Math.floor(i / c) < Math.floor((n - 1) / c)) move(Math.min(n - 1, i + c));
                }
                Keys.onPressed: event => {
                    event.accepted = true;
                    switch (event.key) {
                    case Qt.Key_Left: go("left"); break;
                    case Qt.Key_Right: go("right"); break;
                    case Qt.Key_Up: go("up"); break;
                    case Qt.Key_Down: go("down"); break;
                    case Qt.Key_Home: move(0); break;
                    case Qt.Key_End: move(Games.games.length - 1); break;
                    case Qt.Key_Return: case Qt.Key_Enter: if (!event.isAutoRepeat) win.play(); break;
                    case Qt.Key_F6: win.enterPane(); break;
                    case Qt.Key_Slash: search.input.forceActiveFocus(); break;
                    case Qt.Key_F:
                        if (event.modifiers & Qt.ControlModifier) search.input.forceActiveFocus();
                        else event.accepted = false;
                        break;
                    case Qt.Key_Tab: win.cycleTab(1); break;
                    default: event.accepted = false;
                    }
                }

                delegate: Item {
                    id: cell
                    required property var modelData
                    width: grid.cellWidth; height: grid.cellHeight
                    readonly property bool isSel: Games.selectedKey === modelData.id
                    readonly property bool live: win.playing(modelData.id) !== null
                    readonly property color chipTone: live ? Theme.ok : (modelData.source === "steam" ? "#ffffff" : Theme.accent)

                    Item {
                        id: tile
                        x: 3; y: 3
                        width: parent.width - 12; height: parent.height - 12
                        // glass backing
                        Rectangle { anchors.fill: parent; color: Theme.panel2 }
                        Item {
                            anchors.fill: parent
                            clip: true
                            GameArt {
                                id: art
                                anchors.fill: parent
                                game: cell.modelData
                                scale: tileMouse.containsMouse || cell.isSel ? 1.04 : 1
                                Behavior on scale { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeBase } }
                            }
                            // glass sheen: light top edge, dark label scrim
                            Rectangle {
                                anchors { left: parent.left; right: parent.right; top: parent.top }
                                height: parent.height * 0.4
                                gradient: Gradient {
                                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.10) }
                                    GradientStop { position: 1; color: "transparent" }
                                }
                            }
                            Rectangle {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                                height: nm.implicitHeight + 30
                                gradient: Gradient {
                                    GradientStop { position: 0; color: "transparent" }
                                    GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.8) }
                                }
                            }
                            Text {
                                id: nm
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8 }
                                text: cell.modelData.name
                                color: "#ffffff"
                                wrapMode: Text.WordWrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                lineHeight: 1.0
                                font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.label
                            }
                        }
                        // source chip
                        Rectangle {
                            x: 6; y: 6
                            width: srcTxt.implicitWidth + 10; height: srcTxt.implicitHeight + 4
                            color: Qt.rgba(0, 0, 0, 0.55)
                            border.color: !cell.live && cell.modelData.source === "steam" ? Theme.line : cell.chipTone
                            border.width: 1
                            Text {
                                id: srcTxt
                                anchors.centerIn: parent
                                text: cell.live ? "PLAYING" : win.sourceChip(cell.modelData).toUpperCase()
                                color: cell.chipTone
                                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
                            }
                        }
                        Rectangle {
                            anchors.fill: parent; color: "transparent"
                            border.color: tileMouse.containsMouse ? Theme.lineStrong : Theme.line
                            Behavior on border.color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                            border.width: 1
                        }
                        MouseArea {
                            id: tileMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { grid.forceActiveFocus(); Games.selectedId = cell.modelData.id; }
                            onDoubleClicked: Games.launch(cell.modelData.id)
                        }
                    }
                    // selection brackets (offset outside the tile)
                    Item {
                        x: tile.x - 3; y: tile.y - 3
                        width: tile.width + 6; height: tile.height + 6
                        opacity: cell.isSel ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
                        Brackets { color: grid.activeFocus ? Theme.accent : Theme.lineStrong; size: 14; thickness: 2 }
                    }
                }
            }

            // detail pane
            Item {
                id: detailBox
                x: body.leftW + 16
                width: parent.width - x
                height: parent.height
                visible: win.sel !== null
                Keys.onUpPressed: win.focusStep(detailBox, false)
                Keys.onDownPressed: win.focusStep(detailBox, true)
                Keys.onTabPressed: win.focusStep(detailBox, true)
                Keys.onBacktabPressed: win.focusStep(detailBox, false)
                Keys.onEscapePressed: grid.forceActiveFocus()

                GSeg {
                    id: tabs
                    options: [{ id: "overview", label: "Overview" }, { id: "options", label: "Launch options" }, { id: "prefs", label: "Prefs" }]
                    current: win.tab
                    onPicked: id => win.tab = id
                }

                Flickable {
                    id: detail
                    y: tabs.height + 10
                    width: parent.width
                    height: parent.height - y - 46
                    clip: true
                    contentWidth: width
                    contentHeight: win.tab === "overview" ? overviewCol.implicitHeight
                        : (win.tab === "prefs" ? prefsCol.implicitHeight : optionsCol.implicitHeight)
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                    // ---------------- overview ----------------
                    Column {
                        id: overviewCol
                        visible: win.tab === "overview"
                        width: detail.width - 10
                        spacing: 12

                        Rectangle {
                            width: parent.width; height: Math.round(Math.max(120, Math.min(190, width * 0.42)))   // near Steam's 460x215 header
                            color: Theme.panel2
                            border.color: Theme.line; border.width: 1
                            GameArt { anchors.fill: parent; anchors.margins: 1; game: win.sel; portrait: false; iconSize: 64 }
                            Brackets { color: Theme.accent; size: 10; anchors.margins: 0 }
                        }
                        Text {
                            width: parent.width
                            text: win.sel ? win.sel.name : ""
                            color: Theme.fg
                            wrapMode: Text.WordWrap
                            font.family: Theme.display; font.pixelSize: Theme.ds(16); font.letterSpacing: Theme.dt(0.5)
                        }
                        Flow {
                            width: parent.width; spacing: 8
                            GChip {
                                visible: win.selSession !== null
                                text: win.selSession ? "Playing since " + Qt.formatTime(new Date(win.selSession.start), "h:mm AP") : ""
                                tone: Theme.ok
                            }
                            GChip { text: win.sel ? win.sourceChip(win.sel) : ""; tone: Theme.accent }
                            GChip { text: Games.kindLabel(win.sel); tone: win.isSteam && win.sel.compat !== "proton" ? Theme.ok : Theme.dim }
                            GChip {
                                visible: win.isSteam
                                text: win.sel && win.sel.ready ? "Installed" : "Update pending"
                                tone: win.sel && win.sel.ready ? Theme.ok : Theme.warn
                            }
                        }
                        Text {
                            visible: !win.isSteam && win.sel && (win.sel.comment || "") !== ""
                            width: parent.width
                            wrapMode: Text.WordWrap
                            text: win.sel ? (win.sel.comment || "") : ""
                            color: Theme.dim
                            font.family: Theme.ui; font.pixelSize: Theme.type.label
                        }
                        Grid {
                            columns: 1; rowSpacing: 5
                            width: parent.width
                            Repeater {
                                model: win.infoRows(win.sel)
                                delegate: Row {
                                    id: kvRow
                                    required property var modelData
                                    spacing: 6
                                    GLabel { width: 56; topPadding: 2; text: kvRow.modelData[0] }
                                    Text {
                                        width: overviewCol.width - 62
                                        text: kvRow.modelData[1]
                                        color: Theme.fg
                                        wrapMode: Text.WrapAnywhere
                                        font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    }
                                }
                            }
                        }
                        Row {
                            spacing: 10
                            visible: win.sel && win.sel.source !== "steam"
                            GButton {
                                visible: win.sel && win.sel.manual === true
                                text: "Edit…"
                                onClicked: addDlg.openEdit(win.sel)
                            }
                            GButton {
                                visible: win.sel && win.sel.manual === true
                                text: "Remove…"
                                onClicked: removeDlg.openFor(win.sel)
                            }
                            GButton {
                                visible: win.sel && win.sel.manual !== true
                                text: "Hide…"
                                onClicked: removeDlg.openFor(win.sel)
                            }
                            GButton {
                                visible: win.sel && Games.isHidden(win.sel.id)
                                text: "Unhide"
                                onClicked: Games.unhide(win.sel.id)
                            }
                        }
                        SteamCard { visible: win.isSteam; width: parent.width; mode: "tip" }
                    }

                    // ---------------- preferences of this app ----------------
                    Column {
                        id: prefsCol
                        visible: win.tab === "prefs"
                        width: detail.width - 10
                        spacing: 8

                        GLabel { text: "For every game" }
                        GToggle {
                            width: parent.width
                            label: "Say when Game Mode starts"
                            checked: Games.pref("modeToast")
                            onToggled: v => Games.setPref("modeToast", v)
                        }
                        GToggle {
                            width: parent.width
                            label: "Summary after a game"
                            checked: Games.pref("summary")
                            onToggled: v => Games.setPref("summary", v)
                        }
                        Text {
                            width: parent.width; wrapMode: Text.WordWrap
                            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                            text: "How long the session was and how many notifications were held. Sessions under a minute are skipped."
                        }
                        GToggle {
                            width: parent.width
                            label: "Controller in this library"
                            checked: Games.pref("gamepad")
                            onToggled: v => Games.setPref("gamepad", v)
                        }
                        Text {
                            width: parent.width; wrapMode: Text.WordWrap
                            color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                            text: (!Games.pref("gamepad") ? "" : win.pads === 0 ? "No controller found. " : win.pads === 1 ? "1 controller connected. " : win.pads + " controllers connected. ")
                                + "Works in the Games window only, while it has focus. It does not control the desktop or other apps. Turn it off if Steam's desktop layout already moves the selection."
                        }
                        Text {
                            visible: !Config.gameModeEnabled
                            width: parent.width; wrapMode: Text.WordWrap
                            color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.label
                            text: "Game Mode is off (Settings > Power), so it never starts by itself."
                        }
                    }

                    // ---------------- launch options ----------------
                    Column {
                        id: optionsCol
                        visible: win.tab === "options"
                        width: detail.width - 10
                        spacing: 12

                        Text {
                            visible: win.isSteam
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: Theme.dim
                            font.family: Theme.ui; font.pixelSize: Theme.type.label
                            text: "Steam controls how this game starts. Set the options below, then paste the generated line into Steam."
                        }

                        // GPU
                        Column {
                            width: parent.width; spacing: 6
                            GLabel { text: "Render on" }
                            GSeg {
                                options: [
                                    { id: "auto", label: "Auto" },
                                    { id: "discrete", label: "Discrete", disabled: !Games.tools.nvidia },
                                    { id: "integrated", label: "Integrated" }
                                ]
                                current: win.cfg ? win.cfg.gpu : "auto"
                                onPicked: id => Games.setSetting(win.sel.id, "gpu", id)
                            }
                            Text {
                                visible: !Games.tools.nvidia
                                width: parent.width; wrapMode: Text.WordWrap
                                color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                text: "No NVIDIA driver is loaded, so Discrete is unavailable."
                            }
                        }

                        GToggle {
                            width: parent.width
                            label: "GameMode"
                            available: Games.tools.gamemode
                            checked: win.cfg ? win.cfg.gamemode : false
                            onToggled: v => Games.setSetting(win.sel.id, "gamemode", v)
                        }
                        Column {
                            width: parent.width; spacing: 4
                            GToggle {
                                width: parent.width
                                label: "MangoHud overlay"
                                available: Games.tools.mangohud
                                checked: win.cfg ? win.cfg.overlay : false
                                onToggled: v => Games.setSetting(win.sel.id, "overlay", v)
                            }
                            Text {
                                width: parent.width; wrapMode: Text.WordWrap
                                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                text: "MangoHud is 64-bit only here (mangohud:i386 isn't packaged), so 32-bit games can't show the overlay."
                            }
                        }
                        Column {
                            width: parent.width; spacing: 8
                            GToggle {
                                width: parent.width
                                label: "Gamescope"
                                available: Games.tools.gamescope
                                checked: win.cfg ? win.cfg.gamescope : false
                                onToggled: v => Games.setSetting(win.sel.id, "gamescope", v)
                            }
                            Row {
                                visible: win.cfg && win.cfg.gamescope && Games.tools.gamescope
                                spacing: 10
                                Column {
                                    spacing: 4
                                    GLabel { text: "Resolution" }
                                    GInput {
                                        width: 130
                                        placeholder: "1920x1080"
                                        value: win.cfg ? win.cfg.scopeRes : ""
                                        onCommitted: v => { if (v === "" || /^\d{3,5}x\d{3,5}$/.test(v)) Games.setSetting(win.sel.id, "scopeRes", v); }
                                    }
                                }
                                Column {
                                    spacing: 4
                                    GLabel { text: "FPS cap" }
                                    GInput {
                                        width: 80
                                        placeholder: "none"
                                        value: win.cfg && win.cfg.scopeFps > 0 ? String(win.cfg.scopeFps) : ""
                                        onCommitted: v => { const n = parseInt(v); Games.setSetting(win.sel.id, "scopeFps", n > 0 && n <= 1000 ? n : 0); }
                                    }
                                }
                            }
                        }

                        // Wine / manual: runner, DXVK + prefix
                        Column {
                            visible: win.isWine
                            width: parent.width; spacing: 8
                            GLabel { text: "Runner" }
                            GSeg {
                                options: [{ id: "wine", label: "Wine" }, { id: "proton", label: "Proton" }]
                                current: win.cfg ? win.cfg.runner : "wine"
                                onPicked: id => Games.setSetting(win.sel.id, "runner", id)
                            }
                            Column {
                                visible: win.cfg && win.cfg.runner === "proton"
                                width: parent.width; spacing: 6
                                GLabel { text: "Proton version" }
                                ProtonPicker {
                                    width: parent.width
                                    current: win.cfg ? win.cfg.proton : ""
                                    onPicked: path => Games.setSetting(win.sel.id, "proton", path)
                                }
                                Text {
                                    visible: !Games.tools.umu
                                    width: parent.width; wrapMode: Text.WordWrap
                                    color: Theme.warn; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    text: "umu-launcher not installed; Proton games cannot start without umu-run."
                                }
                                Text {
                                    width: parent.width; wrapMode: Text.WordWrap
                                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    text: "Proton brings its own DXVK and vkd3d-proton; the prefix is set up by umu on first launch."
                                }
                            }
                            GToggle {
                                visible: !win.cfg || win.cfg.runner !== "proton"
                                width: parent.width
                                label: "DXVK"
                                available: Games.tools.dxvk
                                unavailableText: "run scripts/get-dxvk.sh"
                                checked: win.cfg ? win.cfg.dxvk : false
                                onToggled: v => Games.setSetting(win.sel.id, "dxvk", v)
                            }
                            Text {
                                visible: !win.cfg || win.cfg.runner !== "proton"
                                width: parent.width; wrapMode: Text.WordWrap
                                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                text: "Copies Ultimit's DXVK (d3d9, d3d10core, d3d11, dxgi) into the Wine prefix at launch."
                            }
                            GLabel { text: "Wine prefix" }
                            GSeg {
                                options: [{ id: "default", label: "Shared default" }, { id: "custom", label: "Custom" }]
                                current: win.cfg && win.cfg.prefix !== "default" ? "custom" : "default"
                                onPicked: id => Games.setSetting(win.sel.id, "prefix",
                                    id === "default" ? "default" : (win.cfg.prefix !== "default" ? win.cfg.prefix : Games.winePrefix.replace(/default$/, win.sel.name.toLowerCase().replace(/[^a-z0-9]+/g, "-"))))
                            }
                            GInput {
                                visible: win.cfg && win.cfg.prefix !== "default"
                                width: parent.width
                                value: win.cfg && win.cfg.prefix !== "default" ? win.cfg.prefix : ""
                                placeholder: "/path/to/prefix"
                                onCommitted: v => { if (v.trim() !== "") Games.setSetting(win.sel.id, "prefix", v.trim()); }
                            }
                            Text {
                                width: parent.width; wrapMode: Text.WordWrap
                                color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                text: win.cfg && win.cfg.prefix === "default" ? "Shared: " + Games.winePrefix : "Created on first launch if it doesn't exist."
                            }
                        }

                        Column {
                            width: parent.width; spacing: 6
                            GLabel { text: "Environment variables" }
                            GInput {
                                width: parent.width
                                placeholder: "KEY=value  OTHER=\"two words\""
                                value: win.cfg ? win.cfg.env : ""
                                onCommitted: v => Games.setSetting(win.sel.id, "env", v.trim())
                            }
                            GLabel { text: "Launch arguments" }
                            GInput {
                                width: parent.width
                                placeholder: "-windowed -nosplash"
                                value: win.cfg ? win.cfg.args : ""
                                onCommitted: v => Games.setSetting(win.sel.id, "args", v.trim())
                            }
                        }

                        // Steam: the launch-options string
                        Rectangle {
                            id: steamOpt
                            visible: win.isSteam
                            width: parent.width
                            implicitHeight: soCol.implicitHeight + 24
                            height: implicitHeight
                            color: "transparent"
                            border.color: Theme.lineStrong; border.width: 1
                            Brackets { color: Theme.accent; size: 8; thickness: 1 }
                            Column {
                                id: soCol
                                x: 12; y: 12
                                width: parent.width - 24
                                spacing: 8
                                GLabel { text: "Steam launch options"; color: Theme.accent }
                                CopyText { id: soText; width: parent.width; text: win.isSteam ? Games.steamLaunchOptions(win.sel.id) : "" }
                                Row {
                                    spacing: 10
                                    GButton {
                                        text: copied.running ? "Copied" : "Copy"
                                        onClicked: { soText.copy(); copied.restart(); }
                                        Timer { id: copied; interval: 1500 }
                                    }
                                }
                                Text {
                                    width: parent.width; wrapMode: Text.WordWrap
                                    color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
                                    text: "Paste into Steam > right-click the game > Properties > General > Launch options. "
                                        + "Steam, not Ultimit, starts this game, so these settings only apply through that line. "
                                        + (win.isSteam ? Games.steamOptionsNote(win.sel.id) : "")
                                }
                            }
                        }
                    }
                }

                // Launch stays pinned under the scrolling detail pane
                GButton {
                    anchors.bottom: parent.bottom
                    width: detail.width - 10
                    primary: true
                    text: win.sel && Games.launching === win.sel.id ? "Starting…" : (win.isSteam ? "Launch with Steam" : "Launch")
                    onClicked: win.play()
                }
            }
        }

        AddGameDialog { id: addDlg; onClosed: grid.forceActiveFocus() }
        RemoveGameDialog { id: removeDlg; onClosed: grid.forceActiveFocus() }
    }
}
