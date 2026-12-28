// TrayItem.qml - top bar: the StatusNotifierItem tray icons (Tray.qml), with a divider before them.
// In the bottom bar they simply follow the status icons; the one divider there is the clock's.
import QtQuick
import "../.."
import ".."

Row {
    id: root
    property string screenName: ""
    height: Config.barHeight
    visible: appTray.shown > 0   // not appTray.visible: that is false while this Row is hidden, so it would never reappear
    Item {
        visible: !Config.dock
        width: 9; height: root.height
        Rectangle { anchors.centerIn: parent; width: 1; height: 16; color: Theme.divider }
    }
    Tray { id: appTray; screenName: root.screenName; height: root.height }
}
