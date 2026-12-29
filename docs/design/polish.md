# Polish pass: the rules

Goal: the finish of a well-made desktop (consistent light, clear layers, few lines, calm type,
one motion language) without losing Ultimit's look: square corners, glass, accent lines, mono
labels, corner brackets (on what has focus).

Every value below lives in `shell/Theme.qml` (mirrored in `greeter/Theme.qml` and
`compositor/src/theme.h` via `chromeArgs`). Components use the tokens; literals are a bug.

## 1. Light comes from above

- Every L1 surface gets a **top highlight**: a 1 px line on its top edge, skin `edge` colour at
  `hl` alpha (dark skins .14, light skins .55), fading to 0 over the outer 15 % of the width.
- L1 fills carry a **soft vertical sheen**: fill colour at the top, 4 % darker at the bottom.
- No other strokes on L1. The bottom and sides are defined by shadow.

### Motion at rest

An idle desktop costs next to nothing: only the wallpaper may move on its own, on one shared clock
(`Config.wallpaperSpinFps`, 30), and it stops on a screen with a window open. Text never scrolls by
itself; the top bar's headline stands still and fades to the next.

## 2. Three surface levels

| Level | What | Fill | Edge | Shadow |
|---|---|---|---|---|
| L0 chrome | rail, top bar (ticker, status, tray) | `rail` | none | `elev1` onto the desktop |
| L1 floating | windows, flyouts, launcher, menus, notifications, dialogs | `panel` (one alpha, shared with compositor + greeter) | top highlight; a faint `line` edge on windows; brackets on the focused window and dialogs only | `elev2` |
| L2 inset | inner cards, rows, inputs, tiles | `field` | none, or `line` on inputs only | none |

New colour tokens (per skin, derived from fg/accent where possible): `field`, `hover`
(fg @ .06), `press` (fg @ .10), `selection` (accent @ .18), `divider` (fg @ .08),
`scrim` (shade @ .55). `line` stays for inputs; `lineStrong` is only for focus.

Dividers only between list rows that need them, never around a card. Spacing separates; lines
are the exception.

### Calm surfaces

- A floating panel is a plain sheet: fill, top highlight, shadow and a 1 px `Theme.line` edge
  (`Surface.qml` draws it). No accent border, no brackets, no glow.
- Corner brackets mean "this has focus": the focused window and dialogs, nothing else.
- Glow means "look now": the window switcher and urgent notifications, nothing else.
- Panels are dense enough to read over any wallpaper (dark .82, light .84). Sheets full of text,
  like the shortcut list, use `Theme.panelSolid`.
- Buttons are sentence case, `type.body`, no tracking. One filled accent button per group.
- Corners are square or cut, never rounded. Status dots are small squares.
- Lists show whole rows; size the panel to the rows, never cut one in half.

## 3. Type scale

| Token | px | Use |
|---|---|---|
| `type.label` | 12 | uppercase mono labels (tracked), captions |
| `type.body` | 14 | everything readable |
| `type.title` | 17 | card / section titles |
| `type.head` | 24 | page headings |
| `type.hero` | `ds(64)` | clocks, wordmarks |

Nothing under 12 px. Uppercase tracked mono only for real labels (section names, keycaps,
status), never for body text or buttons with more than two words.

## 4. Spacing

4 px grid via `Theme.space(n)`: 4, 8, 12, 16, 24, 32. Panel padding 16, card padding 12,
row height 36 (dense 28), gap between sections 24.

## 5. Icons

`icon.sm` 16, `icon.md` 20, `icon.lg` 24, `icon.xl` 32. Tray and rail use md; launcher rows lg.
No letter badges where a real icon exists (theme icon first, then our drawn glyph, then the
letter hex as last resort, dimmed).

## 6. Motion

| Token | ms | Easing | Use |
|---|---|---|---|
| `motion.fast` | 100 | OutCubic | hover, press, colour |
| `motion.dock` | 140 | OutCubic | dock lift and plates |
| `motion.base` | 180 | OutCubic | toggles, selection |
| `motion.panel` | 200 | OutCubic | panels and flyouts showing (`ShowBehavior.qml`) |
| `motion.slow` | 280 | OutQuint | page changes |

Window chrome (`compositor/src/motion.h`): titlebar button hover 100, focus brackets 120, open 240,
close 160, minimize and focus sweep 280.

All through `Config.dur()`. Every hover/press/selected colour change animates (`Behavior on
color` with `motion.fast`); nothing snaps.

### Effects levels

Settings > Appearance > Effects level: Automatic, Full, Balanced, Light (`effects` in shell.json,
`ULTIMIT_EFFECTS` for one run). Automatic goes by threads, memory and whether there is a GPU
(`Config.pcLevel`). The level caps the individual choices and never overwrites them.

| | Full | Balanced | Light |
|---|---|---|---|
| Wallpaper | 20 steps/s | 10 steps/s | still |
| Edge glow | as chosen | no travelling light | no travelling light |
| Rail icons | as chosen | on hover at most | still |
| Decode text, ticker slide, weather | on | on | off |
| React to sound | as chosen | off | off |
| Glass blur | on | on | off, panels at 97% or more |

New effects that cost frames read a `Config.fx*` value, never the raw setting. Hover colours and
short panel and window animations stay on every level: they only cost while they run.

## 7. Elevation

`elev1`: blur 16, y 2, black .30. `elev2`: blur 32, y 8, black .45 (matches the compositor's
window shadow, `UL_SHADOW_SIGMA`).

## Order of work

1. Tokens in Theme.qml / greeter Theme / theme.h (greeter uses the shell's panel alpha).
2. Shared L1 recipe component (`Surface.qml`: fill + sheen + highlight + shadow + optional
   brackets) and move Flyout, Launcher, PopupMenu, ContextMenu, TrayMenu, NotifCard onto it.
3. Compositor frame: top highlight + sheen in the titlebar, a faint edge on every window, brackets on the focused one
   only, no title rule; the accent glow is opt-in (`[effects] focus_glow`).
4. Rail, WindowList, TopBar (+ bar/ items), Tray, QuickSettings: type scale, icon sizes, real icons.
5. Apps, by audit impact: DATA, CLAUDE, EMBER, Settings, MEMO, GAMES, SHARES, DISKS.
6. Rough spots: version strings, duplicate launcher entries, letter icons.

Each step: before/after screenshots per skin (amber, mine, paper at least).
