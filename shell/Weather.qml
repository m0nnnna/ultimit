pragma Singleton

// Weather.qml - current weather for the bar item and the clock panel's weather card.
// apps/weather/weather.py (stdlib python) fetches Open-Meteo for a rough IP location (or
// ULTIMIT_WEATHER_LOCATION="lat,lon,Name") and keeps the last good result in
// ~/.cache/ultimit/weather.json, so there is a figure at login and while offline.
// Refreshes every 20 minutes (not in Game Mode) and whenever the panel opens and the data is old.
//   ok / stale   - have a figure / it is the cached one
//   kind         - clear | night | partly | cloud | fog | drizzle | rain | snow | storm
//   raining / snowing - drive the card's falling-drops animation
// Temperatures arrive in C and wind in km/h; `fahrenheit` (Config.weatherUnit: auto | c | f) converts.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool ok: false
    property bool stale: false
    property string error: ""
    property string place: ""
    property real tempC: 0
    property real feelsC: 0
    property real hiC: 0
    property real loC: 0
    property bool hasRange: false
    property int code: 0
    property bool isDay: true
    property real humidity: 0
    property real windKmh: 0
    property real precipMm: 0
    property int rainChance: -1
    property double updatedMs: 0
    property bool busy: false

    readonly property bool fahrenheit: Config.weatherUnit === "f" || (Config.weatherUnit !== "c" && Qt.locale().measurementSystem === Locale.ImperialUSSystem)

    function conv(c) { return Math.round(fahrenheit ? c * 9 / 5 + 32 : c); }
    readonly property string unitMark: fahrenheit ? "°F" : "°C"
    readonly property string temp: ok ? conv(tempC) + "°" : "--"
    readonly property string tempFull: ok ? conv(tempC) + unitMark : "--"
    readonly property string feels: ok ? conv(feelsC) + "°" : "--"
    readonly property string hi: ok && hasRange ? conv(hiC) + "°" : "--"
    readonly property string lo: ok && hasRange ? conv(loC) + "°" : "--"
    readonly property string wind: fahrenheit ? Math.round(windKmh * 0.621371) + " mph" : Math.round(windKmh) + " km/h"

    readonly property string kind: {
        const c = code;
        if (c === 0 || c === 1) return isDay ? "clear" : "night";
        if (c === 2) return "partly";
        if (c === 3) return "cloud";
        if (c === 45 || c === 48) return "fog";
        if (c >= 51 && c <= 57) return "drizzle";
        if ((c >= 61 && c <= 67) || (c >= 80 && c <= 82)) return "rain";
        if ((c >= 71 && c <= 77) || c === 85 || c === 86) return "snow";
        if (c >= 95) return "storm";
        return "cloud";
    }
    readonly property string desc: {
        switch (kind) {
        case "clear": return "Clear";
        case "night": return "Clear night";
        case "partly": return "Partly cloudy";
        case "cloud": return "Overcast";
        case "fog": return "Fog";
        case "drizzle": return "Drizzle";
        case "rain": return code >= 65 && code !== 80 || code === 82 ? "Heavy rain" : "Rain";
        case "snow": return "Snow";
        case "storm": return "Thunderstorm";
        }
        return "";
    }
    readonly property bool raining: ok && (kind === "drizzle" || kind === "rain" || kind === "storm")
    readonly property bool snowing: ok && kind === "snow"

    readonly property string cacheFile: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/ultimit/weather.json"
    readonly property string script: Quickshell.shellDir + "/apps/weather/weather.py"
    readonly property bool dryRun: Quickshell.env("ULTIMIT_DRY_RUN") === "1"

    function apply(txt) {
        let d = null;
        try { d = JSON.parse(txt); } catch (e) { d = null; }
        busy = false;
        if (!d || !d.ok) { error = d && d.error ? d.error : "helper failed"; return; }
        error = "";
        ok = true; stale = d.stale === true;
        place = d.place || "";
        tempC = d.temp; feelsC = d.feels; code = d.code; isDay = d.day;
        humidity = d.humidity; windKmh = d.wind; precipMm = d.precip;
        hasRange = d.hi !== null && d.lo !== null; hiC = d.hi ?? 0; loC = d.lo ?? 0;
        rainChance = d.rainChance ?? -1;
        updatedMs = Date.now();
    }

    function refresh() {
        if (busy || net.running) return;
        busy = true;
        net.command = ["python3", "-I", script, "--cache", cacheFile];
        net.running = true;
    }
    // Panel opened: refresh if the figure is more than 10 minutes old.
    function touch() { if (started && Date.now() - updatedMs > 10 * 60 * 1000) refresh(); }

    property bool started: false
    function start() {
        if (started) return;
        started = true;
        refresh();
    }

    Timer { interval: 20 * 60 * 1000; repeat: true; running: root.started && !Config.gameModeActive; onTriggered: root.refresh() }
    Process {
        id: net
        stdout: StdioCollector { onStreamFinished: root.apply(text) }
    }
}
