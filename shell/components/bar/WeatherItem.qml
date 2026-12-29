// WeatherItem.qml - top bar: the weather glyph and current temperature (Weather.qml). Hidden until
// the first figure arrives. Click opens the clock + quick settings panel on Activity, whose weather card has the detail.
import QtQuick
import "../.."
import ".."

BarButton {
    id: wx
    visible: Weather.ok
    name: "Weather: " + Weather.desc + ", " + Weather.tempFull + ". Opens the clock panel"
    tip: Weather.desc.toUpperCase() + "  " + Weather.tempFull + (Weather.place !== "" ? "\n" + Weather.place.toUpperCase() : "") + (Weather.stale ? "  (OFFLINE)" : "")
    lit: SysState.qsOpen && SysState.qsView === "activity"
    width: visible ? row.implicitWidth + 20 : 0
    onClicked: SysState.toggleQsView("activity")
    Row {
        id: row
        anchors.centerIn: parent
        spacing: Theme.space(1)
        WeatherIcon {
            anchors.verticalCenter: parent.verticalCenter
            kind: Weather.kind; size: Theme.icon.sm
            color: wx.lit ? Theme.accent : Theme.fg
            opacity: Weather.stale ? 0.55 : 1
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Weather.temp
            color: wx.lit ? Theme.accent : Theme.fg
            font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 0.8
            font.features: Theme.tnum
        }
    }
}
