// TrayAppCatcher.qml - while an app-drawn tray menu is open (TrayUi.appMenuId, see
// bin/ultimit-tray-menu), catches clicks on this screen everywhere except over the menu window and
// closes the menu. Draws nothing.
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: win

    property string screenName: ""

    visible: TrayUi.appMenuId >= 0
    anchors { left: true; right: true; top: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-trayappcatcher"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    readonly property rect r: TrayUi.appMenuRect
    mask: Region {
        x: 0; y: 0; width: win.width; height: win.height
        Region {   // hole over the menu (global rect, made local to this screen)
            intersection: Intersection.Subtract
            x: win.r.x - (win.screen ? win.screen.x : 0); y: win.r.y - (win.screen ? win.screen.y : 0)
            width: win.r.width; height: win.r.height
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: TrayUi.closeAppMenu()
    }
}
