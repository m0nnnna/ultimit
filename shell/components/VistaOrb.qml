// VistaOrb.qml - the Ultimit Vista start button: the hex emblem set inside a glossy hexagonal
// jewel. A deep glass body lit from below in the accent, a specular cap across the top, a bright
// rim, and a halo that wakes on hover and flares on press (Vista's orb, cut as a hex).
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: root

    property real size: 52
    property bool hovered: false
    property bool pressed: false
    property real lit: pressed ? 1 : (hovered ? 0.75 : 0.28)
    Behavior on lit { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeSlow } }

    implicitWidth: size
    implicitHeight: size

    readonly property real cx: size / 2
    readonly property real cy: size / 2
    readonly property real r: size * 0.46

    function hex(rad) {
        let d = "";
        for (let i = 0; i < 6; i++) {
            const a = i * Math.PI / 3 - Math.PI / 2;
            d += (i ? "L" : "M") + (cx + rad * Math.cos(a)).toFixed(2) + " " + (cy + rad * Math.sin(a)).toFixed(2);
        }
        return d + "Z";
    }

    // halo behind the jewel
    Shape {
        anchors.centerIn: parent
        width: root.size * 2; height: root.size * 2
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: "transparent"; strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: root.size; centerY: root.size; focalX: root.size; focalY: root.size
                centerRadius: root.size
                GradientStop { position: 0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.9 * root.lit) }
                GradientStop { position: 0.45; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55 * root.lit) }
                GradientStop { position: 1; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0) }
            }
            PathRectangle { x: 0; y: 0; width: root.size * 2; height: root.size * 2 }
        }
    }

    Shape {
        width: root.size; height: root.size
        preferredRendererType: Shape.CurveRenderer
        scale: root.pressed ? 0.94 : 1
        Behavior on scale { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }

        ShapePath {   // glass body: dark, lit from the bottom
            strokeColor: Qt.rgba(0, 0, 0, 0.7); strokeWidth: 1
            joinStyle: ShapePath.RoundJoin
            fillGradient: RadialGradient {
                centerX: root.cx; centerY: root.cy + root.r * 0.75
                focalX: root.cx; focalY: root.cy + root.r * 0.9
                centerRadius: root.r * 1.35
                GradientStop { position: 0; color: Qt.lighter(Theme.accent, 1.0 + 0.6 * root.lit) }
                GradientStop { position: 0.35 + 0.15 * root.lit; color: Qt.rgba(Theme.accent.r * 0.45, Theme.accent.g * 0.55, Theme.accent.b * 0.75, 1) }
                GradientStop { position: 0.8; color: Qt.rgba(0.02, 0.07, 0.14, 1) }
                GradientStop { position: 1; color: Qt.rgba(0.01, 0.03, 0.07, 1) }
            }
            PathSvg { path: root.hex(root.r) }
        }
        ShapePath {   // bright rim
            strokeColor: Qt.rgba(1 - (1 - Theme.accent.r) * root.lit * 0.6, 1 - (1 - Theme.accent.g) * root.lit * 0.6, 1 - (1 - Theme.accent.b) * root.lit * 0.6, 0.45 + 0.5 * root.lit); strokeWidth: 1.2 + root.lit
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: root.hex(root.r - 1.2) }
        }
    }

    // the emblem, etched in light
    Emblem {
        anchors.centerIn: parent
        size: root.size * 0.62
        strokeWidth: 2
        color: Qt.rgba(1, 1, 1, 0.92)
        scale: root.pressed ? 0.94 : 1
    }

    // specular cap: an ellipse of light over the top half, kept inside the hex
    Shape {
        width: root.size; height: root.size
        preferredRendererType: Shape.CurveRenderer
        scale: root.pressed ? 0.94 : 1
        ShapePath {
            strokeColor: "transparent"; strokeWidth: -1
            fillGradient: LinearGradient {
                x1: 0; y1: root.cy - root.r * 0.78; x2: 0; y2: root.cy - root.r * 0.02
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.62) }
                GradientStop { position: 0.7; color: Qt.rgba(1, 1, 1, 0.12) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.0) }
            }
            startX: root.cx - root.r * 0.6; startY: root.cy - root.r * 0.3
            PathArc { x: root.cx + root.r * 0.6; y: root.cy - root.r * 0.3; radiusX: root.r * 0.6; radiusY: root.r * 0.44 }
            PathArc { x: root.cx - root.r * 0.6; y: root.cy - root.r * 0.3; radiusX: root.r * 0.6; radiusY: root.r * 0.14 }
        }
    }
}
