// GSeg.qml - segmented choice: options [{id, label, disabled?}], `current` id, picked(id).
import QtQuick
import "../.."

Item {
    id: root
    property var options: []
    property string current: ""
    signal picked(string id)
    // Keyboard and gamepad: the next enabled choice to the left (-1) or right (1), if there is one.
    function step(d) {
        for (let i = options.findIndex(o => o.id === current) + d; i >= 0 && i < options.length; i += d)
            if (options[i].disabled !== true) { picked(options[i].id); return; }
    }

    implicitHeight: 28
    implicitWidth: row.implicitWidth
    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)

    Rectangle {   // focus
        anchors.fill: row
        z: 2
        visible: root.activeFocus
        color: "transparent"
        border.color: Theme.accent; border.width: 1
    }

    Row {
        id: row
        height: parent.height
        spacing: -1
        Repeater {
            model: root.options
            delegate: Rectangle {
                id: seg
                required property var modelData
                readonly property bool on: root.current === modelData.id
                readonly property bool off: modelData.disabled === true
                width: lbl.implicitWidth + 24
                height: root.height
                color: on ? Theme.selection : (m.containsMouse && !off ? Theme.hover : Theme.field)
                opacity: off ? 0.45 : 1
                z: on ? 1 : 0
                Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
                Text {
                    id: lbl
                    anchors.centerIn: parent
                    text: seg.modelData.label
                    color: seg.on ? Theme.accent : Theme.fg
                    Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
                    font.family: Theme.mono
                    font.pixelSize: Theme.type.label
                    font.letterSpacing: 1.4
                    font.capitalization: Font.AllUppercase
                }
                MouseArea {
                    id: m
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !seg.off
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.picked(seg.modelData.id)
                }
            }
        }
    }
}
