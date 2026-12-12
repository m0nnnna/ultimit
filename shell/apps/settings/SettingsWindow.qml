// SettingsWindow.qml - Ultimit Settings (grows out of Accessory and replaces it).
// A plain xdg toplevel (FloatingWindow): the Ultimit compositor draws the titlebar/frame.
// The window exists only while Config.accessoryOpen is true: Config.openSettings() (the rail ACCESSORY
// button, the desktop menu, IPC) makes a fresh one, and closing it via the frame writes false back,
// which destroys it. A FloatingWindow closed from its frame never maps again when shown, so it is
// not reused. IPC:
//   qs ipc call settings open <page> | toggle | close
// Pages: appearance rail news display sound network bluetooth power input defaults datetime users updates about
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../.."
import "../accessory"

Scope {
    id: root

    property string page: "appearance"
    readonly property var pages: [
        { id: "appearance", n: "Appearance",   file: "AppearancePage.qml" },
        { id: "rail",       n: "Rail",         file: "RailPage.qml" },
        { id: "news",       n: "News",         file: "NewsPage.qml" },
        { id: "display",    n: "Display",      file: "DisplayPage.qml" },
        { id: "windows",    n: "Windows",      file: "WindowsPage.qml" },
        { id: "sound",      n: "Sound",        file: "SoundPage.qml" },
        { id: "network",    n: "Network",      file: "NetworkPage.qml" },
        { id: "bluetooth",  n: "Bluetooth",    file: "BluetoothPage.qml" },
        { id: "power",      n: "Power",        file: "PowerPage.qml" },
        { id: "drivers",    n: "Drivers",      file: "DriversPage.qml" },
        { id: "input",      n: "Input",        file: "InputPage.qml" },
        { id: "keys",       n: "Keys",         file: "KeysPage.qml" },
        { id: "defaults",   n: "Default apps", file: "DefaultAppsPage.qml" },
        { id: "discord",    n: "Discord",      file: "DiscordPage.qml" },
        { id: "datetime",   n: "Date & time",  file: "DateTimePage.qml" },
        { id: "users",      n: "Users",        file: "UsersPage.qml" },
        { id: "updates",    n: "Updates",      file: "UpdatesPage.qml" },
        { id: "about",      n: "About",        file: "AboutPage.qml" }
    ]
    function fileFor(id) { for (const p of pages) if (p.id === id) return p.file; return "AppearancePage.qml"; }
    function isPage(id) { for (const p of pages) if (p.id === id) return true; return false; }

    Connections {   // Config.openSettings("rail") from the rail menu etc.
        target: Config
        function onSettingsRequestChanged() { if (root.isPage(Config.settingsPage)) root.page = Config.settingsPage; }
    }

    LazyLoader {
        active: Config.accessoryOpen

        FloatingWindow {
            id: win
            title: Config.accessoryTitle
            implicitWidth: 1040
            implicitHeight: 780
            minimumSize: Qt.size(680, 480)
            color: "transparent"
            visible: true

            onVisibleChanged: if (!visible) Config.accessoryOpen = false

            Rectangle {
                anchors.fill: parent
                color: Theme.panel

                // ---- sidebar ----
                Rectangle {
                    id: side
                    width: 190; height: parent.height
                    color: Theme.panel2

                    // the page list outgrew the window: scroll it (wheel/drag), scrollbar like Page.qml
                    Flickable {
                        id: sideFl
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: navCol.implicitHeight + 28
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: navCol
                        x: 0; y: 14; width: sideFl.width - 1
                        spacing: 0
                        Repeater {
                            model: root.pages
                            delegate: Item {
                                id: nav
                                required property var modelData
                                readonly property bool sel: root.page === modelData.id
                                width: parent.width; height: 38
                                activeFocusOnTab: true
                                onActiveFocusChanged: if (activeFocus) {   // keep the Tab-focused entry in view
                                    const top = navCol.y + y, bot = top + height;
                                    if (top < sideFl.contentY) sideFl.contentY = Math.max(0, top - 14);
                                    else if (bot > sideFl.contentY + sideFl.height) sideFl.contentY = bot + 14 - sideFl.height;
                                }
                                Keys.onPressed: e => {
                                    if (e.key === Qt.Key_Return || e.key === Qt.Key_Space) { root.page = nav.modelData.id; e.accepted = true; }
                                }
                                Rectangle { anchors.fill: parent; color: Theme.panel2; opacity: nm.containsMouse && !nav.sel ? 1 : 0; Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } } }
                                Rectangle { anchors.fill: parent; color: Theme.accent; opacity: nav.sel ? 0.12 : 0; Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } } }
                                Rectangle {
                                    width: 2; anchors.verticalCenter: parent.verticalCenter; color: Theme.accent
                                    height: nav.sel ? parent.height : 0; visible: height > 0
                                    Behavior on height { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
                                }
                                Rectangle {
                                    anchors.fill: parent; anchors.margins: 2; color: "transparent"
                                    border.width: 1; border.color: Theme.fg; visible: nav.activeFocus && !nav.sel
                                }
                                Text {
                                    x: 18; anchors.verticalCenter: parent.verticalCenter
                                    text: nav.modelData.n.toUpperCase()
                                    color: nav.sel ? Theme.accent : Theme.fg
                                    Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                                    font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.label
                                    font.letterSpacing: 1.6
                                }
                                MouseArea {
                                    id: nm
                                    anchors.fill: parent; hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { nav.forceActiveFocus(Qt.MouseFocusReason); root.page = nav.modelData.id; }
                                }
                            }
                        }
                    }
                    }
                    Rectangle {   // scrollbar
                        visible: sideFl.contentHeight > sideFl.height
                        anchors.right: parent.right; anchors.rightMargin: 1
                        width: 3
                        y: sideFl.height * sideFl.visibleArea.yPosition
                        height: sideFl.height * sideFl.visibleArea.heightRatio
                        color: Theme.lineStrong
                    }
                }

                // ---- page ----
                Loader {
                    id: pageLoader
                    anchors.left: side.right; anchors.right: parent.right
                    anchors.top: parent.top; anchors.bottom: parent.bottom
                    active: win.visible
                    source: root.fileFor(root.page)
                }
            }
        }
    }

    IpcHandler {
        target: "settings"
        function open(page: string): void {
            Config.openSettings(root.isPage(page) ? page : "");
        }
        function toggle(): void { if (Config.accessoryOpen) Config.accessoryOpen = false; else Config.openSettings(""); }
        function close(): void { Config.accessoryOpen = false; }
    }
}
