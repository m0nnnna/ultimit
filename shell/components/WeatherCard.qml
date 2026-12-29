// WeatherCard.qml - the detailed weather block in the clock panel (QuickSettings.qml): glyph, big
// temperature, conditions, feels-like / high-low / humidity / wind / rain chance, and a small rain
// (or snow) animation behind it while it is raining (snowing) and the panel is up.
// Click the unit label to flip C / F. Data: Weather.qml.
import QtQuick
import ".."

Item {
    id: card
    property bool active: false   // the panel is open
    height: Theme.space(30)

    Rectangle { anchors.fill: parent; color: Theme.field }
    RainLayer {
        anchors.fill: parent
        visible: Weather.raining || Weather.snowing
        snow: Weather.snowing
        running: card.active && visible && Config.motion && !Config.fxLight && !Config.desktopPaused
        opacity: Weather.kind === "drizzle" ? 0.6 : 1
    }

    WeatherIcon {
        id: ico
        x: Theme.space(3); y: Theme.space(3)
        size: 40
        kind: Weather.kind
        color: Theme.accent
    }
    Column {
        anchors { left: ico.right; leftMargin: Theme.space(3); top: parent.top; topMargin: Theme.space(2) }
        Text {
            text: Weather.ok ? Weather.tempFull : (Weather.error !== "" ? "No data" : "Loading")
            color: Theme.fg
            font.family: Theme.ui; font.weight: Font.DemiBold; font.pixelSize: Theme.type.head; font.features: Theme.tnum
        }
        Text {
            text: Weather.ok ? Weather.desc : (Weather.error !== "" ? Weather.error : "")
            color: Theme.dim
            font.family: Theme.ui; font.pixelSize: Theme.type.body
        }
    }
    Text {   // place + unit toggle, top right
        anchors { right: parent.right; rightMargin: Theme.space(3); top: parent.top; topMargin: Theme.space(3) }
        text: (Weather.place !== "" ? Weather.place + "  ·  " : "") + (Weather.stale ? "offline  ·  " : "") + (Weather.fahrenheit ? "°F" : "°C")
        color: um.containsMouse ? Theme.accent : Theme.dim
        font.family: Theme.mono; font.pixelSize: Theme.type.label; font.letterSpacing: 1
        MouseArea {
            id: um
            anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: Config.weatherUnit = Weather.fahrenheit ? "c" : "f"
        }
    }
    Row {   // detail strip along the bottom
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Theme.space(3) }
        readonly property var cells: [
            { w: .16, k: "Feels", v: Weather.feels },
            { w: .26, k: "High / low", v: Weather.hi + " / " + Weather.lo },
            { w: .21, k: "Humidity", v: Weather.ok ? Math.round(Weather.humidity) + "%" : "--" },
            { w: .21, k: "Wind", v: Weather.ok ? Weather.wind : "--" },
            { w: .16, k: "Rain", v: Weather.rainChance >= 0 ? Weather.rainChance + "%" : "--" }
        ]
        Repeater {
            model: parent.cells
            delegate: Column {
                required property var modelData
                width: parent.width * modelData.w
                Text { text: modelData.v; color: Theme.fg; font.family: Theme.mono; font.pixelSize: Theme.type.label; font.features: Theme.tnum; elide: Text.ElideRight; width: parent.width }
                Text { text: modelData.k; color: Theme.dim; font.family: Theme.ui; font.pixelSize: Theme.type.label; elide: Text.ElideRight; width: parent.width }
            }
        }
    }
}
