// RainLayer.qml - small falling rain (or snow) for the weather card. Like SnowLayer.qml it is
// cheap on purpose: every drop is a scene-graph Rectangle moved by a property animation, so a
// frame changes transforms only (no repaint, no timer, no per-drop JS). Drops that land leave a
// short ripple on the floor line. `running` false (panel closed, motion off, desktop paused)
// stops everything; `snow` swaps the streaks for slow swaying flakes.
import QtQuick
import ".."

Item {
    id: rain
    property bool running: true
    property bool snow: false
    property int count: 26
    property color tint: Qt.rgba(0.62, 0.78, 1, 1)
    clip: true

    Repeater {
        model: rain.width > 0 ? rain.count : 0
        delegate: Rectangle {
            id: drop
            readonly property real depth: Math.random()              // 0 far .. 1 near
            readonly property real start: Math.random()
            readonly property real fall: rain.snow ? 3600 + Math.random() * 2400 : 620 - depth * 260 + Math.random() * 160   // ms, top to bottom
            property real sway: 0
            width: rain.snow ? 1.6 + depth * 1.8 : 1
            height: rain.snow ? width : 6 + depth * 7
            radius: rain.snow ? width / 2 : 0
            color: rain.tint
            opacity: (rain.snow ? 0.35 : 0.2) + depth * 0.4
            x: Math.random() * rain.width
            y: start * rain.height
            rotation: rain.snow ? 0 : 12
            transform: Translate { x: drop.sway }

            SequentialAnimation on y {
                running: rain.running && rain.height > 0
                NumberAnimation { to: rain.height; duration: Math.max(1, drop.fall * (1 - drop.start)) }
                SequentialAnimation {
                    loops: Animation.Infinite
                    NumberAnimation { from: -14; to: rain.height; duration: drop.fall }
                }
            }
            SequentialAnimation on sway {
                running: rain.snow && rain.running
                loops: Animation.Infinite
                NumberAnimation { from: -6; to: 6; duration: 1800 + drop.depth * 1200; easing.type: Easing.InOutSine }
                NumberAnimation { from: 6; to: -6; duration: 1800 + drop.depth * 1200; easing.type: Easing.InOutSine }
            }
        }
    }

    // ripples where drops land: a few ellipses that swell and fade along the bottom edge
    Repeater {
        model: !rain.snow && rain.width > 0 ? 5 : 0
        delegate: Rectangle {
            id: rip
            readonly property real period: 900 + Math.random() * 700
            readonly property real offset: Math.random() * 900
            property real t: 0
            x: Math.random() * (rain.width - 14); y: rain.height - 4
            width: 4 + t * 12; height: 1.5 + t * 2
            radius: height / 2
            color: "transparent"
            border.width: 1; border.color: rain.tint
            opacity: (1 - t) * 0.5
            transform: Translate { x: -rip.t * 6 }
            SequentialAnimation on t {
                running: rain.running
                loops: Animation.Infinite
                PauseAnimation { duration: rip.offset }
                NumberAnimation { from: 0; to: 1; duration: rip.period }
                PauseAnimation { duration: 300 }
            }
        }
    }
}
