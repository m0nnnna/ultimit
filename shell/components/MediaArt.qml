// MediaArt.qml - the cover of what is playing (SysState.player), or a note on a plain tile.
import QtQuick
import QtQuick.Shapes
import ".."

Rectangle {
    id: root
    color: Theme.field
    clip: true
    Shape {
        visible: img.status !== Image.Ready
        anchors.centerIn: parent
        width: 24; height: 24
        scale: root.width / 48
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "transparent"; strokeColor: Theme.dim; strokeWidth: 1.5; joinStyle: ShapePath.MiterJoin
            PathSvg { path: "M9 17V5l10-2v12 M9 17l-2.5 2.5L4 17l2.5-2.5z M19 15l-2.5 2.5L14 15l2.5-2.5z" }
        }
    }
    Image {
        id: img
        anchors.fill: parent
        source: SysState.player ? SysState.player.trackArtUrl : ""
        sourceSize: Qt.size(root.width * 2, root.width * 2)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }
}
