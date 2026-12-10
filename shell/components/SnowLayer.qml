// SnowLayer.qml - snow falling over the wallpaper, for the skins that ask for it (Theme.snow
// is the flakes' "r,g,b": Frostbite and Blizzard; "" = nothing).
//
// Cheap on purpose: every flake is a scene-graph Rectangle moved by animators-on-properties, so
// a frame only changes transforms (no repaint, no timer, no per-flake JS). Nearer flakes are
// bigger, brighter and fall faster, which gives the layer its depth. `running` false (motion
// off, a fullscreen window covering this screen) freezes the flakes where they are.
import QtQuick
import ".."

Item {
    id: snow
    property bool running: true
    property int count: 90
    visible: Theme.snow !== ""
    clip: true

    readonly property var rgb: Theme.snow !== "" ? Theme._csv(Theme.snow) : [255, 255, 255]

    Repeater {
        model: snow.visible ? snow.count : 0
        delegate: Rectangle {
            id: flake
            readonly property real depth: Math.random()          // 0 far .. 1 near
            readonly property real start: Math.random()          // where in its fall it starts
            readonly property real fall: (20000 - depth * 12000) * (0.8 + Math.random() * 0.4)   // ms, top to bottom
            property real sway: 0
            width: 1.2 + depth * 3; height: width; radius: width / 2
            color: Qt.rgba(snow.rgb[0] / 255, snow.rgb[1] / 255, snow.rgb[2] / 255, 1)
            opacity: 0.3 + depth * 0.6
            x: Math.random() * snow.width
            y: start * snow.height
            transform: Translate { x: flake.sway }

            SequentialAnimation on y {
                running: snow.running && snow.visible && snow.height > 0
                NumberAnimation { to: snow.height + 10; duration: Math.max(1, flake.fall * (1 - flake.start)) }
                SequentialAnimation {
                    loops: Animation.Infinite
                    NumberAnimation { from: -10; to: snow.height + 10; duration: flake.fall }
                }
            }
            SequentialAnimation on sway {
                running: snow.running && snow.visible
                loops: Animation.Infinite
                NumberAnimation { from: -10 - flake.depth * 14; to: 10 + flake.depth * 14; duration: 2600 + flake.depth * 2200; easing.type: Easing.InOutSine }
                NumberAnimation { from: 10 + flake.depth * 14; to: -10 - flake.depth * 14; duration: 2600 + flake.depth * 2200; easing.type: Easing.InOutSine }
            }
        }
    }
}
