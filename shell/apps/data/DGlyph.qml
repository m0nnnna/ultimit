// DGlyph.qml - DATA's toolbar line icons, drawn like components/Icon.qml (24x24 grid,
// stroked, square joins) so they match the shell instead of relying on font glyphs.
import QtQuick
import QtQuick.Shapes

Item {
    id: root
    property string name: ""
    property color color: "white"
    property real size: 16
    property real strokeWidth: 1.6
    implicitWidth: size; implicitHeight: size

    readonly property var glyphs: ({
        back:    ["M15 5l-7 7 7 7"],
        fwd:     ["M9 5l7 7-7 7"],
        up:      ["M5 14l7-7 7 7", "M12 7v12"],
        list:    ["M4 6h16M4 12h16M4 18h16"],
        grid:    ["M4 4h7v7H4zM13 4h7v7h-7z", "M4 13h7v7H4zM13 13h7v7h-7z"],
        sort:    ["M7 4v16M3 16l4 4 4-4", "M17 20V4M13 8l4-4 4 4"],
        eye:     ["M2 12c3-5 6.5-7 10-7s7 2 10 7c-3 5-6.5 7-10 7s-7-2-10-7z", "M12 9a3 3 0 1 0 0.01 0z"],
        search:  ["M10.5 4a6.5 6.5 0 1 0 0.01 0z", "M15.5 15.5L20 20"],
        close:   ["M6 6l12 12M18 6L6 18"],
        copy:    ["M8 8h12v12H8z", "M16 8V4H4v12h4"],
        folder:  ["M3 6h7l2 2h9v11H3z"],
        more:    ["M5 11h2v2H5zM11 11h2v2h-2zM17 11h2v2h-2z"]
    })

    Shape {
        width: 24; height: 24
        scale: root.size / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "transparent"; strokeColor: root.color; strokeWidth: root.strokeWidth * 24 / root.size
            joinStyle: ShapePath.MiterJoin; capStyle: ShapePath.SquareCap
            PathSvg { path: (root.glyphs[root.name] || [])[0] || "" }
        }
        ShapePath {
            fillColor: "transparent"; strokeColor: root.color; strokeWidth: root.strokeWidth * 24 / root.size
            joinStyle: ShapePath.MiterJoin; capStyle: ShapePath.SquareCap
            PathSvg { path: (root.glyphs[root.name] || [])[1] || "" }
        }
    }
}
