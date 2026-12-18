// VistaRailGloss.qml - the glass treatment of the Vista rail and top bar, laid over their tint.
// The specular split runs along the bar: on the rail (vertical) the left half is lit and the
// step runs top to bottom; on the top bar (horizontal) the upper half is lit. Then a light rim
// on the inner edge, a dark seam beside it, and a band of accent light leaking along that edge
// that is brightest near the orb.
import QtQuick
import ".."

Item {
    id: root
    property bool horizontal: false   // true: top bar (split across, seam along the bottom)

    // lit half
    Rectangle {
        x: 0; y: 0
        width: root.horizontal ? parent.width : parent.width * 0.5
        height: root.horizontal ? parent.height * 0.5 : parent.height
        gradient: Gradient {
            orientation: root.horizontal ? Gradient.Vertical : Gradient.Horizontal
            GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.13) }
            GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.055) }
        }
    }
    // shade half: deepens toward the far edge
    Rectangle {
        x: root.horizontal ? 0 : parent.width * 0.5
        y: root.horizontal ? parent.height * 0.5 : 0
        width: root.horizontal ? parent.width : parent.width * 0.5
        height: root.horizontal ? parent.height * 0.5 : parent.height
        gradient: Gradient {
            orientation: root.horizontal ? Gradient.Vertical : Gradient.Horizontal
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, 0.0) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, 0.22) }
        }
    }
    // outer light edge (left / top): the glass catching light
    Rectangle {
        x: 0; y: 0
        width: root.horizontal ? parent.width : 1
        height: root.horizontal ? 1 : parent.height
        color: Qt.rgba(1, 1, 1, 0.28)
    }
    // inner seam: dark line, then a light rim inside it
    Rectangle {
        x: root.horizontal ? 0 : parent.width - 1
        y: root.horizontal ? parent.height - 1 : 0
        width: root.horizontal ? parent.width : 1
        height: root.horizontal ? 1 : parent.height
        color: Qt.rgba(0, 0, 0, 0.65)
    }
    Rectangle {
        x: root.horizontal ? 0 : parent.width - 2
        y: root.horizontal ? parent.height - 2 : 0
        width: root.horizontal ? parent.width : 1
        height: root.horizontal ? 1 : parent.height
        gradient: Gradient {
            orientation: root.horizontal ? Gradient.Horizontal : Gradient.Vertical
            GradientStop { position: 0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85) }
            GradientStop { position: 0.35; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.30) }
            GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.10) }
        }
    }
    // accent light spilling into the glass from that edge
    Rectangle {
        x: root.horizontal ? 0 : parent.width - 18
        y: root.horizontal ? parent.height - 10 : 0
        width: root.horizontal ? parent.width : 16
        height: root.horizontal ? 8 : parent.height * 0.6
        opacity: 0.5
        gradient: Gradient {
            orientation: root.horizontal ? Gradient.Vertical : Gradient.Horizontal
            GradientStop { position: 0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0) }
            GradientStop { position: 1; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) }
        }
    }
}
