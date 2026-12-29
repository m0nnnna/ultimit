// DesktopClockSection.qml - the optional clock on the wallpaper (components/DesktopClock.qml):
// on/off, weather line, position.
import QtQuick
import QtQuick.Layouts
import "../.."
import "../accessory"

ColumnLayout {
    id: root
    spacing: 14

    SectionLabel { text: "Desktop clock" }
    ToggleRow {
        Layout.fillWidth: true
        text: "Show a clock on the desktop"
        checked: Config.desktopClock
        onToggled: value => Config.desktopClock = value
    }
    ToggleRow {
        visible: Config.desktopClock && !Theme.vista
        Layout.fillWidth: true
        text: "Show the weather with it"
        checked: Config.desktopClockWeather
        onToggled: value => Config.desktopClockWeather = value
    }
    Chips {
        visible: Config.desktopClock
        Layout.fillWidth: true
        options: [{ id: "topleft", label: "Top left" }, { id: "center", label: "Center" }, { id: "bottomleft", label: "Bottom left" }]
        current: Config.desktopClockPos
        onPicked: id => Config.desktopClockPos = id
    }
    Text {
        visible: Config.desktopClock
        Layout.fillWidth: true; wrapMode: Text.WordWrap
        text: Theme.vista ? "Sits on the wallpaper, behind your windows. Vista already shows the weather in its own gadget."
                          : "Sits on the wallpaper, behind your windows. The weather appears once a forecast has loaded."
        color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label
    }
}
