// DesktopClock.qml - the optional clock on the wallpaper (Settings > Appearance > Desktop clock):
// time, date and, when a forecast is loaded, the weather. Wallpaper.qml places it, under every
// window. Off by default, and not even created then.
//
// It repaints once a minute and stops while a fullscreen window covers its screen. It sits on a
// plate of the skin's panel colour, a little denser than a window (nothing blurs behind it), so
// the text keeps its contrast on any skin and over any picture.
import QtQuick
import Quickshell
import ".."

Item {
    id: root

    property bool live: true          // false while covered: the time holds
    property real screenWidth: 1600   // scales the digits

    // Vista's gadgets already carry the weather.
    readonly property bool weather: Config.desktopClockWeather && Weather.ok && !Theme.vista
    readonly property real u: Math.max(0.75, Math.min(1.1, screenWidth / 1600))
    readonly property int pad: Theme.space(5)

    width: Math.ceil(col.width) + 2 * pad
    height: Math.ceil(col.height) + 2 * Theme.space(4)

    SystemClock { id: clock; precision: SystemClock.Minutes; enabled: root.live }
    readonly property date now: clock.date

    Rectangle {
        id: plate
        anchors.fill: parent
        readonly property color fill: Qt.rgba(Theme.panel.r, Theme.panel.g, Theme.panel.b, Math.max(Theme.panel.a, 0.92))
        gradient: Gradient {
            GradientStop { position: 0; color: plate.fill }
            GradientStop { position: 1; color: Qt.darker(plate.fill, 1.04) }
        }
        Rectangle { width: parent.width; height: 1; color: Theme.hl }   // light from above
    }

    Column {
        id: col
        x: root.pad; y: Theme.space(4)
        width: Math.max(timeRow.width, dateRow.width, root.weather ? weatherRow.width : 0)
        spacing: Theme.space(1)

        Item {
            id: timeRow
            // Room for the widest time, so the plate keeps its size from 9:59 to 10:00.
            TextMetrics { id: widest; font: time.font; text: "00:00" }
            width: Math.ceil(Math.max(widest.advanceWidth, time.implicitWidth)) + Theme.space(2) + half.implicitWidth
            height: time.implicitHeight
            Text {
                id: time
                text: ((root.now.getHours() % 12) || 12) + ":" + String(root.now.getMinutes()).padStart(2, "0")
                color: Theme.fg
                font.family: Theme.display; font.pixelSize: Theme.ds(Math.round(60 * root.u)); font.features: Theme.tnum
            }
            Text {
                id: half
                anchors.left: time.right; anchors.leftMargin: Theme.space(2)
                anchors.baseline: time.baseline
                text: root.now.getHours() < 12 ? "AM" : "PM"
                color: Theme.dim
                font.family: Theme.mono; font.pixelSize: Theme.type.body; font.letterSpacing: 1.2
            }
        }

        Row {
            id: dateRow
            spacing: Theme.space(2)
            Text { text: "["; color: Theme.dim; font: dateText.font }
            Text {
                id: dateText
                text: Qt.formatDate(root.now, "dddd d MMMM").toUpperCase()
                color: Theme.fg
                font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1.6
            }
            Text { text: "]"; color: Theme.dim; font: dateText.font }
        }

        Row {
            id: weatherRow
            visible: root.weather
            topPadding: Theme.space(1)
            spacing: Theme.space(2)
            WeatherIcon {
                anchors.verticalCenter: tempText.verticalCenter
                kind: Weather.kind; size: Theme.icon.md; color: Theme.accent
            }
            Text {
                id: tempText
                text: Weather.tempFull
                color: Theme.fg
                font.family: Theme.mono; font.pixelSize: Theme.type.body; font.features: Theme.tnum
            }
            Text {
                anchors.baseline: tempText.baseline
                text: Weather.desc
                color: Theme.dim
                font.family: Theme.ui; font.pixelSize: Theme.type.body
            }
        }
    }
}
