// DockPeek.qml - the bottom bar's window list, above the button it belongs to (state: DockUi.qml): one
// row per window with its title and a close button, and a picture of the highlighted one on top.
// Up / Down / Tab / wheel move, Enter picks, Delete closes that window, Escape closes the list.
// The picture is a single still, taken when a row is highlighted: nothing is captured or redrawn
// while the list just sits there, and nothing at all once it is closed. A compositor that cannot
// capture windows leaves the app's icon in its place.
// Overlay-layer, full-screen transparent window like Flyout.qml, with the bar's band left out of its
// input region: the same button closes the list, another one switches it.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: win

    // Set by shell.qml (avoids a visible <-> screen binding loop).
    property string screenName: ""

    readonly property bool shown: DockUi.open && DockUi.screen === screenName
    property real reveal: shown ? 1 : 0
    ShowBehavior on reveal {}

    visible: shown || reveal > 0.001
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-dockpeek"
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region { width: win.shown ? win.width : 0; height: win.shown ? Math.max(0, win.height - Config.insetBottom) : 0 }

    readonly property var wins: DockUi.peekWins
    readonly property var tl: wins[DockUi.cur] || null
    readonly property int pad: Theme.space(3)
    readonly property int rowH: 36
    readonly property int picH: 158
    // whole rows only, as many as fit
    readonly property int rows: Math.max(1, Math.min(wins.length, 8,
        Math.floor((height - Config.insetTop - Config.insetBottom - 18 - 2 * pad - head.height - picH - Theme.space(2)) / rowH)))

    function nameOf(t) { if (!t) return ""; t.title; return AppSearch.windowTitle(t.title, t.appId) || t.appId || "Untitled"; }
    function iconOf(t) {
        if (!t) return "";
        const own = Icons.windowIcon(t.appId, t.title), de = DesktopEntries.heuristicLookup(t.appId);
        return Icons.path(own || (de && de.icon ? de.icon : t.appId)) || "";
    }

    onShownChanged: if (shown) keys.forceActiveFocus()

    MouseArea {   // click outside closes
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: DockUi.close()
    }

    Surface {
        id: panel
        elevation: 2; shadowNs: "ultimit-dockpeek"; shadowWanted: win.shown
        width: 300
        height: head.height + win.picH + Theme.space(2) + win.rows * win.rowH + 2 * win.pad
        x: Math.max(8, Math.min(DockUi.x - width / 2, win.width - width - 8))
        y: Config.barPopupY(height, win.height)
        opacity: win.reveal
        transform: Scale {
            origin.x: Math.max(0, Math.min(DockUi.x - panel.x, panel.width)); origin.y: panel.height
            xScale: Theme.showScale + (1 - Theme.showScale) * win.reveal
            yScale: xScale
        }
        MouseArea {   // swallow clicks; the wheel moves the highlight anywhere on the panel
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onWheel: wheel => DockUi.wheelMove(wheel.angleDelta.y)
        }
        Rectangle {   // tick on the side facing the button
            x: Math.max(10, Math.min(DockUi.x - panel.x - width / 2, panel.width - width - 10))
            y: panel.height - height
            width: 14; height: 3
            color: Theme.accent
        }

        FocusScope {
            id: keys
            anchors.fill: parent
            focus: true
            Accessible.role: Accessible.List
            Accessible.name: DockUi.title + " windows"
            Keys.onPressed: event => {
                event.accepted = true;
                switch (event.key) {
                case Qt.Key_Escape: DockUi.dismiss(); break;
                case Qt.Key_Down: case Qt.Key_Tab: DockUi.move(1); break;
                case Qt.Key_Up: case Qt.Key_Backtab: DockUi.move(-1); break;
                case Qt.Key_Home: DockUi.cur = 0; break;
                case Qt.Key_End: DockUi.cur = win.wins.length - 1; break;
                case Qt.Key_Return: case Qt.Key_Enter: case Qt.Key_Space: DockUi.pick(win.tl); break;
                case Qt.Key_Delete: if (win.tl) win.tl.close(); break;
                default: event.accepted = false;
                }
            }

            Item {
                id: head
                x: win.pad; y: win.pad
                width: panel.width - 2 * win.pad; height: 24
                Text {
                    anchors { left: parent.left; right: place.left; rightMargin: Theme.space(2) }
                    text: DockUi.title.toUpperCase()
                    elide: Text.ElideRight
                    color: Theme.dim
                    font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.6
                }
                Text {   // which of them: also says that there are more than the rows on screen
                    id: place
                    anchors.right: parent.right
                    text: (DockUi.cur + 1) + " / " + win.wins.length
                    color: Theme.dim
                    font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum
                }
            }

            // ---- the highlighted window ----
            Rectangle {
                id: pic
                x: win.pad; y: win.pad + head.height
                width: panel.width - 2 * win.pad; height: win.picH
                color: Theme.field
                clip: true
                Image {   // until the picture is there
                    anchors.centerIn: parent
                    width: 48; height: 48
                    visible: !shot.hasContent
                    opacity: 0.6
                    source: win.shown ? win.iconOf(win.tl) : ""
                    sourceSize: Qt.size(96, 96)
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                }
                ScreencopyView {
                    id: shot
                    // Not while running through the rows: only the one the highlight stops on.
                    property var target: null
                    anchors.centerIn: parent
                    constraintSize: Qt.size(pic.width - 8, pic.height - 8)
                    captureSource: target
                    live: false
                    paintCursor: false
                    opacity: win.tl && win.tl.minimized ? 0.55 : 1
                }
                Timer { id: aim; interval: 80; onTriggered: shot.target = win.shown ? win.tl : null }
                Connections {
                    target: win
                    function onTlChanged() { shot.target = null; if (win.shown) aim.restart(); }
                    function onShownChanged() { if (win.shown) aim.restart(); else { aim.stop(); } }
                    function onVisibleChanged() { if (!win.visible) shot.target = null; }   // let go of the picture
                }
                Binding { when: win.shown; target: DockUi; property: "picture"; value: shot.hasContent }
            }

            // ---- all of them ----
            ListView {
                id: list
                x: win.pad; y: pic.y + pic.height + Theme.space(2)
                width: panel.width - 2 * win.pad; height: win.rows * win.rowH
                clip: true
                interactive: false          // the highlight scrolls it
                model: win.wins
                currentIndex: DockUi.cur
                highlightFollowsCurrentItem: false
                onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
                onCountChanged: positionViewAtIndex(currentIndex, ListView.Contain)
                delegate: Item {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool hot: DockUi.cur === index
                    readonly property bool mini: !!modelData && modelData.minimized
                    width: list.width; height: win.rowH
                    Accessible.role: Accessible.ListItem
                    Accessible.name: title.text + (mini ? ", minimized" : "")
                    Accessible.onPressAction: DockUi.pick(row.modelData)
                    Rectangle {
                        anchors.fill: parent
                        color: row.hot ? Theme.hover : Theme.clear(Theme.hover)
                        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                        Rectangle { width: 2; height: parent.height; color: Theme.accent; visible: row.hot }
                    }
                    Image {
                        id: ico
                        x: Theme.space(2); anchors.verticalCenter: parent.verticalCenter
                        width: Theme.icon.md; height: Theme.icon.md
                        opacity: row.mini ? 0.55 : 1
                        source: win.iconOf(row.modelData)
                        sourceSize: Qt.size(40, 40)
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    IconBadge {
                        anchors.centerIn: ico
                        visible: String(ico.source) === "" || ico.status === Image.Error
                        size: Theme.icon.md
                        letter: title.text.charAt(0).toUpperCase()
                        active: row.hot
                    }
                    Text {
                        id: title
                        anchors { left: ico.right; leftMargin: Theme.space(2); right: mark.visible ? mark.left : shut.left; rightMargin: Theme.space(1); verticalCenter: parent.verticalCenter }
                        text: win.nameOf(row.modelData)
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: row.mini ? Theme.dim : Theme.fg
                        font.family: Theme.ui; font.pixelSize: Theme.type.body
                    }
                    Rectangle {   // minimized (AltTab.qml has the same mark)
                        id: mark
                        visible: row.mini
                        anchors { right: shut.left; rightMargin: Theme.space(1); verticalCenter: parent.verticalCenter }
                        width: 8; height: 2; color: Theme.dim
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        // moved, not entered: a row that scrolls under a resting pointer must not take the highlight
                        onPositionChanged: DockUi.cur = row.index
                        onClicked: mouse => { if (mouse.button === Qt.MiddleButton) row.modelData.close(); else DockUi.pick(row.modelData); }
                    }
                    Item {   // close this window
                        id: shut
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        width: 32; height: win.rowH
                        opacity: row.hot ? 1 : 0
                        Accessible.role: Accessible.Button
                        Accessible.name: "Close " + title.text
                        Accessible.onPressAction: row.modelData.close()
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: sm.containsMouse ? Theme.bad : Theme.dim
                            font.family: Theme.ui; font.pixelSize: Theme.type.title
                        }
                        MouseArea {
                            id: sm
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onPositionChanged: DockUi.cur = row.index
                            onClicked: row.modelData.close()
                        }
                    }
                }
            }
        }
    }
}
