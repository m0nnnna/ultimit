// ClockItem.qml - top bar: the time (hours:minutes). The date is the hover tooltip. Click opens the
// clock + quick settings panel (QuickSettings.qml); it is the last item of the bar.
import QtQuick
import QtQuick.Shapes
import Quickshell
import "../.."
import ".."

BarButton {
    id: clk
    readonly property var days: ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
    function p2(n) { return String(n).padStart(2, "0"); }
    SystemClock { id: clock; precision: SystemClock.Minutes }
    readonly property date now: clock.date
    readonly property string timeText: ((now.getHours() % 12) || 12) + ":" + p2(now.getMinutes()) + " " + (now.getHours() < 12 ? "AM" : "PM")
    readonly property string dateText: now.getFullYear() + "." + p2(now.getMonth() + 1) + "." + p2(now.getDate()) + " " + days[now.getDay()]
    name: "Clock: " + timeText + ", " + dateText + ". Opens quick settings"
    tip: dateText
    lit: SysState.qsOpen
    width: clockText.implicitWidth + 24 + 14
    onClicked: SysState.toggleQs()
    Text {
        id: clockText
        anchors.verticalCenter: parent.verticalCenter
        x: Math.round((parent.width - 14 - implicitWidth) / 2)
        text: clk.timeText
        color: clk.lit ? Theme.accent : Theme.fg
        Behavior on color { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.8
        font.features: Theme.tnum
    }
    // small chevron: there is a whole panel behind the time (calendar of toggles, sound, power ...)
    Shape {
        id: hint
        width: 8; height: 5
        anchors { left: clockText.right; leftMargin: 6; verticalCenter: parent.verticalCenter; verticalCenterOffset: 1 }
        rotation: clk.lit ? 180 : 0
        Behavior on rotation { NumberAnimation { duration: Config.dur(Theme.motion.base); easing.type: Theme.easeBase } }
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            fillColor: "transparent"; strokeWidth: 1.4
            strokeColor: clk.lit ? Theme.accent : Theme.dim
            capStyle: ShapePath.RoundCap; joinStyle: ShapePath.MiterJoin
            Behavior on strokeColor { ColorAnimation { duration: Config.dur(Theme.motion.fast); easing.type: Theme.easeFast } }
            startX: 0.7; startY: 0.7
            PathLine { x: 4; y: 4.2 }
            PathLine { x: 7.3; y: 0.7 }
        }
    }
}
