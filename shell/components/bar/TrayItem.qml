// TrayItem.qml - top bar: the StatusNotifierItem tray icons (Tray.qml), with a divider before them.
// In the bottom bar they simply follow the status icons; the one divider there is the clock's. That bar
// also limits their `room` (Dock.qml): "+N" stands for the ones left out and opens them in quick settings.
import QtQuick
import Quickshell.Services.SystemTray
import "../.."
import ".."

Row {
    id: root
    property string screenName: ""
    property real room: Infinity
    height: Config.barHeight
    visible: appTray.shown > 0   // not appTray.visible: that is false while this Row is hidden, so it would never reappear
    Item {
        visible: !Config.dock
        width: 9; height: root.height
        Rectangle { anchors.centerIn: parent; width: 1; height: 16; color: Theme.divider }
    }
    Tray { id: appTray; screenName: root.screenName; room: root.room; height: root.height }
    BarButton {
        id: more
        objectName: "tray-more"   // Dock.describe()
        visible: appTray.over > 0
        width: appTray.moreW
        screenName: root.screenName
        name: appTray.over + (appTray.over === 1 ? " more tray icon" : " more tray icons") + ". Opens quick settings"
        tip: appTray.over + (appTray.over === 1 ? " MORE TRAY ICON" : " MORE TRAY ICONS")
        lit: SysState.qsOpen && SysState.qsTray
        onClicked: SysState.toggleQsView("tray")
        Text {
            anchors.centerIn: parent
            text: "+" + appTray.over
            color: more.lit ? Theme.accent : Theme.fg
            Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum
        }
        Rectangle {   // one of the hidden icons needs attention
            visible: TrayUi.overflow.some(i => i && i.status === Status.NeedsAttention)
            anchors { right: parent.right; top: parent.top; margins: 4 }
            width: 5; height: 5; color: Theme.warn
        }
    }
}
