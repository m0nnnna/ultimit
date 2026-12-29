// VistaGadgets.qml - Ultimit Vista's desktop gadgets, stacked down the right side of the desktop
// (under every window, on the wallpaper): a hex glass clock, a twin-gauge system meter (CPU / RAM,
// Vista's meter redrawn with chamfers) and a weather tile. Hidden with the wordmark's rule: a
// window on this screen dims them to a whisper.
import QtQuick
import QtQuick.Shapes
import ".."

Column {
    id: root

    property bool dimmed: false
    property bool live: true          // false while covered / paused: hands and needles hold
    spacing: 14
    opacity: dimmed ? 0.0 : 1
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.slow); easing.type: Theme.easeSlow } }

    // ---------------------------------------------------------------- clock
    Item {
        id: clock
        width: 176; height: 176
        anchors.right: parent.right

        property date now: new Date()
        Timer { interval: 1000; repeat: true; running: root.live && root.visible; triggeredOnStart: true; onTriggered: clock.now = new Date() }

        readonly property real cx: width / 2
        readonly property real cy: height / 2
        readonly property real rad: width * 0.47
        function hex(rad) {
            let d = "";
            for (let i = 0; i < 6; i++) {
                const a = i * Math.PI / 3 - Math.PI / 2;
                d += (i ? "L" : "M") + (cx + rad * Math.cos(a)).toFixed(2) + " " + (cy + rad * Math.sin(a)).toFixed(2);
            }
            return d + "Z";
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {   // glass face
                strokeColor: Theme.glassEdge; strokeWidth: 1
                joinStyle: ShapePath.RoundJoin
                fillGradient: RadialGradient {
                    centerX: clock.cx; centerY: clock.cy * 1.25; focalX: clock.cx; focalY: clock.cy * 1.5
                    centerRadius: clock.rad * 1.2
                    GradientStop { position: 0; color: Qt.rgba(Theme.accent.r * 0.35, Theme.accent.g * 0.45, Theme.accent.b * 0.6, 0.75) }
                    GradientStop { position: 1; color: Qt.rgba(0.01, 0.04, 0.09, 0.82) }
                }
                PathSvg { path: clock.hex(clock.rad) }
            }
            ShapePath {
                strokeColor: Theme.glassRim; strokeWidth: 1.2; fillColor: "transparent"
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: clock.hex(clock.rad - 2) }
            }
            ShapePath {   // inner chapter ring
                strokeColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35); strokeWidth: 1; fillColor: "transparent"
                PathSvg { path: clock.hex(clock.rad * 0.2) }
            }
        }
        Repeater {   // 60 ticks, hours long and lit
            model: 60
            Rectangle {
                required property int index
                readonly property bool hour: index % 5 === 0
                width: hour ? 3 : 1; height: hour ? 11 : 5
                color: hour ? Theme.fg : Qt.rgba(Theme.fg.r, Theme.fg.g, Theme.fg.b, 0.4)
                antialiasing: true
                x: clock.cx - width / 2; y: clock.cy - clock.rad * 0.78
                transform: Rotation { origin.x: width / 2; origin.y: clock.rad * 0.78; angle: index * 6 }
            }
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            y: clock.cy + clock.rad * 0.28
            text: Qt.formatDate(clock.now, "ddd d").toUpperCase()
            color: Theme.dim
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.2
        }
        // hands
        Rectangle {
            width: 5; height: clock.rad * 0.48; radius: 2
            antialiasing: true
            color: Theme.fg
            x: clock.cx - width / 2; y: clock.cy - height
            transform: Rotation { origin.x: 2.5; origin.y: clock.rad * 0.48; angle: (clock.now.getHours() % 12 + clock.now.getMinutes() / 60) * 30 }
        }
        Rectangle {
            width: 3; height: clock.rad * 0.68; radius: 1.5
            antialiasing: true
            color: Theme.fg
            x: clock.cx - width / 2; y: clock.cy - height
            transform: Rotation { origin.x: 1.5; origin.y: clock.rad * 0.68; angle: (clock.now.getMinutes() + clock.now.getSeconds() / 60) * 6 }
        }
        Rectangle {
            width: 1.5; height: clock.rad * 0.86
            antialiasing: true
            color: Theme.accent
            x: clock.cx - width / 2; y: clock.cy - clock.rad * 0.72
            transform: Rotation {
                origin.x: 0.75; origin.y: clock.rad * 0.72
                angle: clock.now.getSeconds() * 6
                Behavior on angle { enabled: Config.motion; RotationAnimation { duration: 260; direction: RotationAnimation.Clockwise; easing.type: Easing.OutBack } }
            }
        }
        Emblem { anchors.centerIn: parent; size: 18; strokeWidth: 2.4; color: Theme.accent }
        Shape {   // specular cap over the face
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0; y1: clock.cy - clock.rad; x2: 0; y2: clock.cy
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.26) }
                    GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0.0) }
                }
                startX: clock.cx - clock.rad * 0.8; startY: clock.cy - clock.rad * 0.25
                PathArc { x: clock.cx + clock.rad * 0.8; y: clock.cy - clock.rad * 0.25; radiusX: clock.rad * 0.8; radiusY: clock.rad * 0.62 }
                PathArc { x: clock.cx - clock.rad * 0.8; y: clock.cy - clock.rad * 0.25; radiusX: clock.rad * 0.8; radiusY: clock.rad * 0.2 }
            }
        }
    }

    // ---------------------------------------------------------------- meter
    VistaGlass {
        id: meter
        width: 236; height: 132
        anchors.right: parent.right
        chamfer: 14
        glow: 0.25
        // Read the figures only while they can be seen: hidden needles would still swing (and repaint).
        readonly property bool reading: root.live && root.visible
        property bool counted: false
        function count(on) { if (on !== counted) { counted = on; SysStats.users += on ? 1 : -1; } }
        onReadingChanged: count(reading)
        Component.onCompleted: count(reading)
        Component.onDestruction: count(false)

        // Gauge: a 240-degree dial, ticks, a coloured arc to the value, a needle and a readout.
        component Gauge: Item {
            id: g
            property real value: 0          // 0..100
            property string label: ""
            property real dial: 100
            property color tone: Theme.accent
            width: dial; height: dial
            readonly property real r: dial / 2 - 6
            readonly property real shown: Math.max(0, Math.min(100, value))
            // The needle moves only for a change you can see (3 points): each swing repaints for 0.7 s,
            // and an idle PC wobbles by a point or two all the time. The readout stays exact.
            property real eased: 0
            function settle() { if (Math.abs(shown - eased) >= 3 || (shown === 0) !== (eased === 0)) eased = shown; }
            onShownChanged: settle()
            Component.onCompleted: settle()
            Behavior on eased { enabled: meter.reading; NumberAnimation { duration: Config.dur(700); easing.type: Easing.OutElastic; easing.amplitude: 1.0; easing.period: 0.6 } }
            readonly property real a0: 150    // start angle (deg, Qt: 0 = 3 o'clock, clockwise)
            readonly property real sweep: 240
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {   // dial face
                    strokeColor: Qt.rgba(0, 0, 0, 0.6); strokeWidth: 1
                    fillGradient: RadialGradient {
                        centerX: g.dial / 2; centerY: g.dial / 2; focalX: g.dial / 2; focalY: g.dial * 0.7
                        centerRadius: g.r + 4
                        GradientStop { position: 0; color: Qt.rgba(0.05, 0.13, 0.22, 0.9) }
                        GradientStop { position: 1; color: Qt.rgba(0.0, 0.02, 0.05, 0.92) }
                    }
                    PathAngleArc { centerX: g.dial / 2; centerY: g.dial / 2; radiusX: g.r + 4; radiusY: g.r + 4; startAngle: 0; sweepAngle: 360 }
                }
                ShapePath {   // track
                    strokeColor: Qt.rgba(1, 1, 1, 0.10); strokeWidth: 4; fillColor: "transparent"; capStyle: ShapePath.FlatCap
                    PathAngleArc { centerX: g.dial / 2; centerY: g.dial / 2; radiusX: g.r - 4; radiusY: g.r - 4; startAngle: g.a0; sweepAngle: g.sweep }
                }
                ShapePath {   // value arc: accent, warning hue past 80
                    strokeColor: g.shown > 80 ? Theme.warn : g.tone; strokeWidth: 4; fillColor: "transparent"; capStyle: ShapePath.FlatCap
                    PathAngleArc { centerX: g.dial / 2; centerY: g.dial / 2; radiusX: g.r - 4; radiusY: g.r - 4; startAngle: g.a0; sweepAngle: g.sweep * g.eased / 100 }
                }
                ShapePath {
                    strokeColor: Theme.glassRim; strokeWidth: 1; fillColor: "transparent"
                    PathAngleArc { centerX: g.dial / 2; centerY: g.dial / 2; radiusX: g.r + 3; radiusY: g.r + 3; startAngle: 200; sweepAngle: 140 }
                }
            }
            Repeater {
                model: 11
                Rectangle {
                    required property int index
                    width: 1; height: index % 5 === 0 ? 7 : 4
                    color: Qt.rgba(1, 1, 1, index % 5 === 0 ? 0.7 : 0.35)
                    x: g.dial / 2; y: g.dial / 2 - (g.r - 9)
                    transform: Rotation { origin.x: 0; origin.y: g.r - 9; angle: -120 + index * 24 }
                }
            }
            Rectangle {   // needle
                width: 2; height: g.r - 8; radius: 1
                antialiasing: true
                color: "#ff5a4a"
                x: g.dial / 2 - 1; y: g.dial / 2 - height
                transform: Rotation { origin.x: 1; origin.y: g.r - 8; angle: -120 + 240 * g.eased / 100 }
            }
            Rectangle { width: 9; height: 9; radius: 4.5; x: g.dial / 2 - 4.5; y: g.dial / 2 - 4.5; color: "#0b1a28"; border.color: Theme.glassRim; border.width: 1 }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: g.dial * 0.6
                text: Math.round(g.shown) + "%"
                color: Theme.fg
                font.family: Theme.mono; font.pixelSize: Math.round(g.dial * 0.13); font.features: Theme.tnum
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: g.dial * 0.76
                text: g.label
                color: Theme.dim
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.6
            }
        }

        Gauge { x: 14; y: 14; dial: 104; value: SysStats.cpu; label: "CPU" }
        Gauge { x: 128; y: 34; dial: 86; value: SysStats.mem; label: "RAM"; tone: Theme.aurora[0] }
    }

    // ---------------------------------------------------------------- weather
    VistaGlass {
        width: 236; height: 92
        anchors.right: parent.right
        chamfer: 14
        glow: 0.35
        glowColor: Weather.isDay ? Theme.aurora[0] : Theme.aurora[2]
        Text {
            id: temp
            x: 18; anchors.verticalCenter: parent.verticalCenter
            text: Weather.ok ? Weather.temp : "--°"
            color: Theme.fg
            font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.ds(34)
        }
        Column {
            anchors.left: temp.right; anchors.leftMargin: 16
            anchors.right: parent.right; anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Text {
                width: parent.width; elide: Text.ElideRight
                text: Weather.ok ? Weather.desc : "Weather"
                color: Theme.fg
                font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
            }
            Text {
                width: parent.width; elide: Text.ElideRight
                text: Weather.ok ? (Weather.place !== "" ? Weather.place : "Here") : "No forecast yet"
                color: Theme.dim
                font.family: Theme.ui; font.pixelSize: Theme.type.label
            }
            Text {
                text: Weather.ok && Weather.hasRange ? "H " + Weather.hi + "   L " + Weather.lo : ""
                color: Theme.dim
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum
            }
        }
    }
}
