//@ pragma Env __NV_DISABLE_EXPLICIT_SYNC=1
// ^ NVIDIA's Wayland library keeps every buffer release event (~224 bytes a frame) when explicit sync is on: this
//   shell grew ~150 MB an hour on three screens. Fixed upstream in NVIDIA/egl-wayland2 PR 56, not released as of
//   2026-12. Only for the shell, its app windows (*-shell.qml) and the greeter; quickshell does not pass it on to
//   the programs it starts, so games keep explicit sync.
// shell.qml - entry point for the Ultimit desktop shell.
// Run with:  qs -p /path/to/ultimit/shell
// One set of panels is created per screen.
import QtQuick
import Quickshell
import Quickshell.Io
import "components"
import "apps/settings"
import "apps/games"
import "apps/data"
import "apps/calc"
import "apps/polkit"
import "apps/agents"
import "apps/clipboard"
import "apps/vault"

ShellRoot {
    Component.onCompleted: { GameMode.init(); Countdown.init(); AppUsage.init(); StoreJobs.init(); }   // Game Mode watcher, the timer and STORE's progress, with their IPC (qs ipc call gamemode | timer | storejobs ...)
    Persist { id: persist }                              // ~/.config/ultimit/shell.json
    Boot { settingsReady: persist.ready }                // boot overlay (startup + on demand)
    SettingsWindow {}                                    // Settings window (replaces Accessory; rail ACCESSORY button)
    LockScreen {}                                        // session lock, idle dim/lock/suspend, lock on sleep
    BatteryWatch {}                                      // low-battery warnings (20/10/5%)
    CrashNotice {}                                       // "Ultimit crashed" once after a compositor crash
    UpdateWatch {}                                       // "Ultimit 0.x is out" once per new release
    Polkit {}                                            // polkit authentication agent + dialog
    Agents {}        // Bluetooth pairing / Wi-Fi & VPN password prompts (bin/ultimit-agents)
    DataWindow {}    // DATA file manager (ultimit-data, qs ipc call data open <path>)
    CalcWindow {}    // CALC calculator (ultimit-calc, qs ipc call calc toggle|open|close)
    GamesWindow {}   // Ultimit Games app (toggle: qs ipc call games toggle)

    // Menus and flyouts cover only their own screen and keep the keyboard, so the compositor says
    // when a shortcut ran or a click landed on another screen; close them all. "keep" is the panel
    // that shortcut toggles itself (Super tap, Super+V, Super+/).
    Connections {
        target: AltTabState
        function onDismiss(keep) {
            FlyoutState.close(); SysState.closeQs(); TrayUi.close(); BarUi.closeAppMenu();
            Config.closeMenu(); Pins.closeMenu(); WindowUi.closeMenu(); DockUi.close();
            if (keep !== "launcher") Config.closeLauncher();
            if (keep !== "clipboard") Clipboard.open = false;
            if (keep !== "vaultfill") VaultFill.open = false;
            if (keep !== "shortcuts") Config.shortcutsOpen = false;
        }
    }

    IpcHandler {
        target: "launcher"
        function toggle(): void { Config.toggleLauncher(""); }
        function open(): void { Config.openLauncher(""); }
        function close(): void { Config.closeLauncher(); }
    }

    IpcHandler {   // desktop picture: qs ipc call wallpaper set <file> [fill|fit|stretch|center] | shards | get
        target: "wallpaper"
        function set(path: string, fit: string): string {
            if (!path.startsWith("/")) return "error: give an absolute path";
            Config.wallpaper = path;
            if (Config.wallpaperFits.indexOf(fit) >= 0) Config.wallpaperFit = fit;
            return "ok";
        }
        function shards(): void { Config.wallpaper = ""; }
        function get(): string { return JSON.stringify({ wallpaper: Config.wallpaper, fit: Config.wallpaperFit }); }
    }

    IpcHandler {   // photo frames on the desktop: qs ipc call frames add <file> [screen] | list | lock <id> | unlock <id> | remove <id>
        target: "frames"
        function add(path: string, screen: string): string {
            if (!Frames.isMedia(path)) return "error: give the absolute path of a picture or video";
            return Frames.add(path, screen, -1, -1);
        }
        function list(): string { return JSON.stringify(Frames.list); }
        function lock(id: string): string { return Frames.setLocked(id, true) ? "ok" : "error: no such frame"; }
        function unlock(id: string): string { return Frames.setLocked(id, false) ? "ok" : "error: no such frame"; }
        function remove(id: string): string { return Frames.remove(id) ? "ok" : "error: no such frame"; }
    }

    IpcHandler {   // your own accent on every skin: qs ipc call accent set <#rrggbb> | reset | get
        target: "accent"
        function set(hex: string): string {
            const v = hex.startsWith("#") ? hex : "#" + hex;
            if (!Theme.validAccent(v)) return "error: give a colour as #rrggbb";
            Theme.accentOverride = v.toLowerCase();
            return "ok";
        }
        function reset(): void { Theme.accentOverride = ""; }
        function get(): string { return Theme.accentOverride === "" ? "skin" : Theme.accentOverride; }
    }

    IpcHandler {   // mouse cursor style: qs ipc call cursor set lit|izy|shard|classic | get
        target: "cursor"
        function set(style: string): string {
            if (["lit", "izy", "shard", "classic"].indexOf(style) < 0) return "error: lit, izy, shard or classic";
            Config.cursorStyle = style;   // Persist saves it; install-cursors.sh applies at next login
            return "ok";
        }
        function get(): string { return Config.cursorStyle; }
    }

    IpcHandler {   // skin: qs ipc call skin set <name> | get | list | auto on|off|get
        target: "skin"
        function set(name: string): string {
            if (!(name in Theme.skins)) return "error: one of " + Object.keys(Theme.skins).join(", ");
            Theme.skin = name;
            return "ok";
        }
        function get(): string { return Theme.skin; }
        function list(): string { return Object.keys(Theme.skins).join("\n"); }
        function auto(mode: string): string {   // day/night switching (Settings > Appearance)
            if (mode === "on" || mode === "off")
                Theme.skinAuto = Theme.cleanAuto(Object.assign({}, Theme.skinAuto, { enabled: mode === "on" }));
            const a = Theme.skinAuto;
            return (a.enabled ? "on" : "off") + " " + a.day + " " + a.dayStart + " / " + a.night + " " + a.nightStart;
        }
    }

    IpcHandler {   // font set: qs ipc call fontset set hud|neo|clean | get | list
        target: "fontset"
        function set(name: string): string {
            if (!(name in Theme.fontSets)) return "error: one of " + Object.keys(Theme.fontSets).join(", ");
            Theme.fontSet = name;
            return "ok";
        }
        function get(): string { return Theme.fontSet; }
        function list(): string { return Object.keys(Theme.fontSets).join("\n"); }
    }

    IpcHandler {   // keyboard shortcut sheet: qs ipc call shortcuts toggle | open | close
        target: "shortcuts"
        function toggle(): void { Config.shortcutsOpen = !Config.shortcutsOpen; }
        function open(): void { Config.shortcutsOpen = true; }
        function close(): void { Config.shortcutsOpen = false; }
    }

    IpcHandler {
        target: "toasts"
        function show(title: string, message: string): void { Toasts.show(title, message); }
        function notify(title: string, message: string): void { Toasts.show(title, message); }
    }

    IpcHandler {   // rail pins: qs ipc call rail pin <desktopId|builtin> | unpin <id> | list
        target: "rail"
        function pin(spec: string): string { return Pins.pinSpec(spec); }
        function unpin(id: string): string { return Pins.unpin(id) ? "ok" : (Pins.isLocked(id) ? "error: locked" : "error: not pinned"); }
        function list(): string { return JSON.stringify(Pins.specs.map(p => p.id)); }
    }

    IpcHandler {   // top bar: qs ipc call bar refresh (re-read the main display after `ultimitctl primary`) | state
        target: "bar"
        function refresh(): void { Config.refreshPrimary(); }
        function state(): string { return JSON.stringify({ primary: Config.primaryScreen, screens: Quickshell.screens.map(s => s.name), covered: Config.coveredScreens, revealed: BarUi.revealed, slide: BarUi.slide, pill: BarUi.pill }); }
    }

    IpcHandler {   // news ticker: qs ipc call feeds refresh | list
        target: "feeds"
        function refresh(): void { Feeds.refresh(); }
        function list(): string { return JSON.stringify(Feeds.shown); }
        function open(url: string): string { return Feeds.open(url) ? "ok" : "refused"; }
    }

    Variants {
        model: Quickshell.screens

        Scope {
            id: scope
            required property var modelData

            Wallpaper   { screen: scope.modelData }   // background layer (+ wordmark)
            // rail: every display, or the main one only (Config.barsOn)
            Rail        { screen: scope.modelData; visible: !Config.dock && Config.showsBars(scope.modelData.name) }   // top layer, left, exclusive zone
            // top bar (app menu, news ticker, status, tray, time): the main display only, so the ticker
            // crawl runs once. Created after the rail on purpose: the compositor lays out the newest
            // layer surface first, so the bar spans the full width and the rail sits under it.
            TopBar      { screen: scope.modelData }   // top layer, top, exclusive zone
            // the one-bar layout (Config.dock) instead of the two above
            LazyLoader  { active: Config.dock; Dock { screen: scope.modelData } }
            LazyLoader  { active: Config.dock; DockPeek { screen: scope.modelData; screenName: scope.modelData.name } }   // overlay, the bottom bar's window list
            Launcher    { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, app launcher (rail emblem)
            ContextMenu { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, desktop right-click menu
            RailMenu    { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, rail button right-click menu
            WindowPopups { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, rail window tooltip + menu
            OsdOverlay  { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, volume/brightness OSD
            AppMenu     { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, top bar app-name menu
            TrayMenu    { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, tray item menu
            TrayAppCatcher { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, outside-click catcher for app-drawn tray menus
            ToastOverlay { screen: scope.modelData; screenName: scope.modelData.name }  // overlay, top-right toasts
            Flyout      { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, tray icon flyouts
            AltTab      { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, Alt+Tab window switcher (compositor-driven)
            QuickSettings { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, status-block popover
            ClipboardPanel { screen: scope.modelData; screenName: scope.modelData.name }  // overlay, Super+V clipboard history
            VaultFillPanel { screen: scope.modelData; screenName: scope.modelData.name }  // overlay, Super+P vault fill
            VaultKeyPanel { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, passkey "touch the key" prompt
            ShortcutSheet { screen: scope.modelData; screenName: scope.modelData.name }   // overlay, Super+/ keyboard shortcuts
        }
    }
}
