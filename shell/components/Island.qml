// Island.qml - one floating piece of the bottom bar (Dock.qml): smoked crystal in a panel with two
// corners cut (lit from above, a glint on the top cut), or rounded glass on Ultimit Vista. `strong`
// is the middle island: denser, with a clearer edge. All of it is still: nothing here animates.
// Children go inside it like any Item.
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: root
    default property alias content: slot.data
    readonly property real cut: 10
    property bool strong: false
    function tone(c) { return root.strong ? Qt.rgba(c.r, c.g, c.b, Math.min(1, c.a + 0.06)) : c; }

    height: Config.dockHeight

    Shape {   // cut top-right / bottom-left, like IconBadge
        visible: !Theme.vista
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: 1; strokeColor: root.strong ? Theme.lineMid : Theme.line
            fillGradient: LinearGradient {
                x1: 0; y1: 0; x2: 0; y2: root.height
                GradientStop { position: 0; color: root.tone(Theme.railHi) }
                GradientStop { position: 0.45; color: root.tone(Theme.rail) }
                GradientStop { position: 1; color: root.tone(Theme.railLo) }
            }
            joinStyle: ShapePath.MiterJoin
            startX: 0.5; startY: 0.5
            PathLine { x: root.width - 0.5 - root.cut; y: 0.5 }
            PathLine { x: root.width - 0.5; y: 0.5 + root.cut }
            PathLine { x: root.width - 0.5; y: root.height - 0.5 }
            PathLine { x: 0.5 + root.cut; y: root.height - 0.5 }
            PathLine { x: 0.5; y: root.height - 0.5 - root.cut }
            PathLine { x: 0.5; y: 0.5 }
        }
        ShapePath {   // glint: the middle of the top cut catches the light
            strokeWidth: root.strong ? 1.5 : 1; strokeColor: Theme.glint; fillColor: "transparent"
            capStyle: ShapePath.FlatCap
            startX: root.width - 0.5 - root.cut * 0.85; startY: 0.5 + root.cut * 0.15
            PathLine { x: root.width - 0.5 - root.cut * 0.25; y: 0.5 + root.cut * 0.75 }
        }
    }
    Rectangle {   // top highlight, inside the edge
        visible: !Theme.vista
        x: 1; y: 1; width: Math.max(0, parent.width - 1 - root.cut); height: 1
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.clear(Theme.hl) }
            GradientStop { position: 0.15; color: Theme.hl }
            GradientStop { position: 1; color: Theme.hl }
        }
    }
    Rectangle {
        visible: Theme.vista
        anchors.fill: parent
        radius: 14
        color: root.tone(Theme.rail)
        border.width: 1; border.color: root.strong ? Theme.lineMid : Theme.glassRim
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
