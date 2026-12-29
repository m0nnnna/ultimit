# Ultimit design upgrade

Claude Code (Opus 5.6) implements one pass per request. Codex reviews the diff, screenshots and test results before advancing. Return changed paths, test evidence, capture paths and unresolved issues. Leave changes uncommitted. Preserve all existing edits including the mapped dock surface, inSight handling and scripts/test/49_dock.sh. Work in the checkout only. Avoid live desktop changes.

Read docs/design/polish.md, docs/design/mockup.html, shell/Theme.qml and the relevant components first. Keep the original rail as default, the emblem, custom glyphs, crystal wallpaper, hex grid, bracketed type and Vista styling. Use shared tokens. Light comes from above. Keep motion quiet at rest and respect effects levels. Avoid new continuous rendering or blur passes. Protect fullscreen performance.

## 1 • Bottom bar and materials

Start in Island.qml, Dock.qml and DockIcon.qml. Establish a smoked crystal surface with a fine upper highlight, slight vertical darkening and a restrained glint at the cut corner. Keep clear space between maximized windows and islands. Make the central dock the strongest element. Frame the home emblem, separate it from pins, and use a small lift and bracketed tooltip on hover. Use dim diamond marks for running windows, a translucent plate and bright baseline for focus. Preserve counts, keyboard focus, badges, launch feedback and hit areas. Keep application identity legible on the left, simplify tray spacing and use stable mono clock digits on the right. Preserve tray actions. Verify with long app names, many windows and multiple tray items.

## 2 • Dynamic pill

Prioritize timer digits and transport controls. Measure available space after fixed controls. Hide artist before truncating title and collapse to recognizable artwork or glyph before a few letters remain. Keep full information in the expanded panel. Integrate playback progress and timer ring, distinguish paused and expired states, and restore prior content after volume changes. Animate width independently of content. Use actual reported data only for optional download and game events.

## 3 • Launcher and typography

Show useful frequent apps, recent items where available and system actions while idle. Fit height to results up to a scroll limit. Keep the input anchored while typing. Give timer commands a preview with duration, adjustments and Enter to start. Verify keyboard navigation, Escape, empty results and both layouts.

## 4 • Frames and motion

Refine active corner brackets, title controls and drawing animation. Target 100 ms hover, 140 ms dock, 120 ms focus, 200 ms panels, 240/160 ms window open/close and 280 ms workspace transitions. Respect reduced effects. Test native and XWayland apps.

## 5 • Desktop and skins

Add an optional desktop clock with date and available weather behind windows. Preserve existing preferences. Explore Frostbite, Obsidian, Ember, Amethyst, Verdant, Solaris and Vista using shared skin tokens. Check light and dark contrast before extending the palette.

## 6 • Games

Use real launch and session data for optional game mode feedback and post-game summary. Refine library artwork and controller navigation. Verify fullscreen, direct scanout and idle cost before accepting performance claims.

## Review gate for each pass

Capture comparable before and after views at 1280 and 1920 widths, plus a scaled display when available. Include idle, keyboard focus, hover, busy dock, timer with music and launcher. Inspect for clipped text, collisions, contrast and stable alignment. Check rail and Vista separately. Report missing coverage.

Run git diff --check and the relevant headless scenarios. Run devboxes sequentially.

    ULTIMIT_BAR=dock bash scripts/test.sh shell_up timer_launcher dock_fullscreen
    ULTIMIT_BAR=split bash scripts/test.sh shell_up timer_launcher

Consult bash scripts/test.sh --list for additional affected scenarios. Treat skipped tests separately.

## Implementation review

Claude Code Opus 5.6 implemented the six passes in this checkout. Codex verified the compositor build, the GTK, icon and cursor generators for the four added skins, 51 Python tests and the headless runs below. These are local development captures under test-results.

| Run | Evidence |
| --- | --- |
| 20261227-220712 | Dock startup, countdown, launcher timer, fullscreen recovery and Game Mode passed |
| 20261227-220902 | Solaris rail startup, window buttons, pinned windows and launcher timer passed with Foot selected and startup notifications cleared |
| 20261227-220035 | Amethyst desktop clock and dual displays at 1280 and 1920 pixels |
| 20261227-220653 | Ember library with Steam fixtures, simulated controller navigation and empty search |

For the rail test, select Foot in the disposable profile. The test looks for that specific app ID. With boot disabled, delay title-bar clicks until any top-right authentication warning has disappeared. It can cover the maximized restore button on the original build too.

Outstanding checks include physical controller mappings, fractional scale, actual GPU frame timings, direct scanout and an installed greeter. The compact pill covers media, timer, news, notifications, volume and Store installs. Store progress still needs its headless run (`ULTIMIT_BAR=dock bash scripts/test.sh store_pill store_crash`). Game compilation telemetry remains future work. There is no workspace switcher to animate.

## Store and Games follow-up

Controller navigation stays inside the focused Games library. Physical and simulated inputs share the same visibility, focus, lock and preference checks. The option is labeled “Controller in this library”.

The 20261227-221930 dock run passed shell startup, timer entry, Store progress, Store crash recovery, fullscreen recovery and controller focus tests. The 20261227-222005 split run passed startup and Store crash recovery. Store tests use a simulated Flatpak executable. Controller tests use simulated input in an isolated library.
