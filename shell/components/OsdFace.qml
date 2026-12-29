// OsdFace.qml - what the volume / brightness / mic display shows (state: Osd.qml): icon, caps label,
// accent track, value. In a window of its own (OsdOverlay.qml) or in the bar's pill (Pill.qml).
import QtQuick
import ".."

Item {
    id: root
    property real pad: 14
    readonly property bool compact: width < 260   // a narrow pill: the track matters more than the word
    StatusIcon {
        id: ico
        x: root.pad; anchors.verticalCenter: parent.verticalCenter
        size: 22
        kind: Osd.kind === "volume" ? "volume" : Osd.kind === "mic" ? "mic" : "sun"
        tone: Osd.muted ? Theme.dim : Theme.accent
        muted: Osd.muted
        level: Osd.value <= 0 ? 0 : Osd.value < 34 ? 1 : Osd.value < 67 ? 2 : 3
    }
    Text {
        id: lbl
        anchors.left: ico.right; anchors.leftMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        visible: !root.compact
        width: root.compact ? 0 : 92
        text: Osd.label
        color: Osd.muted ? Theme.dim : Theme.fg
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
    }
    Rectangle {   // track
        anchors.left: lbl.right; anchors.right: num.left
        anchors.leftMargin: 4; anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        height: 4
        color: Theme.line
        Rectangle {
            height: parent.height
            width: parent.width * Math.max(0, Math.min(100, Osd.muted ? 0 : Osd.value)) / 100
            color: Theme.accent
            Behavior on width { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
        }
    }
    Text {
        id: num
        anchors.right: parent.right; anchors.rightMargin: root.pad
        anchors.verticalCenter: parent.verticalCenter
        width: 30
        horizontalAlignment: Text.AlignRight
        text: Osd.muted ? "--" : Math.round(Osd.value)
        color: Theme.fg
        font.family: Theme.mono; font.pixelSize: 12
    }
}
