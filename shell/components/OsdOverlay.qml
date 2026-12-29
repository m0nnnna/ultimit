// OsdOverlay.qml - volume / brightness OSD: slim Altimit bar, centered above the ticker.
// Content: OsdFace.qml. Click-through; auto-hides (Osd.qml, 1.2s). Stays away while the bottom bar's
// pill on this screen shows the value instead (Osd.pillScreen).
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: win

    property string screenName: ""

    anchors { bottom: true }
    margins { bottom: Config.insetBottom + 48 }
    implicitWidth: 340
    implicitHeight: 44
    visible: (Osd.shown || box.opacity > 0.01) && Config.isUiScreen(screenName) && Osd.pillScreen !== screenName
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    mask: Region {}
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ultimit-osd"

    Rectangle {
        id: box
        anchors.fill: parent
        color: Theme.panel
        border.width: 1; border.color: Theme.lineStrong
        opacity: Osd.shown ? 1 : 0
        ShowBehavior on opacity {}
        scale: Osd.shown ? 1 : Theme.showScale
        ShowBehavior on scale { hidden: Theme.showScale }
        transform: Translate { y: Osd.shown ? 0 : Theme.showOffset; ShowBehavior on y { hidden: Theme.showOffset } }
        Brackets { size: 8 }

        OsdFace { anchors.fill: parent }
    }
}
