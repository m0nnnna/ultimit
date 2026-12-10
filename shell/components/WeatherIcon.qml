// WeatherIcon.qml - thin-line weather glyph on a 24 grid (the style of Icon.qml / QuickSettings glyphs).
// kind: clear | night | partly | cloud | fog | drizzle | rain | snow | storm (Weather.kind).
import QtQuick
import QtQuick.Shapes
import ".."

Item {
    id: wi
    property string kind: "cloud"
    property color color: Theme.fg
    property real size: Theme.icon.md
    width: size; height: size

    readonly property string cloud: "M7 15a4 4 0 0 1-.5-8A5.5 5.5 0 0 1 17 6.5 4 4 0 0 1 17 15z"
    readonly property var paths: ({
        clear:   "M12 8a4 4 0 1 0 0 8 4 4 0 1 0 0-8zM12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4",
        night:   "M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z",
        partly:  "M8 3v1.5M2.5 8.5H4M4.3 4.8l1.1 1.1M11.7 4.8l-1.1 1.1M9 20a3.5 3.5 0 0 1-.4-7A5 5 0 0 1 18 14a3 3 0 0 1 0 6z",
        cloud:   "M7 18a4 4 0 0 1-.5-8A5.5 5.5 0 0 1 17 9.5 4 4 0 0 1 17 18z",
        fog:     "M4 8h16M6 12h14M4 16h12M8 20h10",
        drizzle: cloud + "M8 18l-.5 1.5M12 18l-.5 1.5M16 18l-.5 1.5",
        rain:    cloud + "M8 18l-1 3M12 18l-1 3M16 18l-1 3",
        snow:    cloud + "M8 18v.01M12 19v.01M16 18v.01M10 21.5v.01M14 21.5v.01",
        storm:   cloud + "M13 15l-3 3.5h4L11 22"
    })

    Shape {
        width: 24; height: 24
        scale: wi.size / 24; transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "transparent"; strokeColor: wi.color; strokeWidth: 1.5 * 24 / wi.size
            joinStyle: ShapePath.MiterJoin; capStyle: ShapePath.RoundCap
            PathSvg { path: wi.paths[wi.kind] || wi.paths.cloud }
        }
    }
}
