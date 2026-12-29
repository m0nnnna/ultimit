// PillBtn.qml - small glyph button of the pill and its panel (StatusIcon kinds), with an optional
// text beside the glyph and an optional ring round it that shows how much of something is left.
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: root
    property string glyph: ""
    property string name: ""
    property string text: ""
    property int textSize: Theme.type.label
    property color tone: Theme.fg
    property bool lit: false
    property real box: 32
    property real iconSize: 18
    property real ring: -1        // 0..1, clockwise from the top; -1 = no ring
    signal clicked()

    // (by the text, not label.visible: that is false in a hidden parent, and the width must not depend on it)
    width: box + (text !== "" ? Math.ceil(label.implicitWidth) + 8 : 0)
    height: box
    opacity: enabled ? 1 : 0.35
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: root.name
    Accessible.onPressAction: root.clicked()
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { root.clicked(); event.accepted = true; }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.vista ? 8 : 0
        color: m.pressed ? Theme.press : (m.containsMouse || root.lit) ? Theme.hover : Theme.clear(Theme.hover)
        border.width: root.activeFocus ? 1 : 0; border.color: Theme.accent
        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
    }
    Loader {
        active: root.ring >= 0
        width: root.box; height: root.box
        sourceComponent: Shape {
            id: dial
            readonly property real r: root.box / 2 - 4
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: 2; strokeColor: Theme.line; fillColor: "transparent"
                PathAngleArc { centerX: dial.width / 2; centerY: dial.height / 2; radiusX: dial.r; radiusY: dial.r; startAngle: -90; sweepAngle: 360 }
            }
            ShapePath {
                strokeWidth: 2; strokeColor: root.tone; fillColor: "transparent"; capStyle: ShapePath.FlatCap
                PathAngleArc { centerX: dial.width / 2; centerY: dial.height / 2; radiusX: dial.r; radiusY: dial.r; startAngle: -90; sweepAngle: 360 * Math.min(1, root.ring) }
            }
        }
    }
    StatusIcon { x: (root.box - width) / 2; anchors.verticalCenter: parent.verticalCenter; kind: root.glyph; size: root.ring >= 0 ? 12 : root.iconSize; tone: root.tone }
    Text {
        id: label
        visible: text !== ""
        x: root.box; anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.tone
        font.family: Theme.mono; font.pixelSize: root.textSize; font.features: Theme.tnum
    }
    MouseArea {
        id: m
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
