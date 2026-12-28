// GButton.qml - .btn: sentence-case label, chamfered corners (8px).
import QtQuick
import QtQuick.Shapes
import "../.."

Item {
    id: root
    property string text: ""
    property bool primary: false
    signal clicked()
    function activate() { clicked(); }     // keyboard and gamepad, once a window gives it focus

    Keys.onReturnPressed: activate()
    Keys.onEnterPressed: activate()
    Keys.onSpacePressed: activate()

    implicitWidth: label.implicitWidth + 32
    implicitHeight: 34
    opacity: enabled ? 1 : 0.5

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: 1
            strokeColor: root.primary ? Theme.accent : Theme.lineStrong
            fillColor: root.primary ? Theme.accent : (mouse.containsMouse ? Theme.panel2 : "transparent")
            startX: 8; startY: 0.5
            PathLine { x: root.width - 0.5; y: 0.5 }
            PathLine { x: root.width - 0.5; y: root.height - 8 }
            PathLine { x: root.width - 8; y: root.height - 0.5 }
            PathLine { x: 0.5; y: root.height - 0.5 }
            PathLine { x: 0.5; y: 8 }
            PathLine { x: 8; y: 0.5 }
        }
    }
    Brackets {   // focus
        visible: root.activeFocus
        anchors.margins: 4
        size: 7; thickness: 2
        color: root.primary ? Theme.onAccent : Theme.accent
    }
    Text {
        id: label
        anchors.centerIn: parent
        text: root.text
        color: root.primary ? Theme.onAccent : Theme.fg
        font.family: Theme.ui
        font.weight: Font.DemiBold
        font.pixelSize: Theme.type.body
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
