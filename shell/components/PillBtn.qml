// PillBtn.qml - small glyph button of the pill and its panel (StatusIcon kinds), with an optional
// text beside the glyph.
import QtQuick
import ".."

Item {
    id: root
    property string glyph: ""
    property string name: ""
    property string text: ""
    property color tone: Theme.fg
    property bool lit: false
    property real box: 32
    property real iconSize: 18
    signal clicked()

    width: box + (label.visible ? label.implicitWidth + 8 : 0)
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
    StatusIcon { x: (root.box - width) / 2; anchors.verticalCenter: parent.verticalCenter; kind: root.glyph; size: root.iconSize; tone: root.tone }
    Text {
        id: label
        visible: text !== ""
        x: root.box; anchors.verticalCenter: parent.verticalCenter
        text: root.text
        color: root.tone
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum
    }
    MouseArea {
        id: m
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
