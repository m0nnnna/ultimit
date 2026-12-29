# Ultimit design handoff · December 29, 2026

## Resume here

The owner approved the current look. Keep both layouts. Use Claude Code Opus 5.6 for implementation and Codex for design decisions, diff review, screenshots and tests. Work in small passes with a stable checkout during each test run. Quickshell reloads live QML edits and can invalidate results. The changes are in source. No release or live session install was performed.

**Suggested next pass** — Follow [the desktop design roadmap](roadmap.md#03--settings-and-personalization): Settings and personalization, starting with the rail-only wording and the page search. Passes 01 and 02 are implemented and wait for review. Still open in them are a keyboard shortcut that focuses the dock, which is the owner's choice, and the hardware checks listed there.

## Design direction

The owner identified [fursonek/smooth](https://github.com/fursonek/smooth) as the interaction reference for the new bottom layout. Study its floating islands, tray overflow and per-monitor behavior. Use those ideas in native Ultimit QML and Wayland code. Retain the crystal wallpaper, cut corners, emblem, monochrome glyphs, bracketed labels, restrained highlights and original rail. Keep Vista's rounded glass. See [design plan and review](ultimit-upgrade.md), [surface rules](polish.md) and [original mockup](mockup.html).

## Where things stand

- Dock, DockIcon, Island and Pill under shell/components own the bar. Keep the dock mapped under fullscreen windows. Recreating it on close previously crashed the shell.
- docklayout.js decides which windows get an icon, share one or go behind the overflow button. It is pure and has a node test. The order of giving way is tray icons, grouping, slot width, app name, pill, overflow. A focus change moves no icon unless the focused window was hidden.
- DockUi.qml and DockPeek.qml are the window list. The picture is one still per highlighted row, taken through hyprland_toplevel_export_v1, which the compositor now offers (capture.c). A compositor without it leaves the app icon there.
- QuickSettings.qml has a fixed clock and power row with one of three views between them (`SysState.qsView`). The view switch sits on the side the panel is anchored to, so it does not move under the pointer when a view is taller. Now playing moved from the first page to Activity, which reuses flyout/PillFlyout.qml and only exists while it is shown, because the track position is polled. A tray icon's menu goes back to its icon on Escape, and closes everything on a click elsewhere.
- StoreJobs.qml receives real Store step percentages. It clears on disconnect. Keep unknown progress indeterminate. Steam downloads and shader compilation still need reliable data sources. Avoid guessing progress or adding idle polling.
- Launcher.qml, Search.qml and AppUsage.qml handle adaptive sizing, local frequent and recent items and timer previews. The desktop clock is optional under Settings → Appearance.
- Obsidian, Ember, Amethyst and Solaris extend the existing skins. Check the greeter and installed GTK, icon and cursor themes on a real session.
- Games supports optional controller navigation **only inside the focused library**. No OS navigation. Keep the input guard for simulated and physical devices. Session summaries and controller preferences live in Games.
- The compositor frame and motion changes need hardware frame-time, VRR and direct-scanout validation. Physical controller mappings, fractional scaling and keyboard accessibility remain review items.

## Recheck from the repository root

Run each headless devbox sequentially. Use a disposable profile with Foot selected for the pinned-window test. Let the startup authentication notification disappear before testing maximize and restore. It can cover the button even on the original build. Keep the Store fixture isolated from any real Store instance.

```sh
ninja -C compositor/build -j4
node shell/components/docklayout_test.js
ULTIMIT_BAR=dock bash scripts/test.sh shell_up timer timer_launcher dock_fullscreen store_pill store_crash games_pad gamemode
ULTIMIT_BAR=dock dbus-run-session -- bash scripts/test.sh dock_overflow dock_groups dock_keyboard dock_pins dock_busy
ULTIMIT_BAR=dock dbus-run-session -- bash scripts/test.sh qs_views qs_tab qs_keys qs_tray
ULTIMIT_BAR=split dbus-run-session -- bash scripts/test.sh qs_split
dbus-run-session -- bash scripts/test.sh qs_switch
ULTIMIT_BAR=split bash scripts/test.sh shell_up titlebar_buttons rail_pinned_windows timer_launcher store_crash
git diff --check
```

dock_busy and the qs_ scenarios add a fake tray and player, so they need the private bus and skip themselves on the live one. dock_pins and qs_switch write to shell.json, so give them a disposable HOME. Set ULTIMIT_DRY_RUN=1 for the qs_ scenarios: qs_keys arms Shut down once and lets it go.

Prior runs passed these scenarios across several sessions. Store uses fake Flatpak output and Games uses a dry-run fixture. See the review document for exact run IDs. Local captures under test-results are disposable. Recreate them on a fresh checkout.

## Resume prompt

Read docs/design/handoff.md and docs/design/ultimit-upgrade.md. Preserve the approved Smooth-inspired Ultimit direction. Have Claude Code Opus 5.6 implement the next focused pass and use Codex to verify it. Start with Settings and personalization (03) in docs/design/roadmap.md. Keep controller input inside Games.
