// SnowLayer.qml - snow falling over the wallpaper, for the skins that ask for it (Theme.snow
// is the flakes' "r,g,b": Frostbite and Blizzard; "" = nothing).
//
// Cheap on purpose: every flake is a scene-graph Rectangle placed from one shared clock that steps
// at `fps`, not at the display's refresh rate, so a 180 Hz screen repaints no more often than a
// 60 Hz one. Nearer flakes are bigger, brighter and fall faster, which gives the layer its depth.
// `running` false (motion off, a window on this screen) freezes the flakes where they are.
import QtQuick
import ".."

Item {
    id: snow
    property bool running: true
    property bool synced: false   // someone else advances `clock` (Wallpaper.qml, from the shards' clock)
    property int count: 90
    property int fps: Config.wallpaperSpinFps
    property real clock: 0        // ms of falling so far
    visible: Theme.snow !== ""
    clip: true

    readonly property var rgb: Theme.snow !== "" ? Theme._csv(Theme.snow) : [255, 255, 255]

    Timer {
        property real last: 0
        interval: Math.round(1000 / Math.max(1, snow.fps))
        repeat: true
        running: snow.running && snow.visible && !snow.synced
        onRunningChanged: last = Date.now()
        onTriggered: {
            const now = Date.now(), dt = now - last;
            last = now;
            snow.clock += dt > 1000 ? interval : dt;   // skip a suspend instead of jumping over it
        }
    }

    Repeater {
        model: snow.visible ? snow.count : 0
        delegate: Rectangle {
            readonly property real depth: Math.random()          // 0 far .. 1 near
            readonly property real start: Math.random()          // where in its fall it starts
            readonly property real fall: (26000 - depth * 13000) * (0.8 + Math.random() * 0.4)   // ms, top to bottom
            readonly property real baseX: Math.random()
            readonly property real swing: 10 + depth * 14        // px to each side
            readonly property real swingT: (5200 + depth * 4400) / (2 * Math.PI)
            width: 1.2 + depth * 3; height: width; radius: width / 2
            color: Qt.rgba(snow.rgb[0] / 255, snow.rgb[1] / 255, snow.rgb[2] / 255, 1)
            opacity: 0.3 + depth * 0.6
            x: baseX * snow.width + swing * Math.sin(snow.clock / swingT + start * 6.28)
            y: ((start + snow.clock / fall) % 1) * (snow.height + 20) - 10
        }
    }
}
