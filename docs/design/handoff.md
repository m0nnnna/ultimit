# Ultimit design handoff · December 28, 2026

## Resume here

The owner approved the current look. Keep both layouts. Use Claude Code Opus 5.6 for implementation and Codex for design decisions, diff review, screenshots and tests. Work in small passes with a stable checkout during each test run. Quickshell reloads live QML edits and can invalidate results. The changes are in source. No release or live session install was performed.

**Suggested next pass** — Follow [the desktop design roadmap](roadmap.md#01--finish-the-dock). Tray overflow and the adaptive pill are implemented. At 1280 × 720 with default pins, a long app name, music, a timer and fourteen tray icons, twelve extra windows fit. The thirteenth overlaps the status area. Test through fifteen windows and back, keeping the focused window visible and every window reachable. Compare 1920 at 100% and 125% and check the secondary monitor.

## Design direction

The owner identified [fursonek/smooth](https://github.com/fursonek/smooth) as the interaction reference for the new bottom layout. Study its floating islands, tray overflow and per-monitor behavior. Use those ideas in native Ultimit QML and Wayland code. Retain the crystal wallpaper, cut corners, emblem, monochrome glyphs, bracketed labels, restrained highlights and original rail. Keep Vista's rounded glass. See [design plan and review](ultimit-upgrade.md), [surface rules](polish.md) and [original mockup](mockup.html).

## Where things stand

- Dock, DockIcon, Island and Pill under shell/components own the bar. Keep the dock mapped under fullscreen windows. Recreating it on close previously crashed the shell.
- StoreJobs.qml receives real Store step percentages. It clears on disconnect. Keep unknown progress indeterminate. Steam downloads and shader compilation still need reliable data sources. Avoid guessing progress or adding idle polling.
- Launcher.qml, Search.qml and AppUsage.qml handle adaptive sizing, local frequent and recent items and timer previews. The desktop clock is optional under Settings → Appearance.
- Obsidian, Ember, Amethyst and Solaris extend the existing skins. Check the greeter and installed GTK, icon and cursor themes on a real session.
- Games supports optional controller navigation **only inside the focused library**. No OS navigation. Keep the input guard for simulated and physical devices. Session summaries and controller preferences live in Games.
- The compositor frame and motion changes need hardware frame-time, VRR and direct-scanout validation. Physical controller mappings, fractional scaling and keyboard accessibility remain review items.

## Recheck from the repository root

Run each headless devbox sequentially. Use a disposable profile with Foot selected for the pinned-window test. Let the startup authentication notification disappear before testing maximize and restore. It can cover the button even on the original build. Keep the Store fixture isolated from any real Store instance.

```sh
ninja -C compositor/build -j4
ULTIMIT_BAR=dock bash scripts/test.sh shell_up timer timer_launcher dock_fullscreen store_pill store_crash games_pad gamemode
ULTIMIT_BAR=split bash scripts/test.sh shell_up titlebar_buttons rail_pinned_windows timer_launcher store_crash
git diff --check
```

Prior runs passed these scenarios across several sessions. Store uses fake Flatpak output and Games uses a dry-run fixture. See the review document for exact run IDs. Local captures under test-results are disposable. Recreate them on a fresh checkout.

## Resume prompt

Read docs/design/handoff.md and docs/design/ultimit-upgrade.md. Preserve the approved Smooth-inspired Ultimit direction. Have Claude Code Opus 5.6 implement the next focused pass and use Codex to verify it. Start with window grouping and overflow in docs/design/roadmap.md. Keep controller input inside Games.
