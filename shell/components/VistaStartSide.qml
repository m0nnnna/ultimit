// VistaStartSide.qml - the right-hand pane of the launcher on Ultimit Vista (the Start panel):
// your picture in a hex frame that rises out of the top edge, then places (opened in DATA),
// system shortcuts, and a row of glass power buttons. Darker glass than the app list beside it,
// split from it by a seam of light.
import QtQuick
import QtQuick.Shapes
import Quickshell
import ".."

Item {
    id: root

    signal done()   // something was opened: the launcher closes

    readonly property string home: Quickshell.env("HOME") || "/"
    readonly property string user: Quickshell.env("USER") || "you"
    readonly property string face: home + "/.face"

    function run(cmd) { root.done(); Quickshell.execDetached(cmd); }

    // darker glass + the seam of light on the left edge
    Rectangle { anchors.fill: parent; color: Qt.rgba(0, 0, 0, 0.28) }
    Rectangle {
        width: 1; height: parent.height
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0) }
            GradientStop { position: 0.3; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.7) }
            GradientStop { position: 1; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.05) }
        }
    }
    Rectangle { x: 1; width: 1; height: parent.height; color: Qt.rgba(0, 0, 0, 0.5) }

    // ---- user tile: the picture breaks out above the panel ----
    Item {
        id: avatar
        width: 72; height: 72
        anchors.horizontalCenter: parent.horizontalCenter
        y: -30
        function hex(rad) {
            let d = "";
            for (let i = 0; i < 6; i++) {
                const a = i * Math.PI / 3 - Math.PI / 2;
                d += (i ? "L" : "M") + (36 + rad * Math.cos(a)).toFixed(2) + " " + (36 + rad * Math.sin(a)).toFixed(2);
            }
            return d + "Z";
        }
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Qt.rgba(0, 0, 0, 0.7); strokeWidth: 1
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: 0; y2: 72
                    GradientStop { position: 0; color: Qt.rgba(0.85, 0.95, 1, 0.55) }
                    GradientStop { position: 0.5; color: Qt.rgba(0.35, 0.55, 0.7, 0.5) }
                    GradientStop { position: 1; color: Qt.rgba(0.08, 0.2, 0.3, 0.7) }
                }
                PathSvg { path: avatar.hex(34) }
            }
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: 36; centerY: 50; focalX: 36; focalY: 60; centerRadius: 34
                    GradientStop { position: 0; color: Qt.lighter(Theme.accent, 1.2) }
                    GradientStop { position: 1; color: Qt.rgba(0.02, 0.08, 0.16, 1) }
                }
                PathSvg { path: avatar.hex(28) }
            }
        }
        Image {   // ~/.face when there is one, clipped to the inner hex by a mask-free trick: it is small and centred
            id: faceImg
            anchors.centerIn: parent
            width: 40; height: 40
            source: "file://" + root.face
            sourceSize: Qt.size(80, 80)
            fillMode: Image.PreserveAspectCrop
            visible: status === Image.Ready
            asynchronous: true
        }
        Text {
            anchors.centerIn: parent
            visible: faceImg.status !== Image.Ready
            text: root.user.charAt(0).toUpperCase()
            color: "white"
            font.family: Theme.display; font.pixelSize: Theme.ds(26)
            style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.5)
        }
        Shape {   // gloss cap
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: "transparent"; strokeWidth: -1
                fillGradient: LinearGradient {
                    x1: 0; y1: 8; x2: 0; y2: 36
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.5) }
                    GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0) }
                }
                startX: 14; startY: 30
                PathArc { x: 58; y: 30; radiusX: 22; radiusY: 20 }
                PathArc { x: 14; y: 30; radiusX: 22; radiusY: 6 }
            }
        }
    }

    Column {
        id: col
        anchors { left: parent.left; right: parent.right; top: avatar.bottom; topMargin: 8 }
        anchors.leftMargin: 10; anchors.rightMargin: 10
        spacing: 2

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.user
            color: Theme.fg
            font.family: Theme.display; font.pixelSize: Theme.ds(15); font.letterSpacing: Theme.dt(1)
        }
        Item { width: 1; height: 10 }

        component Place: Item {
            id: pl
            property string text: ""
            property string sub: ""
            signal activated()
            width: col.width; height: 34
            VistaGlass {
                anchors.fill: parent
                chamfer: 7
                tint: Qt.rgba(Theme.accent.r * 0.3, Theme.accent.g * 0.4, Theme.accent.b * 0.55, 0.4)
                glow: plMouse.pressed ? 1 : 0.6
                opacity: plMouse.containsMouse ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
            }
            Text {
                x: 12; anchors.verticalCenter: parent.verticalCenter
                text: pl.text
                color: Theme.fg
                font.family: Theme.ui; font.pixelSize: Theme.type.body; font.weight: Font.DemiBold
            }
            Text {
                anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter
                text: pl.sub
                color: Theme.dim
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1
            }
            MouseArea { id: plMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pl.activated() }
        }

        Place { text: root.user; sub: "HOME"; onActivated: root.run(["ultimit-data", root.home]) }
        Place { text: "Documents"; onActivated: root.run(["ultimit-data", root.home + "/Documents"]) }
        Place { text: "Pictures"; onActivated: root.run(["ultimit-data", root.home + "/Pictures"]) }
        Place { text: "Music"; onActivated: root.run(["ultimit-data", root.home + "/Music"]) }
        Place { text: "Downloads"; onActivated: root.run(["ultimit-data", root.home + "/Downloads"]) }
        Rectangle {
            width: parent.width; height: 1
            color: Theme.divider
            Rectangle { y: 1; width: parent.width; height: 1; color: Qt.rgba(1, 1, 1, 0.05) }
        }
        Item { width: 1; height: 4 }
        Place { text: "Store"; sub: "APPS"; onActivated: root.run(["ultimit-store"]) }
        Place { text: "Tasks"; sub: "PERF"; onActivated: root.run(["ultimit-tasks"]) }
        Place { text: "Settings"; onActivated: { root.done(); Config.openSettings(""); } }
    }

    // ---- power: glass buttons. Log out, Restart and Off arm on the first click ("Sure?") and act
    // on the second; arming one disarms the others. Same actions as Quick Settings (SysState), so
    // Log out / Restart save the open windows to reopen and Off does not.
    Column {
        id: power
        anchors { bottom: parent.bottom; bottomMargin: 14; horizontalCenter: parent.horizontalCenter }
        spacing: 6
        function disarmAll(keep) { for (const b of [outB, rebB, offB]) if (b !== keep) b.armed = false; }

        component PowerGem: Item {
            id: pg
            property string text: ""
            property color tone: Theme.accent
            property bool confirm: false
            property bool armed: false
            signal activated()
            width: 66; height: 30
            onArmedChanged: if (armed) power.disarmAll(pg)
            Timer { interval: 3000; running: pg.armed; onTriggered: pg.armed = false }
            VistaGlass {
                anchors.fill: parent
                chamfer: 8
                tint: Qt.rgba(pg.tone.r * 0.35, pg.tone.g * 0.35, pg.tone.b * 0.35, 0.55)
                glowColor: pg.armed ? Theme.warn : pg.tone
                glow: pg.armed ? 1 : (gm.containsMouse ? 0.85 : 0.3)
                Behavior on glow { NumberAnimation { duration: Config.dur(Theme.motion.base) } }
            }
            Text {
                anchors.centerIn: parent
                text: pg.armed ? "Sure?" : pg.text
                color: pg.armed ? Theme.warn : Theme.fg
                font.family: Theme.ui; font.pixelSize: Theme.type.label; font.weight: Font.DemiBold
            }
            MouseArea {
                id: gm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: { if (pg.confirm && !pg.armed) { pg.armed = true; return; } pg.armed = false; pg.activated(); }
            }
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 6
            PowerGem { text: "Lock"; enabled: SysState.lockAvailable; onActivated: { root.done(); SysState.lock(); } }
            PowerGem { text: "Sleep"; onActivated: { root.done(); SysState.suspend(); } }
            PowerGem { id: offB; text: "Off"; tone: "#ff5a4a"; confirm: true; onActivated: { root.done(); SysState.powerOff(); } }
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 6
            PowerGem { id: outB; text: "Log out"; width: 102; confirm: true; onActivated: { root.done(); SysState.logOut(); } }
            PowerGem { id: rebB; text: "Restart"; width: 102; confirm: true; onActivated: { root.done(); SysState.reboot(); } }
        }
    }
}
