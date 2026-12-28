// Launcher.qml - app launcher opened from the rail emblem (or `qs ipc call launcher toggle`).
// Overlay-layer, full-screen transparent window (so clicks outside close it) with exclusive
// keyboard focus; the L1 Surface sits beside the rail, top-left, with mockup corner brackets.
// With nothing typed: the apps started most, the files opened last, every app (Quickshell's
// DesktopEntries, NoDisplay skipped) and a row of power buttons (Tab reaches them; Vista has its own
// in the side pane). Typing searches apps, open windows, Settings pages and files, works out sums and
// previews timers (Search.qml).
// The panel is as tall as its results, up to a limit, and the search field stays where it is while
// that changes: it is at the end the panel is anchored by, the top beside the rail, the bottom
// above the bottom bar.
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import ".."
import "../apps/data"

PanelWindow {
    id: win

    // Set by shell.qml (avoids a visible <-> screen binding loop).
    property string screenName: ""

    // Open state; the window stays mapped until the panel has faded out so
    // closing animates too, and lets clicks through while it fades.
    readonly property bool shown: Config.launcherOpen && Config.isUiScreen(screenName)
    visible: shown || panel.opacity > 0.01
    mask: shown ? null : noInput
    Region { id: noInput }
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-launcher"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property string query: ""
    property var results: []

    // ---- filtering (Search.qml) ----
    // `results` (best first) is what the keys and Enter use; `rows` mirrors its ids in a
    // ListModel so the list can run a displaced transition: rows slide into place while typing
    // instead of the whole list being rebuilt. Only removals and moves animate; adds just appear.
    property var byId: ({})
    ListModel { id: rows }
    function syncRows(reset) {
        const ids = results.map(e => e.id);
        if (reset) {
            rows.clear();
            for (const id of ids) rows.append({ eid: id });
            return;
        }
        const want = {};
        for (const id of ids) want[id] = true;
        for (let i = rows.count - 1; i >= 0; i--) if (!want[rows.get(i).eid]) rows.remove(i);
        for (let i = 0; i < ids.length; i++) {
            if (i < rows.count && rows.get(i).eid === ids[i]) continue;
            let j = -1;
            for (let k = i + 1; k < rows.count; k++) if (rows.get(k).eid === ids[i]) { j = k; break; }
            if (j >= 0) rows.move(j, i, 1);
            else rows.insert(i, { eid: ids[i] });
        }
    }
    property bool idle: true        // nothing typed; set along with the results, never ahead of them
    property var heads: ({})        // id -> the heading above that row (idle list only)
    readonly property int rowH: Theme.space(11)
    readonly property int headingH: Theme.space(7)
    readonly property int timerH: Theme.space(10)      // the timer preview's second line
    function heightOf(e) { return rowH + (heads[e.id] ? headingH : 0) + (e.kind === "timer" ? timerH : 0); }
    // Height of the results, or of as many whole rows as fit under `limit`.
    function fitHeight(limit) {
        let h = 0;
        for (const e of results) {
            const n = heightOf(e);
            if (h + n > limit) break;
            h += n;
        }
        return h;
    }
    function refilter(reset) {
        const was = idle;
        idle = query.trim() === "";
        setResults(reset === true || idle !== was);   // the idle list and a search share next to nothing
        list.currentIndex = results.length ? 0 : -1;
        list.positionViewAtBeginning();
    }
    function setResults(reset) {
        const r = Search.results(), m = {}, h = {};
        let last = "";
        for (const e of r) {
            m[e.id] = e;
            if (!idle) continue;
            const sec = e.sec || "All apps";
            if (sec !== last && (sec !== "All apps" || last !== "")) h[e.id] = sec;   // a list of only apps needs no heading
            last = sec;
        }
        heads = h;
        byId = m;
        results = r;
        syncRows(reset);
    }
    function keepSelected() {
        const cur = results[list.currentIndex];
        setResults(false);
        const i = cur ? results.findIndex(e => e.id === cur.id) : -1;
        list.currentIndex = i >= 0 ? i : (results.length ? 0 : -1);
    }
    onQueryChanged: if (shown) { footCur = -1; Search.query = query; refilter(); }
    Connections {   // files arrive a moment after the rest: what was selected stays selected
        target: Search
        enabled: win.shown
        function onFilesFound() { win.keepSelected(); }
        function onRecentFound() {
            if (!win.idle) return;
            if (list.currentIndex > 0) win.keepSelected(); else win.refilter(true);
        }
    }

    // ---- power buttons under the idle list; the keys pick one while the search field keeps the focus ----
    readonly property bool footShown: idle && !Theme.vista
    property int footCur: -1
    property point pointer: Qt.point(-1, -1)   // where the mouse was last seen over the list
    readonly property var power: [
        { text: "Lock", confirm: false, run: () => SysState.lock() },
        { text: "Sleep", confirm: false, run: () => SysState.suspend() },
        { text: "Log out", confirm: true, run: () => SysState.logOut() },
        { text: "Restart", confirm: true, run: () => SysState.reboot() },
        { text: "Shut down", confirm: true, run: () => SysState.powerOff() }
    ]
    function disarm(keep) { for (let i = 0; i < powerRow.count; i++) if (i !== keep && powerRow.itemAt(i)) powerRow.itemAt(i).disarm(); }
    function footMove(i) { footCur = i >= 0 && i < power.length ? i : -1; disarm(footCur); }

    // ---- timer preview: - and + rewrite the command, so what is typed is always what starts ----
    readonly property var picked: footCur < 0 ? results[list.currentIndex] : undefined
    function adjustTimer(e, minutes) { search.text = Search.timerCommand(e.minutes, minutes); }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() { win.refilter(true); }
    }
    onShownChanged: {
        if (shown) {
            query = ""; search.text = ""; Search.query = ""; pointer = Qt.point(-1, -1); footMove(-1); refilter(true);
            search.forceActiveFocus();
        } else if (!Config.launcherOpen) Search.query = "";   // stops a running file search
        ctxOpen = false;
    }

    // ---- right-click menu: Pin to rail / Unpin from rail; a file: Show in folder ----
    property bool ctxOpen: false
    property var ctxEntry: null
    property real ctxX: 0
    property real ctxY: 0
    readonly property var ctxItems: {
        const e = ctxEntry;
        Pins.specs;   // re-evaluate when the pins change
        if (!e) return [];
        if (e.kind) return [{ id: "reveal", label: "Show in folder" }];
        return [{ id: "pin", label: Pins.hasDesktop(e.id) ? "Unpin from rail" : "Pin to rail" }];
    }
    function openCtx(e, x, y) {   // x, y in panel coordinates
        if (!e || (e.kind && e.kind !== "file" && e.kind !== "app")) return;
        ctxEntry = e.kind === "app" ? e.entry : e; ctxX = x; ctxY = y; ctxPm.cur = 0; ctxOpen = true;
    }
    function ctxActivate(it) {
        const e = ctxEntry;
        ctxOpen = false;
        if (!e || !it) return;
        if (it.id === "reveal") { Config.closeLauncher(); Data.reveal(e.path); return; }
        if (Pins.hasDesktop(e.id)) Pins.unpin("app:" + e.id);
        else Pins.pinEntry(e);
    }

    function runEntry(e) {
        if (e) Search.run(e);
    }

    // click outside the panel closes
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: Config.closeLauncher()
    }

    Surface {
        id: panel
        elevation: 2; shadowNs: "ultimit-launcher"; shadowWanted: win.shown
        x: Config.dock ? Math.round((win.width - width) / 2) : Config.railWidth + 12
        // Ultimit Vista: the Start panel, the app list plus a darker pane of places and power.
        width: Theme.vista ? 420 + 236 : 420
        // Under the top bar on the main screen; the height follows the results and ends on a whole row.
        readonly property bool underBar: Config.isMainScreen(win.screen ? win.screen.name : "")
        readonly property int headH: Theme.space(4) * 2 + Theme.space(9) + Theme.space(3)   // margins, search, gap
        readonly property int footH: win.footShown ? Theme.space(8) + Theme.space(3) : 0
        readonly property int fixedY: underBar || Theme.vista ? Config.barHeight + 6 : 12    // beside the rail
        readonly property real roomH: win.height - (Config.dock ? Config.insetBottom + 6 : fixedY) - 12 - headH - footH
        readonly property real limitH: Math.max(3 * win.rowH, Math.min(12 * win.rowH, roomH))
        readonly property real listH: win.results.length ? win.fitHeight(limitH) : 2 * win.rowH   // "No matches"
        y: Config.dock ? Config.barPopupY(height, win.height) : fixedY
        height: headH + footH + (Theme.vista ? Math.max(listH, Math.min(400, limitH)) : listH)   // Vista: the side pane needs its height
        // swallow clicks
        MouseArea { anchors.fill: parent }

        opacity: win.shown ? 1 : 0
        ShowBehavior on opacity { ms: Theme.motion.panel }
        // Slides out of / back into the bar it opens from.
        property real away: win.shown ? 0 : 14
        ShowBehavior on away { ms: Theme.motion.panel; hidden: 14 }
        transform: Translate { x: Config.dock ? 0 : -panel.away; y: Config.dock ? panel.away : 0 }

        Loader {
            active: Theme.vista
            anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
            width: 236
            sourceComponent: VistaStartSide { onDone: Config.closeLauncher() }
        }

        Item {
            id: body
            anchors.fill: parent
            anchors.margins: Theme.space(4)
            anchors.rightMargin: Theme.vista ? 236 + Theme.space(4) : Theme.space(4)

            // search field: at the end that does not move
            Rectangle {
                id: field
                width: parent.width; height: Theme.space(9)
                y: Config.dock ? body.height - height : 0
                color: Theme.field
                border.width: 1
                border.color: search.activeFocus ? Theme.accent : Theme.line
                Behavior on border.color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                Text {
                    x: Theme.space(3); anchors.verticalCenter: parent.verticalCenter
                    text: "›"; color: Theme.accent
                    font.family: Theme.mono; font.pixelSize: Theme.type.title
                }
                TextInput {
                    id: search
                    anchors.fill: parent
                    anchors.leftMargin: Theme.space(8); anchors.rightMargin: Theme.space(3)
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                    clip: true
                    focus: true
                    onTextChanged: win.query = text
                    Keys.onPressed: event => {
                        if (win.ctxOpen) {   // the pin menu has the keyboard
                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) win.ctxActivate(win.ctxItems[Math.max(0, ctxPm.cur)]);
                            else if (event.key === Qt.Key_Escape || event.key === Qt.Key_Left) win.ctxOpen = false;
                            event.accepted = true; return;
                        }
                        if (event.key === Qt.Key_Menu) {
                            const cur = win.results[list.currentIndex];
                            if (cur && list.currentItem) win.openCtx(cur, 60, list.mapToItem(panel, 0, 0).y + list.currentItem.y + list.currentItem.headH - list.contentY + 22);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Escape) { Config.closeLauncher(); event.accepted = true; }
                        else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {   // list, then the power buttons, round again
                            if (win.footShown) {
                                const back = event.key === Qt.Key_Backtab;
                                win.footMove(!back ? win.footCur + 1 : win.footCur < 0 ? win.power.length - 1 : win.footCur - 1);
                            }
                            event.accepted = true;
                        } else if (win.footCur >= 0 && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].indexOf(event.key) >= 0) {
                            if (event.key === Qt.Key_Left) win.footMove(Math.max(0, win.footCur - 1));
                            else if (event.key === Qt.Key_Right) win.footMove(Math.min(win.power.length - 1, win.footCur + 1));
                            else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) win.footMove(-1);
                            else if (!event.isAutoRepeat) powerRow.itemAt(win.footCur).trigger();   // a held Enter must not confirm itself
                            event.accepted = true;
                        } else if (win.picked && win.picked.kind === "timer" && ["+", "=", "-"].indexOf(event.text) >= 0) {
                            win.adjustTimer(win.picked, event.text === "-" ? -1 : 1);
                            event.accepted = true;
                        }
                        else if (event.key === Qt.Key_Down) { list.incrementCurrentIndex(); event.accepted = true; }
                        else if (event.key === Qt.Key_Up) { list.decrementCurrentIndex(); event.accepted = true; }
                        else if (event.key === Qt.Key_PageDown) { list.currentIndex = Math.min(list.count - 1, list.currentIndex + 8); event.accepted = true; }
                        else if (event.key === Qt.Key_PageUp) { list.currentIndex = Math.max(0, list.currentIndex - 8); event.accepted = true; }
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            win.runEntry(win.results[list.currentIndex]); event.accepted = true;
                        }
                    }
                    Text {
                        visible: search.text === ""
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        text: "Search apps, files and settings"
                        color: Theme.dim
                        font: search.font
                    }
                }
            }

            // power row: always at the list's lower end
            Row {
                id: foot
                visible: win.footShown
                y: (Config.dock ? field.y - Theme.space(3) : body.height) - height
                width: parent.width; height: Theme.space(8)
                spacing: 6
                Repeater {
                    id: powerRow
                    model: win.power
                    delegate: PowerButton {
                        required property var modelData
                        required property int index
                        width: (foot.width - (win.power.length - 1) * foot.spacing) / win.power.length
                        compact: true
                        text: modelData.text
                        confirm: modelData.confirm
                        enabled: index !== 0 || SysState.lockAvailable
                        current: win.footCur === index
                        onArmedChanged: if (armed) win.disarm(index)
                        onActivated: { Config.closeLauncher(); win.power[index].run(); }
                    }
                }
            }

            ListView {
                id: list
                width: parent.width
                y: Config.dock ? 0 : field.height + Theme.space(3)
                height: Math.max(0, body.height - field.height - Theme.space(3) - panel.footH)
                clip: true
                model: rows
                currentIndex: 0
                boundsBehavior: Flickable.StopAtBounds
                highlightMoveDuration: 0
                keyNavigationEnabled: false
                spacing: 0
                displaced: Transition {
                    NumberAnimation { properties: "y"; duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase }
                }

                delegate: Item {
                    id: row
                    required property string eid
                    required property int index
                    readonly property var modelData: win.byId[eid] || ({ id: eid, name: "", icon: "" })
                    readonly property var app: modelData.kind === "app" ? modelData.entry : modelData.kind ? null : modelData   // its desktop entry
                    readonly property bool timer: modelData.kind === "timer"
                    readonly property bool cur: ListView.isCurrentItem && win.footCur < 0
                    readonly property string heading: win.heads[eid] || ""
                    readonly property int headH: heading !== "" ? win.headingH : 0
                    width: list.width
                    height: headH + win.rowH + (timer ? win.timerH : 0)

                    Text {   // "FREQUENT", "RECENT", "ALL APPS"
                        visible: row.heading !== ""
                        x: Theme.space(3); height: win.headingH
                        verticalAlignment: Text.AlignVCenter
                        text: row.heading.toUpperCase()
                        color: Theme.dim
                        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.4
                    }
                    Rectangle {
                        y: row.headH; width: parent.width; height: parent.height - y
                        color: row.cur ? Theme.selection : (rowMouse.containsMouse ? Theme.hover : Theme.clear(Theme.selection))
                        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                        Rectangle {
                            x: 0; width: 2; height: parent.height; color: Theme.accent
                            opacity: row.cur ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                        }
                    }
                    MouseArea {
                        id: rowMouse
                        y: row.headH; width: parent.width; height: parent.height - y
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onPositionChanged: mouse => {   // only a pointer that moves selects, not rows sliding under one at rest
                            const p = rowMouse.mapToItem(null, mouse.x, mouse.y), last = win.pointer;
                            win.pointer = Qt.point(Math.round(p.x), Math.round(p.y));
                            if (last.x < 0 || (last.x === win.pointer.x && last.y === win.pointer.y)) return;
                            list.currentIndex = row.index;
                            if (win.footCur >= 0) win.footMove(-1);
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                const p = rowMouse.mapToItem(panel, mouse.x, mouse.y);
                                win.openCtx(row.modelData, p.x, p.y);
                            } else win.runEntry(row.modelData);
                        }
                    }
                    Item { id: line; y: row.headH; width: parent.width; height: win.rowH }   // what the first line is centred on

                    // A real icon wins over the letter badge in every icon mode (Icons.path: skin theme, user hicolor,
                    // then the system and Flatpak icon themes); the badge is the last resort.
                    readonly property string iconSrc: modelData.icon ? Icons.path(modelData.icon) : ""
                    Item {
                        id: ico
                        x: Theme.space(3); anchors.verticalCenter: line.verticalCenter
                        width: Theme.icon.lg; height: Theme.icon.lg
                        Image {
                            id: iconImg
                            anchors.fill: parent
                            visible: row.iconSrc !== "" && status === Image.Ready
                            source: row.iconSrc
                            sourceSize: Qt.size(Theme.icon.lg * 2, Theme.icon.lg * 2)
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                        }
                        IconBadge {   // letter badge (other apps' icons, Config.appIcons)
                            anchors.fill: parent
                            visible: row.iconSrc === "" || iconImg.status !== Image.Ready
                            size: Theme.icon.lg
                            letter: (row.modelData.name || "?").charAt(0).toUpperCase()
                        }
                    }
                    Column {
                        anchors.left: ico.right; anchors.leftMargin: Theme.space(3)
                        anchors.right: tag.visible ? tag.left : parent.right; anchors.rightMargin: Theme.space(3)
                        anchors.verticalCenter: line.verticalCenter
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: row.modelData.kind ? row.modelData.name : AppSearch.label(row.modelData)
                            textFormat: Text.PlainText
                            color: Theme.fg
                            font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.body
                        }
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            visible: text !== ""
                            textFormat: Text.PlainText
                            text: {
                                if (row.modelData.kind) return row.modelData.sub;
                                const t = row.modelData.genericName || row.modelData.comment || "";
                                const h = AppSearch.hint(row.modelData);
                                return h === "" ? t : (t === "" ? h : t + " · " + h);
                            }
                            color: Theme.dim
                            font.family: Theme.ui; font.pixelSize: Theme.type.label
                        }
                    }
                    Text {   // what it is, when it isn't an app; a timer shows its digits
                        id: tag
                        visible: text !== ""
                        text: row.timer ? Countdown.fmt(Math.round(row.modelData.minutes * 60)) : row.modelData.tag || ""
                        anchors.right: parent.right; anchors.rightMargin: Theme.space(3)
                        anchors.verticalCenter: line.verticalCenter
                        color: row.timer ? Theme.accent : Theme.dim
                        font.family: row.timer ? Theme.mono : Theme.ui
                        font.pixelSize: row.timer ? Theme.type.head : Theme.type.label
                        font.features: Theme.tnum
                    }
                    Rectangle {   // pinned marker
                        visible: { Pins.specs; return row.app !== null && Pins.hasDesktop(row.app.id); }
                        anchors.right: parent.right; anchors.rightMargin: Theme.space(3)
                        anchors.verticalCenter: line.verticalCenter
                        width: 6; height: 6; color: Theme.accent
                    }
                    Loader {   // timer preview: shorter, longer, and what the keys do
                        active: row.timer
                        anchors { left: ico.right; leftMargin: Theme.space(3); right: parent.right; rightMargin: Theme.space(3); top: line.bottom }
                        height: win.timerH
                        sourceComponent: Item {
                            Row {
                                y: 2
                                spacing: Theme.space(1)
                                Repeater {
                                    model: [-5, -1, 1, 5]
                                    delegate: Rectangle {
                                        id: step
                                        required property int modelData
                                        width: 40; height: Theme.space(7)
                                        radius: Theme.vista ? 6 : 0
                                        color: stepMouse.pressed ? Theme.press : stepMouse.containsMouse ? Theme.hover : Theme.field
                                        border.width: 1; border.color: Theme.line
                                        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                        Accessible.role: Accessible.Button
                                        Accessible.name: Math.abs(modelData) + (modelData < 0 ? " minutes less" : " minutes more")
                                        Accessible.onPressAction: win.adjustTimer(row.modelData, modelData)
                                        Text {
                                            anchors.centerIn: parent
                                            text: (step.modelData < 0 ? "−" : "+") + Math.abs(step.modelData)
                                            color: Theme.fg
                                            font.family: Theme.mono; font.pixelSize: Theme.type.label
                                        }
                                        MouseArea {
                                            id: stepMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.adjustTimer(row.modelData, step.modelData)
                                        }
                                    }
                                }
                            }
                            Text {
                                anchors { right: parent.right; top: parent.top; topMargin: 2 }
                                height: Theme.space(7); verticalAlignment: Text.AlignVCenter
                                text: "− + adjust  ·  Enter starts"
                                color: Theme.dim
                                font.family: Theme.ui; font.pixelSize: Theme.type.label
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: list.count === 0
                    text: Search.searching ? "Searching…" : "No matches"
                    color: Theme.dim
                    font.family: Theme.ui; font.pixelSize: Theme.type.body
                }
            }
        }

        // right-click menu (inside the panel; a click anywhere else closes it)
        Item {
            id: ctxLayer
            anchors.fill: parent
            visible: win.ctxOpen
            z: 50
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                onPressed: win.ctxOpen = false
            }
            PopupMenu {
                id: ctxPm
                x: Math.max(4, Math.min(win.ctxX, panel.width - width - 4))
                y: Math.max(4, Math.min(win.ctxY, panel.height - height - 4))
                items: win.ctxItems
                onActivated: item => win.ctxActivate(item)
            }
        }
    }
}
