pragma Singleton

// SettingsPages.qml - the Settings pages, in sidebar order: the window's sidebar and the launcher's
// search both read this list. `kw` is what people type to find a page (what is on it), comma separated.
import Quickshell

Singleton {
    readonly property var list: [
        { id: "appearance", n: "Appearance",   file: "AppearancePage.qml",  kw: "theme, skin, wallpaper, background, desktop clock, colours, colors, accent, fonts, effects, animations, glass, cursor, icons, dark mode, light mode, performance" },
        { id: "rail",       n: "Rail",         file: "RailPage.qml",        kw: "dock, taskbar, panel, pinned apps" },
        { id: "news",       n: "News",         file: "NewsPage.qml",        kw: "ticker, feeds, rss, headlines, weather" },
        { id: "display",    n: "Display",      file: "DisplayPage.qml",     kw: "monitor, screen, resolution, refresh rate, scale, rotation, main display" },
        { id: "windows",    n: "Windows",      file: "WindowsPage.qml",     kw: "snapping, tiling, layout, window sizes" },
        { id: "sound",      n: "Sound",        file: "SoundPage.qml",       kw: "audio, volume, speakers, headphones, microphone, output, input" },
        { id: "network",    n: "Network",      file: "NetworkPage.qml",     kw: "wi-fi, wifi, ethernet, internet, ip address, dns" },
        { id: "bluetooth",  n: "Bluetooth",    file: "BluetoothPage.qml",   kw: "pair, headset, controller, devices" },
        { id: "power",      n: "Power",        file: "PowerPage.qml",       kw: "battery, energy, sleep, suspend, lock screen, dim, lid, performance profile" },
        { id: "drivers",    n: "Drivers",      file: "DriversPage.qml",     kw: "graphics card, gpu, nvidia, amd, hardware" },
        { id: "input",      n: "Input",        file: "InputPage.qml",       kw: "keyboard, mouse, pointer speed, touchpad, keyboard layout, language, scrolling" },
        { id: "keys",       n: "Keys",         file: "KeysPage.qml",        kw: "shortcuts, keybindings, hotkeys" },
        { id: "defaults",   n: "Default apps", file: "DefaultAppsPage.qml", kw: "browser, open with, mail, file types" },
        { id: "discord",    n: "Discord",      file: "DiscordPage.qml",     kw: "rich presence, status" },
        { id: "datetime",   n: "Date & time",  file: "DateTimePage.qml",    kw: "clock, time zone, timezone, calendar" },
        { id: "users",      n: "Users",        file: "UsersPage.qml",       kw: "accounts, password, login, administrator" },
        { id: "updates",    n: "Updates",      file: "UpdatesPage.qml",     kw: "upgrade, system update, firmware, flatpak, version" },
        { id: "about",      n: "About",        file: "AboutPage.qml",       kw: "system information, version, specs, computer" }
    ]
}
