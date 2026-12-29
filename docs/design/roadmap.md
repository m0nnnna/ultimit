# Ultimit desktop design roadmap

December 29, 2026 · [Project roadmap](../roadmap.md) · [Design rules](polish.md) · [Implementation notes](ultimit-upgrade.md)

**Next up is Settings and personalization (03).** Quick Settings now has Quick, Activity and Tray views with the power row always in sight. The dock pass is done: windows are grouped by application when space runs short, and what still does not fit goes behind an overflow button. At 1280 × 720 with the default pins, a long app name, music, a countdown and fourteen tray items, fifteen separate apps show as twelve icons plus a button for three.

The numbered passes give a suggested order. Unchecked items are proposals. Reuse existing features and validate each change before moving on.

## Completed in the December review

- [x] Move excess tray icons behind a +N button in Quick Settings. Support arrow keys and activation. With fourteen tray items and five extra windows, the test showed +14 at 1280, all icons at 1920 and two icons plus +12 at 1920 scaled to 125%.
- [x] Let the left pill give up its 200 px reservation when windows need space. Hide artwork, then playback controls, keeping the countdown readable. Restore the controls when windows close.
- [x] Check the secondary dock and split layout. Headless tests passed for shell startup, timer controls, launcher timers, Store progress, fullscreen recovery and split titlebar controls. Volume feedback still needs an audio device.

## 01 · Finish the dock

- [x] Group windows by application under pressure. Pins and the focused window stay visible. A group, or a pin with several windows, opens a list of titles with a still picture of the highlighted window.
- [x] Put remaining windows behind an overflow control distinct from the tray count: a window stack with a number. Pointer, wheel and keyboard work, and Escape returns the focus to where it came from.
- [x] Allow drag reordering of pins. Ctrl+Left and Ctrl+Right do the same on a focused pin.
- [x] Repeat the 5–15 window test in both directions, with one app and with separate apps (`dock_overflow`, `dock_groups`, `dock_busy`). Every window stays reachable, no hit targets overlap and the dock stays mapped through fullscreen.
- [ ] Choose a shortcut that gives the dock the keyboard. Today that takes a click in the bar or `qs ipc call dock focus`.
- [ ] Check previews and dragging on hardware: NVIDIA buffers, a high-DPI window and a touchpad.

## 02 · Quick Settings

At 720p, opening the overflow tray used to push everyday controls below the visible area without a clear scroll cue. Now only the view between the clock and the power row scrolls, and Quick fits at 1280 × 720 with battery, output device and microphone.

- [x] Quick, Activity and Tray views. +N opens Tray, the bar's weather opens Activity, the time opens Quick. Activity has the player, Store's job, the timer and the weather. Tray names its icons and is only there while some do not fit in the bar.
- [x] A faded edge with a chevron and a position mark show that a view goes on. Every control in the panel can be reached with Tab and scrolls into view. Escape, menus, attention marks, disappearing icons and a live switch between dock and rail are tested (`qs_views`, `qs_tab`, `qs_keys`, `qs_tray`, `qs_split`, `qs_switch`).
- [ ] Check on hardware: a real Wi-Fi list with its password field, a backlight slider, a touchpad, and tray apps that draw their own menu.

## 03 · Settings and personalization

- [ ] Replace rail-only wording in the bottom layout with “Dock & Rail” and layout-specific instructions. Add search using the launcher's page keywords.
- [ ] Group the eighteen existing pages by task. Start with Personalization, System, Devices, Connectivity, Applications, Accessibility and Administration. Keep existing page links working.
- [ ] Preview wallpaper, accent, fonts and pins on a miniature desktop. Offer per-section resets and identify changes that need a new session.

## 04 · Launcher

- [ ] Surface frequent apps, recent documents and the last played game. Make local history optional and clearable.
- [ ] Make existing file, window, Settings, calculation and timer searches discoverable. Explore optional prefixes for commands, games, files, calculations, media and maintenance. Preserve ordinary search and confirmation for disruptive actions.

## 05 · Window overview

- [ ] Reuse grouped-window previews in a searchable overview. Include minimized windows, keyboard selection, close actions and moving windows between monitors.
- [ ] Show focus brackets, restore focus on cancel and stop preview updates when dismissed. Check reduced motion and fullscreen performance.

## 06 · Games and performance

- [ ] Separate playable titles from tools and emulators. A fresh profile counted ProtonPlus as its only title. Keep tools available and let users correct classifications.
- [ ] Add Continue playing, favorites, collections, installed and hidden filters. Refine selected artwork, launch action, compatibility indicators, playtime and session summaries.
- [ ] Explore per-game performance profiles and an optional MangoHud overlay with minimal, detailed and frame-time views. Use measured telemetry, respect capture preferences where supported and keep disabled overlays idle.
- [ ] Show installation and update progress only from reliable sources. Keep controller navigation inside the focused Games library.

## 07 · Activity center and notifications

- [ ] Open ongoing and completed tasks from the pill. Combine supported downloads, transfers, Store installs, updates, background jobs, timers and media. Offer only actions the underlying job supports.
- [ ] Group existing notification history by app, show unread state and offer a post-game summary. Avoid covering active titlebar controls. Test startup notifications during maximize and restore.

## 08 · DATA

- [ ] Design Home around common folders, drives, storage use and recent files. Improve breadcrumbs and empty states.
- [ ] Explore a collapsible information and preview pane, optional dual panes and file transfers in Activity.

## 09 · Accessibility and sign-in

- [ ] Audit keyboard access, focus visibility, contrast, text scaling independent of display scale, interface density and reduced motion. Make built-in shortcuts browsable alongside custom bindings.
- [ ] Match the lock screen's Caps Lock feedback on the greeter and show the active keyboard layout. Verify error feedback without relying on color or motion.

## 10 · Desktop profiles and widgets

- [ ] Prototype opt-in profiles for Gaming, Work, Studio, Minimal and Showcase. Preview changes to pins, layout, displays, effects and notifications and provide a way back.
- [ ] Extend the optional clock with movable, lockable widgets for system load, media, weather, calendar, games, downloads, storage and notes. Keep the wallpaper clear by default and suspend hidden work.

## 11 · Advanced window management

- [ ] Add a visual snap selector at screen edges and the maximize button. Explore ultrawide layouts, saved arrangements and restoring window positions.
- [ ] Investigate optional virtual desktops separately in the compositor. Define monitor behavior, focus, window movement and fullscreen rules before adding workspace controls.

## 12 · Consistency and release review

- [ ] Check empty states, terminology, scroll cues, type, accent and motion across native apps, launcher, notifications, greeter and installer. Explore a dismissible first-run tour.
- [ ] Preserve the crystal wallpaper, cut corners, monochrome glyphs, bracketed labels, restrained highlights, original rail and Vista's rounded glass.
- [ ] Compare dock and split at 1280 and 1920, 100% and 125%, on primary and secondary outputs. Include light skins, Vista, native and XWayland windows, keyboard-only use and a physical controller.
- [ ] Check installed themes, audio feedback, real GPU frame times, VRR and direct scanout on hardware. Record missing coverage separately from passed tests.
