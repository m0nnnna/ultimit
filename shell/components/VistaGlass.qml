// VistaGlass.qml - the Ultimit Vista glass plate: Ultimit's chamfered outline filled like Aero glass.
//   - tint fill (Theme.panel by default), a little darker at the bottom
//   - specular gloss: the upper `split` of the plate is lit, with a hard step where it ends
//     (the Vista sheen), fading to a faint wash below
//   - a 1px inner light rim and a 1px outer dark edge, so it reads on bright and dark backdrops
//   - optional `glow`: a light pooling up from the bottom edge in `glowColor` (hover / active)
// Children go on top like any Item.
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: root

    property color tint: Theme.panel
    property real chamfer: 10          // cut corners (top-left and bottom-right, Ultimit's signature)
    property real split: 0.48          // where the gloss steps down, 0..1 of the height
    property real gloss: 1             // gloss strength
    property real glow: 0              // 0..1 bottom glow
    property color glowColor: Theme.accent
    property bool rim: true

    readonly property real w: width
    readonly property real h: height
    readonly property real c: Math.min(chamfer, w / 2, h / 2)

    // outline: chamfered top-left and bottom-right
    function outline(inset) {
        const i = inset, cc = Math.max(0, c - inset * 0.414);
        return "M" + (i + cc) + " " + i + " L" + (w - i) + " " + i + " L" + (w - i) + " " + (h - i - cc)
             + " L" + (w - i - cc) + " " + (h - i) + " L" + i + " " + (h - i) + " L" + i + " " + (i + cc) + " Z";
    }
    // the lit upper band, same outline cut off at `split`
    function upper() {
        const sy = Math.max(c + 1, h * split);
        return "M" + (1 + c) + " 1 L" + (w - 1) + " 1 L" + (w - 1) + " " + sy + " L1 " + sy + " L1 " + (1 + c) + " Z";
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: root.w > 2 && root.h > 2

        ShapePath {   // body
            strokeColor: Theme.glassEdge
            strokeWidth: 1
            joinStyle: ShapePath.MiterJoin
            fillGradient: LinearGradient {
                x1: 0; y1: 0; x2: 0; y2: root.h
                GradientStop { position: 0; color: root.tint }
                GradientStop { position: 1; color: Qt.rgba(root.tint.r * 0.7, root.tint.g * 0.7, root.tint.b * 0.75, Math.min(1, root.tint.a + 0.1)) }
            }
            PathSvg { path: root.outline(0.5) }
        }
        ShapePath {   // bottom glow
            strokeColor: "transparent"; strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: root.w / 2; centerY: root.h * 1.05
                focalX: root.w / 2; focalY: root.h * 1.05
                centerRadius: Math.max(root.w, root.h) * 0.85
                GradientStop { position: 0; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, 0.95 * root.glow) }
                GradientStop { position: 0.5; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, 0.38 * root.glow) }
                GradientStop { position: 1; color: Qt.rgba(root.glowColor.r, root.glowColor.g, root.glowColor.b, 0) }
            }
            PathSvg { path: root.outline(1) }
        }
        ShapePath {   // gloss band
            strokeColor: "transparent"; strokeWidth: -1
            fillGradient: LinearGradient {
                x1: 0; y1: 0; x2: 0; y2: root.h * root.split
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, Theme.glossHi.a * root.gloss) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, Theme.glossLo.a * root.gloss) }
            }
            PathSvg { path: root.upper() }
        }
        ShapePath {   // inner rim
            // the rim catches the glow too
            strokeColor: root.rim ? Qt.rgba(1 - (1 - root.glowColor.r) * root.glow * 0.5, 1 - (1 - root.glowColor.g) * root.glow * 0.5, 1 - (1 - root.glowColor.b) * root.glow * 0.5, Theme.glassRim.a + 0.3 * root.glow) : "transparent"
            strokeWidth: 1
            fillColor: "transparent"
            joinStyle: ShapePath.MiterJoin
            PathSvg { path: root.outline(1.5) }
        }
    }
}
