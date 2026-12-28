#!/usr/bin/env python3
"""Build the Ultimit Xcursor theme set (Lit, Izy, Shard or Classic style) (UltimitCursor-<Skin>).

Usage: build-cursors.py OUTDIR [--sheets DIR] [--skins Mine,Amber,...] [--theme Theme.qml]
                          [--style lit|izy|shard|classic]

Draws every cursor with pycairo as vector paths at 24/32/36/48/64 px (no bitmap
downscaling) and writes the Xcursor files itself (no xcursorgen needed).
The skins and their accent colours are read from shell/Theme.qml, so the
cursor follows Settings > Appearance; a new skin gets a cursor of its own.
Original artwork in the desktop's language: two-tone crystal shards (lit face
in the skin's accent, shadow face sunk toward its panel colour), hairlines,
chamfered chips and corner brackets, with one thin contrast outline.

The default style, "lit" ("cursorStyle" in shell.json, or --style), is Shard plus a bright
edge on every upward-facing side of the arrow (light from above, as on the windows), a link
pointer that is the arrow inside corner brackets, and hex-ring busy cursors (a running segment
for wait, a ring that draws itself for progress). "izy" draws a white two-tone dart with an
accent rim, plain badges and round busy rings; "shard" is the original set; "classic" (Paw
in Settings) is a white neko set: an arrow with a paw print, a cat's paw and a paw-print spinner.
"""
import json
import colorsys
import math
import os
import re
import shutil
import struct
import sys

import cairo

SIZES = (24, 32, 36, 48, 64)
NOMINAL = 24
U = 52.0            # drawing canvas in design units
C = 26.0            # centre
OUTLINE = "#050607"
STYLES = ("lit", "izy", "shard", "classic")
STYLE = "lit"
LIGHT = "#f4f6f9"   # izy: lit face of the white shapes
MID = "#b3bac4"     # izy: their shadow face
BEAN = "#ef6f9a"    # classic: the paw's toe beans
STOP = "#e0383e"    # classic: the red of not-allowed and no-drop

THEME_QML = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Theme.qml")

# Glass fill per skin, tuned by eye against each skin's panels. A skin missing
# here gets its panel colour (shell/Theme.qml) as the fill.
FILLS = {
    "Mine":    "#14181d",
    "Amber":   "#1c1108",
    "Silver":  "#f6f7f9",   # light skin
    "Verdant": "#0a1d0d",
    "Sakura":  "#1f0a15",
    "Paper":   "#fbf8f1",   # light skin
    "Void":    "#05070b",
}
# Used only when Theme.qml cannot be read.
SKINS = {
    "Mine":    dict(accent="#d4ebff", fill="#14181d"),
    "Amber":   dict(accent="#ffb04a", fill="#1c1108"),
    "Silver":  dict(accent="#2c5b88", fill="#f6f7f9"),
    "Verdant": dict(accent="#b9ff8c", fill="#0a1d0d"),
    "Sakura":  dict(accent="#ff5fa2", fill="#1f0a15"),
    "Paper":   dict(accent="#0e7c70", fill="#fbf8f1"),
    "Void":    dict(accent="#4f9dff", fill="#05070b"),
}


def load_skins(path):
    """Skin name -> accent/fill, from the `skins` table in shell/Theme.qml."""
    try:
        src = open(path, encoding="utf-8").read()
    except OSError:
        return dict(SKINS)
    out = {}
    for m in re.finditer(r'^\s*(\w+)\s*:\s*\{(.*?)\}', src, re.M | re.S):
        body = m.group(2)
        acc = re.search(r'\baccent\s*:\s*"(#[0-9a-fA-F]{6})"', body)
        if not acc:
            continue
        name = m.group(1).capitalize()
        fill = FILLS.get(name)
        if fill is None:
            pan = re.search(r'\bpanel\s*:\s*\[\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)', body)
            fill = "#%02x%02x%02x" % tuple(int(v) for v in pan.groups()) if pan else "#14181d"
        out[name] = dict(accent=acc.group(1).lower(), fill=fill)
    return out or dict(SKINS)


def user_accent():
    """Your own accent ("accent" in shell.json, Settings > Appearance), lit on every skin."""
    p = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "ultimit", "shell.json")
    try:
        a = json.load(open(p)).get("accent", "")
    except Exception:
        return None
    return a.lower() if isinstance(a, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", a) else None


def user_style():
    """Cursor style ("cursorStyle" in shell.json); Lit when unset or unknown."""
    p = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "ultimit", "shell.json")
    try:
        v = json.load(open(p)).get("cursorStyle", "")
    except Exception:
        return "lit"
    return v if v in STYLES else "lit"


# ---------------------------------------------------------------- helpers
def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def luminance(c):
    f = lambda v: v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2])


def on_white(c, ratio=3.0):
    """`c` with its HLS lightness lowered until it has `ratio` contrast with white."""
    h, l, s = colorsys.rgb_to_hls(*c)
    while l > 0.05 and 1.05 / (luminance(c) + 0.05) < ratio:
        l -= 0.01
        c = colorsys.hls_to_rgb(h, l, s)
    return c


def mix(a, b, t):
    return tuple(x + (y - x) * t for x, y in zip(a, b))


def rot(pts, deg, c=(C, C)):
    a = math.radians(deg)
    ca, sa = math.cos(a), math.sin(a)
    return [(c[0] + (x - c[0]) * ca - (y - c[1]) * sa,
             c[1] + (x - c[0]) * sa + (y - c[1]) * ca) for x, y in pts]


def rel(pts, c=(C, C)):
    return [(c[0] + x, c[1] + y) for x, y in pts]


def hexpts(cx, cy, r, start=-90):
    return [(cx + r * math.cos(math.radians(start + 60 * i)),
             cy + r * math.sin(math.radians(start + 60 * i))) for i in range(6)]


def P(*sub, **kw):
    d = dict(kind="poly", fill="fill", edge=True, rule="nonzero", shade=None,
             facets=(), outline=True, ea=1.0)
    d.update(kw)
    d["sub"] = [list(s) for s in sub]
    return d


def L(pts, w=1.8, color="accent", alpha=1.0, close=False, cap="butt", outline=False, fade=False):
    """`fade`: the dark outline fades with `alpha` too (it stays solid otherwise)."""
    return dict(kind="line", pts=list(pts), w=w, color=color, alpha=alpha,
                close=close, cap=cap, outline=outline, fade=fade)


# ---------------------------------------------------------------- geometry
# The Ultimit look: lit crystal shards (the wallpaper), hairlines, chamfered
# chips and corner brackets. Solid shapes are two-tone shards (a lit face in the
# accent, a shadow face mixed toward the skin's panel); everything else is a
# thin accent line. One thin outline in the skin's contrast colour keeps it
# readable on any background.
ARROW = [(5, 3), (5, 44), (15.5, 34), (32, 33)]
ARROW_HS = (5, 3)
BC = (38.0, 38.0)    # badge centre
LW = 3.0             # line weight (design units; ~1.4 px at 24 px)


def shard(pts, lit, hl=False):
    """Two-tone shard: silhouette `pts`, `lit` is the lit face (rest is shadow).
    Izy: white faces with an accent rim. Classic: white faces, dark outline, no rim.
    Lit (the default): Shard's faces plus a bright line on the edges that face up, when `hl`."""
    if STYLE == "izy":
        return P(pts, fill="mid", shade=lit, edge=True, lit=True, litc="light")
    if STYLE == "classic":
        return P(pts, fill="light", shade=lit, edge=False, lit=True, litc="mid")
    return P(pts, fill="shade", shade=lit, edge=False, lit=True, hl=hl and STYLE == "lit")


def top_edges(pts, min_up=0.35):
    """Edges of the polygon `pts` whose outward normal points up (light comes from above):
    [(a, b)] shifted a hair inward so the highlight sits inside the outline."""
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(pts, pts[1:] + pts[:1]))
    sgn = 1.0 if area > 0 else -1.0
    out = []
    for a, b in zip(pts, pts[1:] + pts[:1]):
        dx, dy = b[0] - a[0], b[1] - a[1]
        ln = math.hypot(dx, dy) or 1.0
        nx, ny = sgn * dy / ln, -sgn * dx / ln       # outward normal
        if -ny >= min_up:
            k = 0.9
            out.append(((a[0] - nx * k, a[1] - ny * k), (b[0] - nx * k, b[1] - ny * k)))
    return out


def LC():
    """Line colour for hairline cursors: the accent in the Ultimit styles, white for classic."""
    return "light" if STYLE == "classic" else "accent"


# Izy dart: tip, left wing, notch, right wing. The accent wedge sits in the
# notch, across the dart's axis, so it is a few pixels wide even at 24 px.
DART = [(7, 6), (11.5, 46), (19.5, 33.5), (35, 29)]


def arrow_shapes():
    if STYLE == "izy":
        t, lw, n, rw = DART
        ax = lambda f: (t[0] + (n[0] - t[0]) * f, t[1] + (n[1] - t[1]) * f)
        on = lambda a, b, f: (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)
        wedge = [on(n, t, 0.06), on(n, lw, 0.30), ax(0.62), on(n, rw, 0.16)]
        return [P(DART, fill="light", shade=[t, rw, on(n, rw, 0.5)], edge=True, lit=True, litc="mid", ew=1.15),
                P(wedge, fill="accent", edge=False, outline=False)]
    return [shard(ARROW, ARROW[:3], hl=True)]


def at(pts, c=BC):
    return [(c[0] + x, c[1] + y) for x, y in pts]


def head(tip, back, half, notch=2.2):
    """Arrowhead shard pointing +x: tip at x=tip, wings at x=tip-back."""
    pts = [(tip, 0), (tip - back, -half), (tip - back + notch, 0), (tip - back, half)]
    return pts, [(tip, 0), (tip - back, -half), (tip - back + notch, 0)]


def turned(shape_pts, angle, c=(C, C)):
    return [(c[0] + x * math.cos(math.radians(angle)) - y * math.sin(math.radians(angle)),
             c[1] + x * math.sin(math.radians(angle)) + y * math.cos(math.radians(angle)))
            for x, y in shape_pts]


def arrowhead(angle, tip, back=8.5, half=6.5, c=(C, C)):
    pts, lit = head(tip, back, half)
    return shard(turned(pts, angle, c), turned(lit, angle, c))


def chip(c=BC, r=8.5, k=3.0):
    """Ultimit's chamfered chip (corners cut top-left and bottom-right)."""
    return P(at([(-r + k, -r), (r, -r), (r, r - k), (r - k, r), (-r, r), (-r, -r + k)], c),
             fill="fill", edge=True)


def hex_line(cx, cy, r, start=-90, w=LW, alpha=1.0):
    pts = hexpts(cx, cy, r, start)
    return L(pts + [pts[0]], w=w, alpha=alpha, outline=True)


def hex_segments(cx, cy, r, intens, w):
    out = []
    pts = hexpts(cx, cy, r, -90)
    for i in range(6):
        a, b = pts[i], pts[(i + 1) % 6]
        g = 0.14
        a2 = (a[0] + (b[0] - a[0]) * g, a[1] + (b[1] - a[1]) * g)
        b2 = (b[0] + (a[0] - b[0]) * g, b[1] + (a[1] - b[1]) * g)
        out.append(L([a2, b2], w=w, alpha=0.16 + 0.84 * intens[i], outline=True))
    return out


def intensities(frame, n=12):
    head_ = frame * 6.0 / n
    out = []
    for i in range(6):
        d = (head_ - i) % 6
        out.append(max(0.0, 1.0 - d / 2.6) ** 1.5)
    return out


POINTER_HS = (19, 13)


def pointer():
    # An upright crystal spike with a tap burst over its tip: pointing, without a
    # cartoon hand, and not mistaken for the tilted arrow.
    tx, ty = POINTER_HS
    spike = shard([(tx, ty), (tx + 10.5, ty + 29), (tx, ty + 22.5), (tx - 10.5, ty + 29)],
                  [(tx, ty), (tx, ty + 22.5), (tx - 10.5, ty + 29)], hl=True)
    rays = [L([(tx + 4.5 * math.cos(math.radians(a)), ty + 4.5 * math.sin(math.radians(a))),
               (tx + 9 * math.cos(math.radians(a)), ty + 9 * math.sin(math.radians(a)))],
              w=LW, outline=True) for a in (-90, -150, -30)]
    return rays + [spike]


def brackets(r, arm):
    out = []
    for k in range(4):
        out.append(L(turned([(-r, -r + arm), (-r, -r), (-r + arm, -r)], 90 * k, (C, C)),
                     w=LW, outline=True))
    return out


def diamond(r, c=(C, C)):
    return shard([(c[0], c[1] - r), (c[0] + r, c[1]), (c[0], c[1] + r), (c[0] - r, c[1])],
                 [(c[0], c[1] - r), (c[0], c[1] + r), (c[0] - r, c[1])])


def ibeam(angle=0):
    f = lambda pts: turned(pts, angle)
    return [L(f([(0, -17), (0, 17)]), w=LW, outline=True),
            L(f([(-6, -19), (-2, -19), (0, -17), (2, -19), (6, -19)]), w=LW, outline=True),
            L(f([(-6, 19), (-2, 19), (0, 17), (2, 19), (6, 19)]), w=LW, outline=True)]


def crosshair():
    sh = [L(turned([(0, -21), (0, -6)], 90 * k), w=LW, outline=True) for k in range(4)]
    return sh + [diamond(2.6)]


def fleur(tip=22, diamond_=False):
    sh = [L([(C - tip + 6, C), (C + tip - 6, C)], w=LW, outline=True),
          L([(C, C - tip + 6), (C, C + tip - 6)], w=LW, outline=True)]
    sh += [arrowhead(90 * k, tip, back=8, half=6) for k in range(4)]
    if diamond_:
        sh.append(diamond(4))
    return sh


def resize_single(angle):
    return [L(turned([(-18, 0), (8, 0)], angle), w=LW, outline=True),
            arrowhead(angle, 15, back=9, half=7),
            L(turned([(19.5, -10), (19.5, 10)], angle), w=LW, outline=True)]


def resize_double(angle):
    return [L(turned([(-13, 0), (13, 0)], angle), w=LW, outline=True),
            arrowhead(angle, 21, back=9, half=7), arrowhead(angle + 180, 21, back=9, half=7)]


def resize_split(vertical):
    a = 90 if vertical else 0
    return [L(turned([(0, -15), (0, 15)], a), w=LW, outline=True),
            L(turned([(5, 0), (13, 0)], a), w=LW, outline=True),
            L(turned([(-5, 0), (-13, 0)], a), w=LW, outline=True),
            arrowhead(a, 21, back=9, half=7), arrowhead(a + 180, 21, back=9, half=7)]


def forbidden():
    d = 11.5
    return [hex_line(C, C, 18, -90), L([(C - d, C + d * 0.62), (C + d, C - d * 0.62)], w=LW, outline=True)]


def zoom(plus):
    lc = (21.0, 21.0)
    sh = [L([(30.5, 30.5), (44, 44)], w=4.4, outline=True), hex_line(lc[0], lc[1], 13, -90),
          L([(lc[0] - 5, lc[1]), (lc[0] + 5, lc[1])], w=LW, outline=True)]
    if plus:
        sh.append(L([(lc[0], lc[1] - 5), (lc[0], lc[1] + 5)], w=LW, outline=True))
    return sh


def pencil():
    T = (6, 46) if STYLE == "izy" else (5, 47)
    d = (math.sqrt(.5), -math.sqrt(.5))
    n = (math.sqrt(.5), math.sqrt(.5))
    p = lambda a, b: (T[0] + d[0] * a + n[0] * b, T[1] + d[1] * a + n[1] * b)
    body = [p(0, 0), p(9, -3.6), p(40, -3.6), p(42.5, 0), p(40, 3.6), p(9, 3.6)]
    return [shard(body, [p(0, 0), p(9, -3.6), p(40, -3.6), p(42.5, 0)]),
            L([p(9, -3.6), p(9, 3.6)], w=1.4, color="fill", alpha=0.9)]


def wait_frames(n=12):
    return [hex_segments(C, C, 18, intensities(f, n), 4.6) + [diamond(3.2)] for f in range(n)]


def progress_frames(n=12):
    return [arrow_shapes() + [chip()] + hex_segments(BC[0], BC[1], 5.4, intensities(f, n), 2.8)
            for f in range(n)]


def plus_big():
    return [L([(C - 16, C), (C + 16, C)], w=LW, outline=True),
            L([(C, C - 16), (C, C + 16)], w=LW, outline=True), diamond(3.4)]


def badge_cursor(kind):
    s = arrow_shapes() + [chip()]
    # glyphs drawn on a 7 x 7 grid, scaled up to the chip
    g = lambda pts, w=2.0: L(at([(x * 1.3, y * 1.3) for x, y in pts]), w=w * 1.35)
    if kind == "copy":
        s += [g([(-3.6, 0), (3.6, 0)]), g([(0, -3.6), (0, 3.6)])]
    elif kind == "alias":
        s += [g([(-3.6, 3.4), (-3.6, -0.6), (3.4, -0.6)]), g([(0.6, -3.4), (3.4, -0.6), (0.6, 2.2)])]
    elif kind == "help":
        s += [g([(-2.6, -2.0), (-2.6, -3.6), (2.6, -3.6), (2.6, -1.0), (0, 0.6), (0, 1.6)], 1.6),
              g([(0, 3.0), (0, 4.4)], 1.8)]
    elif kind == "menu":
        s += [g([(-3.8, -2.8), (3.8, -2.8)], 1.5), g([(-3.8, 0), (3.8, 0)], 1.5),
              g([(-3.8, 2.8), (1.8, 2.8)], 1.5)]
    elif kind == "nodrop":
        s += [g([(-3.6, 3.6), (3.6, -3.6)])]
    elif kind == "dndmove":
        s += [P(at([(0, -4.6), (4.6, 0), (0, 4.6), (-4.6, 0)]), fill="accent", edge=False, outline=False)]
    return s


# ---------------------------------------------------------------- lit
# Shard's shapes plus: a bright top edge (the windows' light-from-above rule), a link pointer that
# is the arrow wrapped in corner brackets, and hex rings that run (wait) or draw themselves (progress).
LIT_HS = (28.0, 28.0)           # the arrow keeps its size; the image is a bigger canvas so the brackets fit
LIT_CANVAS = 1.6                # the link pointer's image is this much bigger than the nominal size
LIT_H = 19.0                    # bracket half-size at rest (design units)


def lit_arrow(pts):
    return [(LIT_HS[0] + (x - ARROW_HS[0]), LIT_HS[1] + (y - ARROW_HS[1])) for x, y in pts]


def lit_pointer(h=LIT_H, alpha=1.0):
    """Link/hover pointer: the arrow inside four corner brackets centred on its tip (the hotspot).
    `h` is the brackets' half-size and `alpha` their opacity (the arrow stays solid)."""
    arrow = [shard(lit_arrow(ARROW), lit_arrow(ARROW[:3]), hl=True)]
    cx, cy = LIT_HS
    a = 8.0
    out = []
    for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        px, py = cx + sx * h, cy + sy * h
        out.append(L([(px - sx * a, py), (px, py), (px, py - sy * a)], w=3.0, alpha=alpha,
                     cap="square", outline=True, fade=True))
    return out + arrow


def lit_pointer_frames(n=12):
    """The loop while hovering a link: the brackets breathe (tighten and relax) like a target lock."""
    out = []
    for f in range(n):
        k = 0.5 - 0.5 * math.cos(2 * math.pi * f / n)       # 0 -> 1 -> 0
        out.append(lit_pointer(LIT_H - 4.0 * k, 1.0 - 0.25 * k))
    return out


def lit_pointer_in(n=6):
    """Played once when the pointer lands on a link: the brackets fade in while closing from outside."""
    out = []
    for f in range(n):
        t = (f + 1) / float(n)
        e = 1 - (1 - t) ** 3
        out.append(lit_pointer(LIT_H + 6.0 * (1 - e), e))
    return out


def lit_pointer_out(n=5):
    """Played once when the pointer leaves a link: the brackets open outward and fade."""
    out = []
    for f in range(n):
        t = (f + 1) / float(n)
        out.append(lit_pointer(LIT_H + 6.0 * t, max(0.0, 1.0 - t)))
    return out


def hex_path(cx, cy, r, t0, t1, steps=14):
    """Points along the hexagon's perimeter from fraction t0 to t1 (of one lap, from the top vertex)."""
    pts = hexpts(cx, cy, r, -90)
    pts = pts + [pts[0]]
    out = []
    for i in range(steps + 1):
        t = (t0 + (t1 - t0) * i / steps) % 1.0 * 6
        k = int(t) % 6
        f = t - int(t)
        a, b = pts[k], pts[k + 1]
        out.append((a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f))
    return out


def lit_ring(cx, cy, r, w, frame, n, drawn):
    """Faint full hexagon, plus a bright run: a travelling segment (drawn=False) or a line that
    draws itself round the hexagon and then holds (drawn=True)."""
    base = hex_path(cx, cy, r, 0.0, 1.0, 30)
    shapes = [L(base, w=w * 0.6, alpha=0.32, outline=True)]
    p = frame / float(n)
    if drawn:
        k = min(1.0, p / 0.75)
        if k > 0.01:
            shapes.append(L(hex_path(cx, cy, r, 0.0, k * 0.999, max(2, int(30 * k))), w=w, cap="square", outline=True))
    else:
        shapes.append(L(hex_path(cx, cy, r, p, p + 0.28, 12), w=w, cap="square", outline=True))
    return shapes


def lit_wait_frames(n=24):
    return [lit_ring(C, C, 18, 4.4, f, n, False) + [diamond(3.2)] for f in range(n)]


def lit_progress_frames(n=24):
    return [arrow_shapes() + [chip()] + lit_ring(BC[0] + 0.5, BC[1] + 0.5, 5.4, 2.6, f, n, True)
            for f in range(n)]


# ---------------------------------------------------------------- izy
def arc(cx, cy, r, a0, a1, n=10):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def stadium(c, length, r, angle):
    """Closed outline of a rounded link, centred on c, long axis at `angle`."""
    h = length / 2 - r
    pts = rel(arc(h, 0, r, -90, 90, 8) + arc(-h, 0, r, 90, 270, 8), (0, 0))
    return turned(pts + [pts[0]], angle, c)


def ring_segments(cx, cy, r, intens, w, n=8):
    """A dashed ring, one dash per value in intens (0..1 brightness)."""
    out = []
    for i in range(n):
        a = -90 + 360.0 * i / n
        span = 360.0 / n * 0.56
        out.append(L(arc(cx, cy, r, a - span / 2, a + span / 2, 4), w=w,
                     alpha=0.22 + 0.78 * intens[i], outline=True))
    return out


def ring_intensities(frame, frames=12, n=8):
    head_ = frame * float(n) / frames
    return [max(0.0, 1.0 - ((head_ - i) % n) / 3.2) ** 1.5 for i in range(n)]


def izy_badge(kind, c=BC):
    """Izy badges: a plain accent glyph next to the dart, no chip."""
    g = lambda pts, w=2.4: L(at(pts, c), w=w, outline=True)
    if kind == "link":
        return [L(stadium((c[0] - 2.6, c[1] + 2.6), 12, 3.3, -45), w=2.2, outline=True),
                L(stadium((c[0] + 2.6, c[1] - 2.6), 12, 3.3, -45), w=2.2, outline=True)]
    if kind == "copy":
        return [g([(-7, 0), (7, 0)], 2.8), g([(0, -7), (0, 7)], 2.8)]
    if kind == "alias":
        return [g([(-6, 6), (-6, -1), (5, -1)]), g([(1, -5.5), (5.5, -1), (1, 3.5)])]
    if kind == "help":
        return [g(arc(0, -3, 5, 180, 360, 8) + arc(0, -3, 5, 0, 70, 4) + [(0, 3.5)], 2.4),
                g([(0, 6.2), (0, 8.6)], 2.6)]
    if kind == "menu":
        return [g([(-7, -5), (7, -5)], 2.4), g([(-7, 0), (7, 0)], 2.4), g([(-7, 5), (3, 5)], 2.4)]
    if kind == "nodrop":
        return [L(arc(c[0], c[1], 7, 0, 360, 20), w=2.2, outline=True),
                g([(-4.9, 4.9), (4.9, -4.9)], 2.2)]
    if kind == "dndmove":
        k = 2.5
        return [g([(-7 + k, -7), (7, -7), (7, 7 - k), (7 - k, 7), (-7, 7), (-7, -7 + k), (-7 + k, -7)], 2.2)]
    return []


def izy_badge_cursor(kind):
    return arrow_shapes() + izy_badge(kind)


def izy_wait_frames(n=12):
    return [ring_segments(C, C, 16, ring_intensities(f, n), 4.4) + [diamond(3.2)] for f in range(n)]


def izy_progress_frames(n=12):
    return [arrow_shapes() + ring_segments(BC[0], BC[1], 7.5, ring_intensities(f, n), 3.0)
            for f in range(n)]


def izy_forbidden():
    d = 17 * math.sqrt(.5)
    return [L(arc(C, C, 17, 0, 360, 36), w=LW + 0.6, outline=True),
            L([(C - d, C + d), (C + d, C - d)], w=LW + 0.6, outline=True)]


# ---------------------------------------------------------------- classic ("Paw" in Settings)
# One neko family for every state: a soft white arrow with a paw print in the skin's accent,
# a cat's paw in an accent cuff for links and grabbing, a paw print whose toes light up in turn
# for busy, and solid white double arrows. Everything is white inside a dark outline, so it
# reads on any background; the accent is darkened where needed to show on the white.
CARROW = [(8, 4), (8, 41), (17.6, 32.6), (23.6, 46), (30, 43.2), (24.2, 30.2), (37, 29.4)]
CARROW_HS = (8, 5)


def smooth(pts, n=5):
    """Closed Catmull-Rom curve through `pts`."""
    out, m = [], len(pts)
    for i in range(m):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[(i + 1) % m], pts[(i + 2) % m]
        for k in range(n):
            t = k / float(n)
            out.append(tuple(.5 * (2 * p1[j] + (p2[j] - p0[j]) * t
                                   + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t * t
                                   + (3 * p1[j] - p0[j] - 3 * p2[j] + p3[j]) * t ** 3) for j in (0, 1)))
    return out


def rounded(pts, radii, n=5):
    """Polygon `pts` with its corners rounded; `radii` is one length or one per corner."""
    out = []
    for i, p in enumerate(pts):
        r = radii[i] if isinstance(radii, (list, tuple)) else radii
        ends = []
        for q in (pts[i - 1], pts[(i + 1) % len(pts)]):
            k = min(r / math.hypot(q[0] - p[0], q[1] - p[1]), 0.45)
            ends.append((p[0] + (q[0] - p[0]) * k, p[1] + (q[1] - p[1]) * k))
        s, e = ends
        for k in range(n + 1):
            t = k / float(n)
            out.append(tuple((1 - t) ** 2 * s[j] + 2 * t * (1 - t) * p[j] + t * t * e[j] for j in (0, 1)))
    return out


def ellipse(cx, cy, rx, ry, n=20):
    return [(cx + rx * math.cos(math.radians(360.0 * i / n)),
             cy + ry * math.sin(math.radians(360.0 * i / n))) for i in range(n)]


def white(pts):
    return P(pts, fill="light", edge=False)


def ink(pts, fill="accent"):
    """A mark on a white shape: no outline of its own."""
    return P(pts, fill=fill, edge=False, outline=False)


def pad(cx, cy, w, h):
    """The big pad of a paw: a rounded triangle with a lobed lower edge."""
    q = [(0, -1), (.55, -.72), (1, .15), (.82, .85), (.35, .72), (0, .62),
         (-.35, .72), (-.82, .85), (-1, .15), (-.55, -.72)]
    return smooth([(cx + x * w, cy + y * h) for x, y in q])


def paw_print(cx, cy, k):
    """Paw print about 2k wide: (toes from left to right, pad), each an outline."""
    toes = [rot(ellipse(cx + x * k, cy + y * k, .235 * k, .32 * k), a, (cx + x * k, cy + y * k))
            for x, y, a in ((-.79, -.12, -24), (-.29, -.62, -8), (.29, -.62, 8), (.79, -.12, 24))]
    return toes, pad(cx, cy + .42 * k, .62 * k, .5 * k)


def classic_arrow():
    # Three toes here, and larger ones: a fourth would run together at 24 px.
    return ([white(rounded(CARROW, [1.2, 3, 1.5, 2.4, 2.4, 1.5, 3])), ink(pad(16.8, 26.6, 4.8, 3.8))]
            + [ink(ellipse(x, y, 1.9, 2.4)) for x, y in ((11.7, 21.2), (15.8, 17.6), (20.7, 20.6))])


# A cat's paw, pads showing, in a cuff of the skin's accent. The outline pass strokes every
# part before any is filled, so the parts merge into one silhouette and a dark crease stays
# between the toes. The beans are pink on every skin.
# toes: (cx, cy, rx, ry, tilt); palm: ellipse; bean: the big pad, None for a closed paw.
PAW_POINT = dict(toes=[(15.2, 19.6, 4.7, 6, -26), (36.8, 19.6, 4.7, 6, 26), (26, 13, 5.5, 7.6, 0)],
                 palm=(26, 28.5, 12.2, 10), bean=(26, 29.8, 7.2, 5.8))
POINTER_HS_C = (26, 5.6)    # top of the raised middle toe
PAW_OPEN = dict(toes=[(9.6, 22.4, 4.5, 5.8, -42), (42.4, 22.4, 4.5, 5.8, 42),
                      (19, 12.6, 4.9, 6.8, -15), (33, 12.6, 4.9, 6.8, 15)],
                palm=(26, 30, 13, 10), bean=(26, 31, 7.8, 6))
PAW_FIST = dict(toes=[(14.6, 24.6, 4.8, 5.2, 0), (37.4, 24.6, 4.8, 5.2, 0),
                      (22, 22.4, 5, 5.6, 0), (30, 22.4, 5, 5.6, 0)],
                palm=(26, 30.5, 14, 9.5), bean=None)


def classic_hand(which):
    paw = {"point": PAW_POINT, "open": PAW_OPEN, "closed": PAW_FIST}[which]
    toe = lambda t, k=1.0, dy=0.0: rot(ellipse(t[0], t[1] + dy, t[2] * k, t[3] * k), t[4], t[:2])
    out = [white([(18, 34), (34, 34), (34, 43), (18, 43)]),
           P(rounded([(17, 40.4), (35, 40.4), (35, 47), (17, 47)], 1.6), fill="accent", edge=False),
           white(ellipse(*paw["palm"], n=32))] + [white(toe(t)) for t in paw["toes"]]
    if paw["bean"]:
        return out + [ink(toe(t, .56, .5), "bean") for t in paw["toes"]] + [ink(pad(*paw["bean"]), "bean")]
    # Closed: the back of the paw, three short creases between the toes.
    return out + [L([(x, y), (x, 30.5)], w=1.8, color="mid") for x, y in ((18.4, 25), (26, 24), (33.6, 25))]


def double_arrow(angle, tip=21.0, back=9.5, half=8.0, shaft=2.4, c=(C, C)):
    r = [(tip, 0), (tip - back, half), (tip - back, shaft)]
    pts = r + [(-x, y) for x, y in reversed(r)]
    pts = pts[:-1] + [(-tip, 0)] + [(-(tip - back), -half), (-(tip - back), -shaft),
                                    (tip - back, -shaft), (tip - back, -half)]
    return [white(turned(rounded(pts, 0.9), angle, c))]


def classic_move(dot):
    out = double_arrow(0, 22, 7.5, 6.6) + double_arrow(90, 22, 7.5, 6.6)
    return out + ([white(ellipse(C, C, 6.6, 6.6)), ink(ellipse(C, C, 3.6, 3.6))] if dot else [])


def classic_split(vertical):
    """Column/row resize: a divider between two arrowheads, no shaft (so it is not taken for move)."""
    a = 90 if vertical else 0
    tri = rounded([(21.5, 0), (9.5, -9.5), (9.5, 9.5)], 1.0)
    out = [white(turned(rounded([(-2.2, -19), (2.2, -19), (2.2, 19), (-2.2, 19)], 1.0), a))]
    return out + [white(turned(tri, a + d)) for d in (0, 180)]


def classic_ibeam(angle=0):
    half = [(-7.5, -20), (-2.6, -20), (0, -18.4), (2.6, -20), (7.5, -20), (7.5, -16.2), (3.4, -16.2), (1.8, -14)]
    pts = half + [(1.8, 14), (3.4, 16.2), (7.5, 16.2), (7.5, 20), (2.6, 20), (0, 18.4), (-2.6, 20),
                  (-7.5, 20), (-7.5, 16.2), (-3.4, 16.2), (-1.8, 14), (-1.8, -14), (-3.4, -16.2), (-7.5, -16.2)]
    return [white(turned(pts, angle))]


def classic_cross(arm, w, gap=0.0):
    bar = [(gap, -w), (arm, -w), (arm, w), (gap, w)]
    return [white(turned(bar, 90 * k)) for k in range(4)]


def no_entry(c, r, w):
    d = r * math.sqrt(.5)
    return [ink(ellipse(c[0], c[1], r + w / 2, r + w / 2, 36), "stop"),
            ink(ellipse(c[0], c[1], r - w / 2, r - w / 2, 36), "light"),
            L([(c[0] - d, c[1] - d), (c[0] + d, c[1] + d)], w=w, color="stop")]


def classic_forbidden():
    return [white(ellipse(C, C, 20, 20, 40))] + no_entry((C, C), 14.8, 5.4)


def classic_zoom(plus):
    c = (21.0, 21.0)
    out = [L([(31, 31), (43, 43)], w=6.4, color="light", outline=True),
           white(ellipse(c[0], c[1], 15.6, 15.6, 36)), ink(ellipse(c[0], c[1], 11.6, 11.6, 36), "accent")]
    for vertical in ((False, True) if plus else (False,)):
        d = (0, 6.4) if vertical else (6.4, 0)
        out.append(L([(c[0] - d[0], c[1] - d[1]), (c[0] + d[0], c[1] + d[1])], w=3.6, color="light"))
    return out


def classic_badge_cursor(kind):
    disc = [white(ellipse(BC[0], BC[1], 9.6, 9.6, 28))]
    return classic_arrow() + disc + (no_entry(BC, 6.4, 2.8) if kind == "nodrop" else izy_badge(kind))


def busy_print(cx, cy, k, frame, n):
    """A paw print whose toes light up from left to right and fade behind; the pad stays lit."""
    toes, p = paw_print(cx, cy, k)
    out = [ink(p)]
    for i, t in enumerate(toes):
        age = (4.0 * frame / n - i) % 4
        out.append(P(t, fill=("tint", max(0.16, 1.0 - age / 2.4)), edge=False, outline=False))
    return out


def classic_wait_frames(n=12):
    disc = [white(ellipse(C, C, 20, 20, 40))]
    return [disc + busy_print(C, C + 1.2, 14.0, f, n) for f in range(n)]


def classic_progress_frames(n=12):
    disc = [white(ellipse(BC[0] - .8, BC[1] - .8, 10, 10, 28))]
    return [classic_arrow() + disc + busy_print(BC[0] - .8, BC[1] - .2, 7.4, f, n) for f in range(n)]


# ---------------------------------------------------------------- registry
# name -> dict(frames=[shapes,...], hs=(ux,uy), delay=ms)
def build_registry():
    R = {}

    def add(name, shapes, hs, aliases=(), anim=None, canvas=1.0, delay=None):
        frames = shapes if anim else [shapes]
        if delay is None:
            delay = (45 if name == "pointer" else 40 if STYLE == "lit" else 60) if anim else 0
        R[name] = dict(frames=frames, hs=hs, delay=delay, aliases=list(aliases), canvas=canvas)

    ctr = (C, C)
    izy = STYLE == "izy"
    classic = STYLE == "classic"
    arrow_hs = CARROW_HS if classic else (DART[0] if izy else ARROW_HS)
    badge = classic_badge_cursor if classic else (izy_badge_cursor if izy else badge_cursor)
    add("default", classic_arrow() if classic else arrow_shapes(), arrow_hs,
        ["left_ptr", "arrow", "top_left_arrow", "right_ptr", "center_ptr"])
    add("text", classic_ibeam() if classic else ibeam(), ctr, ["xterm", "ibeam"])
    add("vertical-text", classic_ibeam(90) if classic else ibeam(90), ctr, ["vertical_text"])
    lit = STYLE == "lit"
    add("pointer", (classic_hand("point") if classic else (izy_badge_cursor("link") if izy else
                                                           (lit_pointer_frames() if lit else pointer()))),
        POINTER_HS_C if classic else (arrow_hs if izy else (LIT_HS if lit else POINTER_HS)),
        ["hand1", "hand2", "pointing_hand", "hand",
         "9d800788f1b08800ae810202380a0822", "e29285e634086352946a0e7090d73106"], anim=lit, canvas=LIT_CANVAS if lit else 1.0)
    if lit:
        # Played by the compositor around the looping "pointer": once on entering a link, once on leaving.
        add("ul-pointer-in", lit_pointer_in(), LIT_HS, anim=True, canvas=LIT_CANVAS, delay=28)
        add("ul-pointer-out", lit_pointer_out(), LIT_HS, anim=True, canvas=LIT_CANVAS, delay=28)
    add("wait", (classic_wait_frames() if classic else (izy_wait_frames() if izy else
                                                        (lit_wait_frames() if lit else wait_frames()))),
        ctr, ["watch"], anim=True)
    add("progress", (classic_progress_frames() if classic else (izy_progress_frames() if izy else
                                                                (lit_progress_frames() if lit else progress_frames()))),
        arrow_hs, ["left_ptr_watch", "half-busy", "08e8e1c95fe2fc01f976f1e063a24ccd",
                   "3ecb610c1bf2410f44200f48c40d3599"], anim=True)
    add("crosshair", classic_cross(20, 1.7, 5) if classic else crosshair(), ctr, ["cross", "tcross"])
    add("move", classic_move(False) if classic else fleur(tip=20 if izy else 22), ctr, ["fleur", "size_all", "4498f0e0c1937ffe01fd06f973665830",
                               "9081237383d90e509aa00f00170e968f"])
    add("all-scroll", classic_move(True) if classic else fleur(tip=19, diamond_=True), ctr, ["all_scroll"])
    add("grab", (classic_hand("open") if classic else brackets(14, 7) + [diamond(2.4)]), ctr,
        ["openhand", "9141b49c8149039304290b508d208c40"])
    add("grabbing", (classic_hand("closed") if classic else brackets(9, 5) + [diamond(4.2)]), ctr,
        ["closedhand", "08ffe1cb5fe6fc01f906f1c063814ccf"])
    add("not-allowed", (classic_forbidden() if classic else (izy_forbidden() if izy else forbidden())), ctr,
        ["crossed_circle", "forbidden", "circle", "03b6e0fcb3499374a867c041f52298f0"])
    add("no-drop", badge("nodrop"), arrow_hs, ["dnd-none", "dnd_none", "dnd_no_drop"])
    add("help", badge("help"), arrow_hs,
        ["question_arrow", "left_ptr_help", "whats_this", "d9ce0ab605698f320427677b458ad60b"])
    add("context-menu", badge("menu"), arrow_hs, ["context_menu"])
    add("copy", badge("copy"), arrow_hs,
        ["dnd-copy", "dnd_copy", "1081e37283d90000800003c07f3ef6bf",
         "6407b0e94181790501fd1e167b474872", "b66166c04f8c3109214a4fbd64a50fc8"])
    add("alias", badge("alias"), arrow_hs,
        ["dnd-link", "dnd_link", "link", "3085a0e285430894940527032f8b26df",
         "640fb0e74195791501fd1ed57b41487f", "a2a266d0498c3104214a47bd64ab0fc8"])
    add("dnd-move", badge("dndmove"), arrow_hs, [])
    add("cell", classic_cross(16, 3.4) if classic else plus_big(), ctr, ["plus"])
    add("zoom-in", (classic_zoom(True) if classic else zoom(True)), (21, 21), ["zoom_in"])
    add("zoom-out", (classic_zoom(False) if classic else zoom(False)), (21, 21), ["zoom_out"])
    add("pencil", pencil(), (6, 46) if (izy or classic) else (5, 47), ["draft", "draft_large", "draft_small"])
    # resize family
    for name, ang in (("e-resize", 0), ("se-resize", 45), ("s-resize", 90), ("sw-resize", 135),
                      ("w-resize", 180), ("nw-resize", 225), ("n-resize", 270), ("ne-resize", 315)):
        al = {"e-resize": ["right_side"], "w-resize": ["left_side"], "n-resize": ["top_side"],
              "s-resize": ["bottom_side"], "nw-resize": ["top_left_corner"],
              "ne-resize": ["top_right_corner"], "sw-resize": ["bottom_left_corner"],
              "se-resize": ["bottom_right_corner"]}[name]
        add(name, double_arrow(ang) if classic else resize_single(ang), ctr, al)
    add("ew-resize", double_arrow(0) if classic else resize_double(0), ctr,
        ["sb_h_double_arrow", "size_hor", "h_double_arrow", "028006030e0e7ebffc7f7070c0600140",
         "14fef782d02440884392942c11205230"])
    add("ns-resize", double_arrow(90) if classic else resize_double(90), ctr,
        ["sb_v_double_arrow", "size_ver", "v_double_arrow", "00008160000006810000408080010102",
         "2870a09082c103050810ffdffffe0204"])
    add("nesw-resize", double_arrow(315) if classic else resize_double(315), ctr,
        ["bd_double_arrow", "size_bdiag", "c7088f0f3e6c8088236ef8e1e3e70000"])
    add("nwse-resize", double_arrow(45) if classic else resize_double(45), ctr,
        ["fd_double_arrow", "size_fdiag", "fcf1c3c7cd4491d801f1e1c78f100000"])
    add("col-resize", classic_split(False) if classic else resize_split(False), ctr, ["split_h"])
    add("row-resize", classic_split(True) if classic else resize_split(True), ctr, ["split_v"])
    return R


# ---------------------------------------------------------------- rendering
class Skin:
    def __init__(self, name):
        s = SKINS[name]
        self.name = name
        self.accent = rgb(s["accent"])
        self.fill = rgb(s["fill"])
        light = sum(self.fill) / 3 > 0.5
        # Contrast outline: near-black on dark skins, white on light ones (the shard
        # style's accent shards need it). Izy and classic draw white shapes: dark always.
        self.outline = rgb(OUTLINE) if STYLE in ("izy", "classic") \
            else ((1.0, 1.0, 1.0) if light else rgb(OUTLINE))
        self.light, self.mid = rgb(LIGHT), rgb(MID)
        # Izy/classic hairlines: the accent, or white when the accent is too dark to
        # read on a dark window (Silver); the rims keep the accent. Classic is always white.
        lum = 0.2126 * self.accent[0] + 0.7152 * self.accent[1] + 0.0722 * self.accent[2]
        self.line = self.light if (STYLE == "izy" and lum < 0.4) else self.accent
        if STYLE == "classic":
            # Classic draws its accent (notch wedge, spinner head, badge glyphs) on white, so a
            # pale accent (Mine's ice blue, Verdant's lime) would vanish: darken it, keeping
            # the hue, until it has 3:1 contrast with the white.
            self.accent = self.line = on_white(self.accent)
        self.bean = rgb(BEAN)
        # Shadow face of a shard: the accent sunk toward the panel colour.
        self.shade = mix(self.accent, self.fill, 0.42)

    def colour(self, key):
        if isinstance(key, tuple) and key[0] == "tint":   # the accent, faded toward white
            return mix(self.light, self.accent, key[1])
        if isinstance(key, tuple):
            return mix(self.fill, self.accent, key[1])
        return {"fill": self.fill, "accent": self.accent, "shade": self.shade,
                "light": self.light, "mid": self.mid, "bean": self.bean, "stop": rgb(STOP)}[key]


def trace(c, shape):
    for sub in shape["sub"]:
        c.move_to(*sub[0])
        for p in sub[1:]:
            c.line_to(*p)
        c.close_path()


def hotspot_px(hs, size):
    k = size / U
    return max(0, int(round(hs[0] * k))), max(0, int(round(hs[1] * k)))


def render(skin, shapes, hs, size, pad=0, canvas=1.0):
    k = size / U
    hx, hy = hotspot_px(hs, size)
    tx, ty = hx + 0.5 - hs[0] * k, hy + 0.5 - hs[1] * k
    side = int(round(size * canvas))
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, side + 2 * pad, side + 2 * pad)
    c = cairo.Context(surf)
    c.set_antialias(cairo.ANTIALIAS_BEST)
    c.translate(tx + pad, ty + pad)
    c.scale(k, k)
    px = 1.0 / k
    s = size / NOMINAL
    edge_w = (0.85 * s + 0.25) * px
    out_w = 1.2 * s * px
    c.set_miter_limit(3)

    # pass 1: dark outer outline
    for sh in shapes:
        if not sh["outline"]:
            continue
        c.set_source_rgb(*skin.outline)
        c.set_line_join(cairo.LINE_JOIN_ROUND)
        c.set_line_cap(cairo.LINE_CAP_ROUND)
        if sh["kind"] == "poly":
            trace(c, sh)
            c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD if sh["rule"] == "evenodd" else cairo.FILL_RULE_WINDING)
            c.set_line_width((edge_w * sh.get("ew", 1.0) if sh["edge"] else 0) + 2 * out_w)
            c.stroke()
        else:
            c.set_source_rgba(*skin.outline, sh["alpha"] if sh.get("fade") else 1.0)
            c.move_to(*sh["pts"][0])
            for p in sh["pts"][1:]:
                c.line_to(*p)
            c.set_line_width(sh["w"] + 2 * out_w)
            c.stroke()

    # pass 2: glass, facets, accent edge
    for sh in shapes:
        if sh["kind"] == "poly":
            c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD if sh["rule"] == "evenodd" else cairo.FILL_RULE_WINDING)
            if sh["fill"] != "none":
                trace(c, sh)
                c.set_source_rgb(*skin.colour(sh["fill"]))
                c.fill_preserve()
                c.new_path()
            if sh["shade"]:
                c.save()
                trace(c, sh)
                c.clip()
                c.move_to(*sh["shade"][0])
                for p in sh["shade"][1:]:
                    c.line_to(*p)
                c.close_path()
                c.set_source_rgb(*(skin.colour(sh.get("litc", "accent")) if sh.get("lit") else skin.shade))
                c.fill()
                c.restore()
            if sh["facets"]:
                c.save()
                trace(c, sh)
                c.clip()
                c.set_line_cap(cairo.LINE_CAP_BUTT)
                c.set_line_join(cairo.LINE_JOIN_MITER)
                c.set_line_width(0.8 * s * px)
                c.set_source_rgba(*skin.accent, 0.6)
                for f in sh["facets"]:
                    c.move_to(*f[0])
                    for p in f[1:]:
                        c.line_to(*p)
                    c.stroke()
                c.restore()
            if sh["edge"]:
                trace(c, sh)
                c.set_source_rgba(*skin.accent, sh["ea"])
                c.set_line_join(cairo.LINE_JOIN_MITER)
                c.set_line_width(edge_w * sh.get("ew", 1.0))
                c.stroke()
            if sh.get("hl"):
                c.set_source_rgba(1, 1, 1, 0.92)
                c.set_line_cap(cairo.LINE_CAP_ROUND)
                c.set_line_width(max(0.9 * s * px, 1.0 * px))
                for a, b in top_edges(sh["sub"][0]):
                    c.move_to(*a)
                    c.line_to(*b)
                    c.stroke()
        else:
            c.move_to(*sh["pts"][0])
            for p in sh["pts"][1:]:
                c.line_to(*p)
            if sh["close"]:
                c.close_path()
            col = skin.line if sh["color"] == "accent" else skin.colour(sh["color"])
            c.set_source_rgba(*col, sh["alpha"])
            c.set_line_cap(cairo.LINE_CAP_SQUARE if sh["cap"] == "square" else cairo.LINE_CAP_BUTT)
            c.set_line_join(cairo.LINE_JOIN_MITER)
            c.set_line_width(max(sh["w"], 0.95 * s * px))
            c.stroke()
    return surf, (hx, hy)


def is_clipped(skin, shapes, hs, size, canvas=1.0):
    """Render on a padded canvas; True if any visible ink falls outside size x size."""
    pad = 8
    surf, _ = render(skin, shapes, hs, size, pad, canvas)
    side = int(round(size * canvas))
    n = side + 2 * pad
    d, st = surf.get_data(), surf.get_stride()
    for y in range(n):
        for x in range(n):
            if (x < pad or y < pad or x >= pad + side or y >= pad + side) and d[y * st + x * 4 + 3] > 12:
                return True
    return False


# ---------------------------------------------------------------- Xcursor files
XCURSOR_IMAGE = 0xfffd0002


def write_xcursor(path, images):
    """images: [(nominal, surface, (hx, hy), delay_ms)]. cairo's ARGB32 is the
    premultiplied native-endian ARGB Xcursor stores (little-endian here)."""
    toc, chunks, pos = [], [], 16 + 12 * len(images)
    for nominal, surf, (hx, hy), delay in images:
        surf.flush()
        w, h, st = surf.get_width(), surf.get_height(), surf.get_stride()
        data = bytes(surf.get_data())
        px = b"".join(data[y * st:y * st + w * 4] for y in range(h))
        chunk = struct.pack("<9I", 36, XCURSOR_IMAGE, nominal, 1, w, h, hx, hy, delay) + px
        toc.append(struct.pack("<3I", XCURSOR_IMAGE, nominal, pos))
        chunks.append(chunk)
        pos += len(chunk)
    with open(path, "wb") as f:
        f.write(b"Xcur" + struct.pack("<3I", 16, 0x10000, len(images)))
        f.write(b"".join(toc))
        f.write(b"".join(chunks))


# ---------------------------------------------------------------- build
def build_theme(skin_name, outdir, registry, keep=None, warn=None):
    skin = Skin(skin_name)
    tname = "UltimitCursor-" + skin_name
    tdir = os.path.join(outdir, tname)
    if os.path.isdir(tdir):
        shutil.rmtree(tdir)
    os.makedirs(os.path.join(tdir, "cursors"))
    rendered = {}
    for name, cur in registry.items():
        images = []
        for size in SIZES:
            for fi, shapes in enumerate(cur["frames"]):
                surf, (hx, hy) = render(skin, shapes, cur["hs"], size, 0, cur.get("canvas", 1.0))
                if warn is not None and fi == 0 and is_clipped(skin, shapes, cur["hs"], size, cur.get("canvas", 1.0)):
                    warn.append("%s/%s frame %d @%d touches the canvas edge" % (tname, name, fi, size))
                if keep is not None:
                    rendered[(name, size, fi)] = (surf, (hx, hy))
                images.append((size, surf, (hx, hy), cur["delay"]))
        write_xcursor(os.path.join(tdir, "cursors", name), images)
    for name, cur in registry.items():
        for a in cur["aliases"]:
            dst = os.path.join(tdir, "cursors", a)
            if os.path.lexists(dst):
                os.unlink(dst)
            os.symlink(name, dst)
    with open(os.path.join(tdir, "index.theme"), "w") as f:
        desc = ("Ultimit Paw cursors (%s skin): an arrow with a paw print, a cat's paw over links, "
                "a paw-print spinner" if STYLE == "classic"
                else "Ultimit Izy cursors (%s skin): white darts with an accent rim" if STYLE == "izy"
                else "Ultimit Lit cursors (%s skin): lit-edge crystal shards, bracketed links, hex-ring busy" if STYLE == "lit"
                else "Ultimit Shard cursors (%s skin): two-tone crystal shards and accent hairlines")
        f.write("[Icon Theme]\nName=%s\nComment=%s\nInherits=Adwaita\n" % (tname, desc % skin_name))
    if keep is not None:
        keep.update(rendered)
    return tdir


# ---------------------------------------------------------------- contact sheet
def contact_sheet(skin_name, registry, rendered, path):
    names = list(registry.keys())
    bgs = [("dark", "#0f1215"), ("white", "#ffffff"), ("grey", "#808890"), ("amber", None)]
    tile_w, row_h, label_w = 104, 64, 118
    cols = 3
    cell_w = label_w + tile_w * len(bgs)
    rows = math.ceil(len(names) / cols)
    anim_h = 2 * 72 + 20
    W, H = cell_w * cols, rows * row_h + anim_h + 10
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, W, H)
    c = cairo.Context(surf)
    c.set_source_rgb(0.12, 0.13, 0.15)
    c.paint()
    c.select_font_face("DejaVu Sans")
    c.set_font_size(10)

    def tile(x, y, w, h, bg):
        if bg[1] is None:
            g = cairo.LinearGradient(x, y, x + w, y + h)
            g.add_color_stop_rgb(0, *rgb("#b84d05"))
            g.add_color_stop_rgb(1, *rgb("#f8cf96"))
            c.set_source(g)
        else:
            c.set_source_rgb(*rgb(bg[1]))
        c.rectangle(x, y, w, h)
        c.fill()

    def put(name, size, frame, x, y):
        s, (hx, hy) = rendered[(name, size, frame)]
        c.set_source_surface(s, x, y)
        c.paint()
        c.set_source_rgb(1, 0, 0)
        c.rectangle(x + hx, y + hy, 1, 1)
        c.fill()

    for i, name in enumerate(names):
        col, row = i % cols, i // cols
        x0, y0 = col * cell_w, row * row_h
        c.set_source_rgb(0.85, 0.87, 0.9)
        c.move_to(x0 + 6, y0 + 36)
        c.show_text(name)
        for j, bg in enumerate(bgs):
            bx = x0 + label_w + j * tile_w
            tile(bx, y0 + 1, tile_w - 2, row_h - 2, bg)
            put(name, 24, 0, bx + 8, y0 + 4)
            put(name, 48, 0, bx + 44, y0 + 8)
    # animation strips
    y = rows * row_h + 6
    for an in ("wait", "progress"):
        if len(registry[an]["frames"]) < 2:
            continue
        for j, bg in enumerate(bgs[:2]):
            pass
        tile(0, y, W, 66, bgs[0])
        c.set_source_rgb(0.85, 0.87, 0.9)
        c.move_to(6, y + 12)
        c.show_text(an + " frames @48 / @24")
        for f in range(len(registry[an]["frames"])):
            put(an, 48, f, 130 + f * 60, y + 8)
            put(an, 24, f, 130 + f * 60 + 18, y + 8 + 52 - 24 if False else y + 8 + 50)
        y += 70
    surf.write_to_png(path)


def main(argv):
    if len(argv) < 2 or argv[1].startswith("-"):
        print(__doc__)
        return 2
    outdir = argv[1]
    sheets = None
    theme = argv[argv.index("--theme") + 1] if "--theme" in argv else THEME_QML
    global STYLE
    STYLE = argv[argv.index("--style") + 1] if "--style" in argv else user_style()
    if STYLE not in STYLES:
        print("unknown style %r (want %s)" % (STYLE, "|".join(STYLES)), file=sys.stderr)
        return 2
    found = load_skins(theme)
    acc = user_accent()
    for v in found.values():
        v["accent"] = acc or v["accent"]
    SKINS.clear()
    SKINS.update(found)
    skins = list(SKINS)
    if "--sheets" in argv:
        sheets = argv[argv.index("--sheets") + 1]
        os.makedirs(sheets, exist_ok=True)
    if "--skins" in argv:
        skins = argv[argv.index("--skins") + 1].split(",")
    os.makedirs(outdir, exist_ok=True)
    reg = build_registry()
    warns = []
    for sk in skins:
        keep = {} if sheets else None
        build_theme(sk, outdir, reg, keep, warns)
        if sheets:
            contact_sheet(sk, reg, keep, os.path.join(sheets, "contact-sheet-%s.png" % sk))
    for w in warns:
        print("warning:", w, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
