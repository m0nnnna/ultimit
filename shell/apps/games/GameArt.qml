// GameArt.qml - a game's art: Steam artwork when present, otherwise the generated GradArt tile
// with the game's themed icon on it. A tile whose portrait is missing shows the whole wide header
// over the generated colours; a banner without a header is cropped from the portrait.
import QtQuick
import "../.."
import "../../components"

Item {
    id: root
    property var game: null
    property bool portrait: true
    property real iconSize: 56
    clip: true

    readonly property string src: game ? (portrait ? game.portrait : game.header) : ""
    readonly property string alt: game && src === "" ? (portrait ? game.header : game.portrait) : ""
    readonly property string file: src !== "" ? src : alt
    readonly property bool fitted: portrait && alt !== ""
    readonly property bool plain: !!game && game.source !== "steam"
    readonly property bool blank: !!game && (file === "" || img.status === Image.Error)

    Loader {   // gone once artwork covers it, so no canvas is kept behind every cover
        anchors.fill: parent
        active: root.fitted || img.opacity < 1
        sourceComponent: Component { GradArt { stops: root.game ? Games.palette(root.game.id) : [] } }
    }
    Image {
        id: img
        anchors.fill: parent
        source: root.file !== "" ? "file://" + root.file.split("/").map(encodeURIComponent).join("/") : ""
        fillMode: root.fitted ? Image.PreserveAspectFit : Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: root.portrait ? 300 : 700
        opacity: status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
    }
    Image {
        id: ico
        visible: root.plain && root.blank && status === Image.Ready
        anchors.centerIn: parent
        width: root.iconSize; height: root.iconSize
        source: root.plain ? Icons.pathOr(root.game.icon, "applications-games") : ""
        sourceSize: Qt.size(128, 128)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
    }
    Icon {
        visible: root.blank && ico.status !== Image.Ready
        anchors.centerIn: parent
        size: root.iconSize * 0.8
        name: "games"
        color: Qt.rgba(1, 1, 1, 0.85)
    }
}
