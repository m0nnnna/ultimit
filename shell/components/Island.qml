// Island.qml - one floating piece of the bottom bar (Dock.qml): the rail's glass in a panel with two
// corners cut, or rounded glass on Ultimit Vista. Children go inside it like any Item.
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: root
    default property alias content: slot.data
    readonly property real cut: 10

    height: Config.dockHeight

    Shape {   // cut top-right / bottom-left, like IconBadge
        visible: !Theme.vista
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: 1; strokeColor: Theme.line; fillColor: Theme.rail
            joinStyle: ShapePath.MiterJoin
            startX: 0.5; startY: 0.5
            PathLine { x: root.width - 0.5 - root.cut; y: 0.5 }
            PathLine { x: root.width - 0.5; y: 0.5 + root.cut }
            PathLine { x: root.width - 0.5; y: root.height - 0.5 }
            PathLine { x: 0.5 + root.cut; y: root.height - 0.5 }
            PathLine { x: 0.5; y: root.height - 0.5 - root.cut }
            PathLine { x: 0.5; y: 0.5 }
        }
    }
    Rectangle {
        visible: Theme.vista
        anchors.fill: parent
        radius: 14
        color: Theme.rail
        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.22)
        Rectangle {   // specular cap across the upper half
            x: 2; y: 2; width: parent.width - 4; height: parent.height * 0.46
            radius: 12
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.20) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.04) }
            }
        }
    }
    Item { id: slot; anchors.fill: parent }
}
