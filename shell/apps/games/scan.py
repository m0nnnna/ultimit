#!/usr/bin/env python3
"""Ultimit Games helper (stdlib only).

  scan.py scan                      JSON: steam state, games (Steam + desktop + manual), tools, settings
  scan.py save '<json>'             atomically replace ~/.config/ultimit/games.json (legacy)
  scan.py set <id> '<json>'         merge keys into games[<id>]
  scan.py top <key> '<json>'        set a top-level key (sort, hintDismissed, ...)
  scan.py touch <id>                record last-launched = now
  scan.py session <id> '<json>'     record a finished session {start, end, held}; prints {id, name, settings}
  scan.py add-manual '<json>'       add a manual game {id,name,kind,target[,prefix,runner,proton,gameid]};
                                    same id replaces the record, and prefix/runner/proton/gameid
                                    are set authoritatively ("" clears)
  scan.py remove-manual <id> [dir]  remove a manual game (and its settings); dir also deletes that
                                    prefix, and only if it is inside Ultimit's data dir
  scan.py install-plan '<json>'     plan an installer run: {installer[,name,runner,proton,
                                    installerMode,winver,log]} -> {name, slug, prefix, runner,
                                    argv, env, notes, ...}  installerMode=1 sets PROTON_USE_WINED3D;
                                    winver win7/winxp lowers the Windows version (winxp = 32-bit
                                    prefix with the Wine runner); log=1 enables PROTON_LOG
  scan.py install-run '<json>'      run the installer from an install-plan (blocks, stdio)
  scan.py install-scan <prefix>     game executables in a prefix: {candidates: [{path, size}]}
  scan.py plan <id> [cmd ...]       print the launch plan (JSON) without running anything
  scan.py dry-log '<json argv>'     append a "would run" line to the dry-run log

games.json keys: games{<id>: options, session, played, sessions}, manual[], sort, hintDismissed and
the Games preferences modeToast, summary, gamepad (absent = on). <id> is the Steam
appid, "desktop:<desktop-file-id>" or "manual:<token>".

Environment: ULTIMIT_STEAM_ROOT (Steam root containing steamapps/), ULTIMIT_STEAM_BIN (test hook:
path of the steam binary, empty = none), ULTIMIT_DRY_RUN=1, ULTIMIT_DRY_RUN_LOG.
"""
import contextlib, fcntl, glob, json, os, re, shlex, shutil, subprocess, sys, time

HOME = os.path.expanduser("~")
DATA_HOME = os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local", "share")
CONF = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "ultimit", "games.json")
DEFAULT_PREFIX = os.path.join(DATA_HOME, "ultimit", "wine", "default")
# Proton upgrades a prefix to its own layout, so its default is separate from Wine's.
PROTON_PREFIX = os.path.join(DATA_HOME, "ultimit", "proton", "default")
SKIP_IDS = {"228980"}
SKIP_PREFIX = ("proton", "steam linux runtime", "steamworks")
EXTRA_PATH = ":/usr/games:/usr/local/games"
DXVK_DLLS = ("d3d9.dll", "d3d11.dll", "d3d10core.dll", "dxgi.dll")
NVIDIA_ENV = {"__NV_PRIME_RENDER_OFFLOAD": "1", "__GLX_VENDOR_LIBRARY_NAME": "nvidia",
              "__VK_LAYER_NV_optimus": "NVIDIA_only", "DXVK_FILTER_DEVICE_NAME": "NVIDIA"}
INTEGRATED_ENV = {"__GLX_VENDOR_LIBRARY_NAME": "mesa", "DXVK_FILTER_DEVICE_NAME": "Intel"}
STEAM_SKIP_DESKTOP = {"steam.desktop", "com.valvesoftware.Steam.desktop", "steam-runtime.desktop"}


# ---------------------------------------------------------------- VDF / Steam

def parse_vdf(text):
    tok = re.compile(r'"((?:[^"\\]|\\.)*)"|([{}])')
    stack, cur, key = [], {}, None
    for m in tok.finditer(text):
        s, brace = m.group(1), m.group(2)
        if brace == "{":
            new = {}
            if key is not None:
                cur[key] = new
            stack.append(cur)
            cur, key = new, None
        elif brace == "}":
            if stack:
                cur = stack.pop()
            key = None
        elif key is None:
            key = s
        else:
            cur[key] = re.sub(r'\\(.)', r'\1', s)
            key = None
    return cur


def read_vdf(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return parse_vdf(f.read())
    except OSError:
        return {}


def steam_candidates():
    env = os.environ.get("ULTIMIT_STEAM_ROOT")
    return [env] if env else [
        os.path.join(HOME, ".local/share/Steam"),
        os.path.join(HOME, ".steam/steam"),
        os.path.join(HOME, ".var/app/com.valvesoftware.Steam/.local/share/Steam"),
    ]


def find_root():
    for c in steam_candidates():
        if c and os.path.isdir(os.path.join(c, "steamapps")):
            return os.path.realpath(c)
    return None


def steam_data_present():
    """Has Steam ever been run? (its data dir exists) - ~/.local/share/Steam or ~/.steam."""
    cands = steam_candidates() + ([] if os.environ.get("ULTIMIT_STEAM_ROOT") else [os.path.join(HOME, ".steam")])
    return any(c and os.path.isdir(c) for c in cands)


def steam_binary():
    if "ULTIMIT_STEAM_BIN" in os.environ:
        return os.environ["ULTIMIT_STEAM_BIN"]
    return which("steam")


def steam_state(root, binary):
    """missing (not installed) | setup (installed, never run) | ready."""
    if root or steam_data_present():
        return "ready"
    return "setup" if binary else "missing"


def libraries(root):
    libs = [root]
    data = read_vdf(os.path.join(root, "steamapps", "libraryfolders.vdf"))
    data = data.get("libraryfolders", data)
    for k, v in data.items():
        p = v.get("path") if isinstance(v, dict) else (v if k.isdigit() else None)
        if not p:
            continue
        p = os.path.normpath(p if os.path.isabs(p) else os.path.join(root, p))
        if os.path.isdir(os.path.join(p, "steamapps")) and p not in libs:
            libs.append(p)
    return libs


def custom_art(root):
    """Artwork the user set in Steam: {"<appid>p": portrait, "<appid>": header, ...}."""
    out = {}
    for p in sorted(glob.glob(os.path.join(root, "userdata", "*", "config", "grid", "*"))):
        stem, ext = os.path.splitext(os.path.basename(p))
        if ext.lower() in (".jpg", ".jpeg", ".png", ".webp"):
            out.setdefault(stem, p)
    return out


def find_art(root, appid, custom=None):
    """Return (portrait, header) image paths, either may be ''. The user's own artwork wins."""
    cache = os.path.join(root, "appcache", "librarycache")
    custom = custom or {}
    def first(patterns):
        for pat in patterns:
            hits = sorted(glob.glob(os.path.join(cache, pat)))
            if hits:
                return hits[0]
        return ""
    ext = "*"
    portrait = custom.get(appid + "p") or first([
        f"{appid}/library_600x900.{ext}", f"{appid}/*/library_600x900.{ext}", f"{appid}_library_600x900.{ext}",
        f"{appid}/library_capsule.{ext}", f"{appid}/*/library_capsule.{ext}"])
    header = custom.get(appid) or first([f"{appid}/header.{ext}", f"{appid}/*/header.{ext}", f"{appid}/library_header.{ext}",
                    f"{appid}/*/library_header.{ext}", f"{appid}_header.{ext}", f"{appid}/library_hero.{ext}",
                    f"{appid}/*/library_hero.{ext}", f"{appid}_library_hero.{ext}"])
    return portrait, header


def compat_kind(root, lib, appid, installdir, mapped):
    if appid in mapped or os.path.isdir(os.path.join(lib, "steamapps", "compatdata", appid)):
        return "proton"
    d = os.path.join(lib, "steamapps", "common", installdir)
    try:
        if any(n.lower().endswith(".exe") for n in os.listdir(d)):
            return "proton"
    except OSError:
        pass
    return "native"


def scan_steam(root):
    cfg = read_vdf(os.path.join(root, "config", "config.vdf"))
    mapped = set()
    def walk(d):
        for k, v in d.items():
            if k == "CompatToolMapping" and isinstance(v, dict):
                mapped.update(v.keys())
            elif isinstance(v, dict):
                walk(v)
    walk(cfg)
    out, seen, custom = [], set(), custom_art(root)
    for lib in libraries(root):
        for mf in sorted(glob.glob(os.path.join(lib, "steamapps", "appmanifest_*.acf"))):
            st = read_vdf(mf).get("AppState", {})
            appid, name = st.get("appid", ""), st.get("name", "")
            if not appid or not name or appid in seen:
                continue
            if appid in SKIP_IDS or name.lower().startswith(SKIP_PREFIX):
                continue
            seen.add(appid)
            def num(k):
                try:
                    return int(st.get(k, 0))
                except ValueError:
                    return 0
            portrait, header = find_art(root, appid, custom)
            out.append({
                "id": appid, "appid": appid, "source": "steam", "name": name, "size": num("SizeOnDisk"),
                "lastPlayed": num("LastPlayed"), "ready": bool(num("StateFlags") & 4), "library": lib,
                "compat": compat_kind(root, lib, appid, st.get("installdir", ""), mapped),
                "portrait": portrait, "header": header, "icon": "",
            })
    return out


# ---------------------------------------------------------------- desktop entries

def app_dirs():
    """applications/ dirs in precedence order: XDG_DATA_HOME, XDG_DATA_DIRS, Flatpak exports."""
    dirs = [DATA_HOME]
    dirs += [d for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":") if d]
    dirs += [os.path.join(DATA_HOME, "flatpak", "exports", "share"), "/var/lib/flatpak/exports/share"]
    out = []
    for d in dirs:
        a = os.path.join(d, "applications")
        if a not in out:
            out.append(a)
    return out


def parse_desktop(path):
    """The [Desktop Entry] group as a dict (unlocalised keys only), or None."""
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
    except OSError:
        return None
    ent, inside = {}, False
    for ln in lines:
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        if ln.startswith("["):
            inside = ln == "[Desktop Entry]"
            continue
        if inside and "=" in ln:
            k, v = ln.split("=", 1)
            k = k.strip()
            if "[" not in k and k not in ent:
                ent[k] = v.strip()
    return ent if ent else None


def exec_argv(exec_line, name=""):
    """Desktop Exec= to an argv: field codes dropped, %% unescaped, flatpak @@ markers removed."""
    try:
        toks = shlex.split(exec_line)
    except ValueError:
        toks = exec_line.split()
    out = []
    for t in toks:
        if t in ("@@", "@@u"):
            continue
        if re.fullmatch(r"%[fFuUdDnNickvm]", t):
            if t == "%c" and name:
                out.append(name)
            continue
        t = t.replace("%%", "\0")
        t = re.sub(r"%[a-zA-Z]", "", t).replace("\0", "%")
        out.append(t)
    return out


def scan_desktop(steam_ids=(), hidden=()):
    out, seen = [], set()
    for adir in app_dirs():
        for path in sorted(glob.glob(os.path.join(adir, "**", "*.desktop"), recursive=True)):
            did = os.path.relpath(path, adir).replace(os.sep, "-")
            if did in seen:
                continue
            seen.add(did)      # first (highest precedence) wins, even if it is then skipped
            if did.startswith("ultimit-") or "desktop:" + did in hidden:
                continue       # Ultimit's own apps (GAMES itself is Categories=Game), user-hidden entries
            ent = parse_desktop(path)
            if not ent or ent.get("Type", "Application") != "Application":
                continue
            cats = [c for c in ent.get("Categories", "").split(";") if c]
            if not any("Game" in c for c in cats):
                continue
            if ent.get("NoDisplay", "").lower() == "true" or ent.get("Hidden", "").lower() == "true":
                continue
            ex = ent.get("Exec", "")
            if not ex or did in STEAM_SKIP_DESKTOP or "steam://rungameid/" in ex:
                continue
            argv = exec_argv(ex, ent.get("Name", ""))
            if not argv or os.path.basename(argv[0]) == "steam":
                continue
            if ent.get("Terminal", "").lower() == "true":
                argv = ["x-terminal-emulator", "-e"] + argv
            out.append({
                "id": "desktop:" + did, "source": "app", "kind": "desktop", "name": ent.get("Name") or did[:-8],
                "comment": ent.get("Comment", ""), "icon": ent.get("Icon", ""), "exec": argv,
                "cwd": ent.get("Path", ""), "desktopFile": path, "flatpak": argv[0] == "flatpak",
                "lastPlayed": 0, "size": 0, "ready": True, "portrait": "", "header": "",
            })
    return out


def manual_games(conf):
    out = []
    for m in conf.get("manual", []):
        if not isinstance(m, dict) or not str(m.get("id", "")).startswith("manual:") or not m.get("name"):
            continue
        kind = "wine" if m.get("kind") == "wine" else "command"
        out.append({
            "id": m["id"], "source": "app", "kind": kind, "manual": True, "name": str(m["name"]),
            "target": str(m.get("target", "")), "icon": "", "lastPlayed": 0, "size": 0, "ready": True,
            "portrait": "", "header": "",
        })
    return out


# ---------------------------------------------------------------- settings

def which(n):
    return shutil.which(n, path=os.environ.get("PATH", "") + EXTRA_PATH) or ""


def has_nvidia():
    return os.path.exists("/proc/driver/nvidia")


def normalize(d):
    d = d if isinstance(d, dict) else {}
    if not isinstance(d.get("games"), dict):
        d["games"] = {}
    if not isinstance(d.get("manual"), list):
        d["manual"] = []
    if not isinstance(d.get("hidden"), list):
        d["hidden"] = []       # game ids ("desktop:<file>") hidden from the library
    return d


def load_settings():
    try:
        with open(CONF) as f:
            return normalize(json.load(f))
    except (OSError, ValueError):
        return normalize({})


@contextlib.contextmanager
def locked():
    os.makedirs(os.path.dirname(CONF), exist_ok=True)
    with open(CONF + ".lock", "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        yield


def write_settings(data):
    os.makedirs(os.path.dirname(CONF), exist_ok=True)
    tmp = CONF + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2, sort_keys=True)
    os.replace(tmp, CONF)


def update(fn):
    with locked():
        d = load_settings()
        fn(d)
        write_settings(d)


def touch(gid):
    if gid:
        update(lambda d: d["games"].setdefault(gid, {}).__setitem__("lastLaunched", int(time.time())))


def effective(g, nvidia=None):
    """Per-game options with defaults applied (same defaults as the Games window)."""
    nvidia = has_nvidia() if nvidia is None else nvidia
    g = g if isinstance(g, dict) else {}
    gpu = g.get("gpu", "discrete" if nvidia else "auto")
    gpu = {"nvidia": "discrete"}.get(gpu, gpu)
    if gpu not in ("auto", "discrete", "integrated"):
        gpu = "auto"
    res = str(g.get("scopeRes", "") or "")
    try:
        fps = int(g.get("scopeFps", 0) or 0)
    except (TypeError, ValueError):
        fps = 0
    return {
        "gpu": gpu, "gamemode": g.get("gamemode", True) is True, "overlay": g.get("overlay") is True,
        "gamescope": g.get("gamescope") is True,
        "scopeRes": res if re.fullmatch(r"\d{3,5}x\d{3,5}", res) else "",
        "scopeFps": fps if 1 <= fps <= 1000 else 0,
        "dxvk": g.get("dxvk", True) is True, "args": str(g.get("args", "") or ""),
        "env": str(g.get("env", "") or ""), "prefix": str(g.get("prefix", "") or "default") or "default",
        "runner": "proton" if g.get("runner") == "proton" else "wine",
        "proton": str(g.get("proton", "") or ""), "gameid": str(g.get("gameid", "") or "").strip() or "umu-default",
        "lastLaunched": int(g.get("lastLaunched", 0) or 0),
    }


def parse_env(text):
    """'A=1 B="x y"' (spaces or newlines) -> {A:'1', B:'x y'}; invalid names are dropped."""
    out = {}
    try:
        toks = shlex.split(text.replace("\n", " "))
    except ValueError:
        toks = text.split()
    for t in toks:
        k, eq, v = t.partition("=")
        if eq and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", k):
            out[k] = v
    return out


def split_args(text):
    try:
        return shlex.split(text)
    except ValueError:
        return text.split()


# ---------------------------------------------------------------- launch planning

def dxvk_dir():
    for c in (os.environ.get("ULTIMIT_DXVK_DIR"), os.path.join(DATA_HOME, "ultimit", "dxvk", "current"),
              "/opt/ultimit/dxvk/current"):
        if c and os.path.isdir(os.path.join(c, "x64")):
            return c
    return ""


def prefix_path(opt):
    if not opt or opt == "default":
        return DEFAULT_PREFIX
    return os.path.abspath(os.path.expanduser(opt))


def find_protons():
    """Installed Proton builds [{name, path}]: custom tools (compatibilitytools.d) first, then Valve's
    (<library>/steamapps/common/Proton*). A build is valid if it has a `proton` script."""
    dirs = []
    for c in steam_candidates() + ([] if os.environ.get("ULTIMIT_STEAM_ROOT") else [os.path.join(HOME, ".steam/root")]):
        if c:
            dirs.append(os.path.join(c, "compatibilitytools.d"))
    custom = [d for t in dirs for d in sorted(glob.glob(os.path.join(t, "*")))]
    root = find_root()
    valve = []
    for lib in libraries(root) if root else []:
        valve += sorted(glob.glob(os.path.join(lib, "steamapps", "common", "Proton*")))
    out, seen = [], set()
    for d in custom + valve:
        real = os.path.realpath(d)
        if real in seen or not os.path.isfile(os.path.join(d, "proton")):
            continue
        seen.add(real)
        out.append({"name": os.path.basename(d), "path": d})
    return out


def auto_proton(protons):
    """Path of the Proton to use when none is chosen: newest GE/DW custom build, else Proton -
    Experimental, else any Valve Proton; "" lets umu fetch UMU-Proton itself."""
    def custom(p):
        return "compatibilitytools.d" in p["path"]
    ge = sorted((p for p in protons if custom(p) and ("GE-Proton" in p["name"] or "DW-Proton" in p["name"])),
                key=lambda p: [int(n) if n.isdigit() else 0 for n in re.split(r"(\d+)", p["name"])])
    if ge:
        return ge[-1]["path"]
    exp = [p for p in protons if p["name"] == "Proton - Experimental"]
    valve = [p for p in protons if not custom(p)]
    pick = exp or valve or [p for p in protons if custom(p)]
    return pick[0]["path"] if pick else ""


def install_dxvk(prefix, src):
    """Copy DXVK's d3d9/d3d10core/d3d11/dxgi into the prefix (x64 -> system32, x32 -> syswow64,
    or system32 for a pure 32-bit prefix). Returns the list of files written."""
    win = os.path.join(prefix, "drive_c", "windows")
    sys32, wow = os.path.join(win, "system32"), os.path.join(win, "syswow64")
    try:
        with open(os.path.join(prefix, "system.reg"), errors="replace") as f:
            win32 = "#arch=win32" in f.read(512)
    except OSError:
        win32 = False
    pairs = [(os.path.join(src, "x32"), sys32)] if win32 else [(os.path.join(src, "x64"), sys32)]
    if not win32 and os.path.isdir(wow):
        pairs.append((os.path.join(src, "x32"), wow))
    done = []
    for sdir, tdir in pairs:
        os.makedirs(tdir, exist_ok=True)
        for dll in DXVK_DLLS:
            s, t = os.path.join(sdir, dll), os.path.join(tdir, dll)
            if os.path.isfile(s) and not (os.path.isfile(t) and os.path.getsize(t) == os.path.getsize(s)):
                shutil.copyfile(s, t)
                done.append(t)
    return done


def find_game(gid):
    conf = load_settings()
    if gid.startswith("manual:"):
        return next((g for g in manual_games(conf) if g["id"] == gid), None)
    if gid.startswith("desktop:"):
        return next((g for g in scan_desktop() if g["id"] == gid), None)
    return None


def game_name(gid):
    """Library name of a game, '' when it is not in the library (a Steam shortcut, say)."""
    if gid.isdigit():
        root = find_root()
        for lib in libraries(root) if root else []:
            name = read_vdf(os.path.join(lib, "steamapps", "appmanifest_%s.acf" % gid)).get("AppState", {}).get("name", "")
            if name:
                return name
        return ""
    game = find_game(gid)
    return game["name"] if game else ""


def record_session(gid, s):
    """Store a finished session {start, end (epoch s), held} as the game's latest and add it to its
    totals (played seconds, sessions). Games outside the library are only named, not stored."""
    start, end = int(s["start"]), int(s["end"])
    if end <= start:
        raise ValueError("session ends before it starts")
    name, rec = game_name(gid), {}
    def put(d):
        g = d["games"].setdefault(gid, {})
        g["session"] = {"start": start, "end": end, "held": int(s.get("held", 0) or 0)}
        g["played"] = int(g.get("played", 0) or 0) + end - start
        g["sessions"] = int(g.get("sessions", 0) or 0) + 1
        rec.update(g)
    if name:
        update(put)
    return {"id": gid, "name": name, "settings": rec}


def map_drives(prefix, mounts=None):
    """Give each mounted external drive (under /run/media, /media, /mnt) a free Windows drive
    letter, G: onward, in an existing prefix, so installers can see and target it. Mappings that
    already point at a mount are kept. Returns the [(letter, mountpoint)] added."""
    dd = os.path.join(prefix, "dosdevices")
    if not os.path.isdir(dd):
        return []
    if mounts is None:
        mounts = []
        with open("/proc/mounts") as f:
            for line in f:
                mp = line.split()[1].replace("\\040", " ")
                if mp.startswith(("/run/media/", "/media/", "/mnt/")) and os.path.isdir(mp) and mp not in mounts:
                    mounts.append(mp)
    have = {os.path.realpath(os.path.join(dd, n)) for n in os.listdir(dd) if len(n) == 2 and n[1] == ":"}
    free = [c for c in "ghijklmnopqrstuvwxy" if not os.path.lexists(os.path.join(dd, c + ":"))]
    added = []
    for mp in mounts:
        if os.path.realpath(mp) in have or not free:
            continue
        letter = free.pop(0)
        os.symlink(mp, os.path.join(dd, letter + ":"))
        added.append((letter, mp))
    return added


def plan(gid, argv=None, game=None):
    """Everything needed to launch <gid>: {id, argv, env (delta), cwd, pre[], notes[]}.
    argv given  -> wrap that command (Steam `ultimit-game-run %command%`, or an explicit command).
    otherwise   -> resolve the command from the desktop entry / manual record."""
    conf = load_settings()
    o = effective(conf["games"].get(gid))
    notes, pre, env, cwd = [], [], {}, ""
    steam = gid.isdigit()
    game = game or (None if steam else find_game(gid))
    wine = proton = False
    if argv:
        cmd = list(argv)
    elif steam:
        raise ValueError("Steam titles launch through Steam; use `ultimit-game-run %command%` as their launch option")
    elif game is None:
        raise ValueError("unknown game: " + gid)
    elif game["kind"] == "wine":
        wine = True
        proton = o["runner"] == "proton"
        exe = os.path.expanduser(game["target"])
        runner = "umu-run" if proton else "wine"
        cmd = [which(runner) or runner, exe]
        cwd = os.path.dirname(os.path.abspath(exe))
        if not os.path.isfile(exe):
            notes.append("executable not found: " + exe)
        if not which(runner):
            notes.append("umu-run is not installed" if proton else "wine is not installed")
    elif game["kind"] == "command":
        cmd = split_args(os.path.expanduser(game["target"])) or ["true"]
    else:
        cmd = list(game["exec"])
        cwd = game.get("cwd", "")

    if proton:
        # umu creates/upgrades the prefix itself; Proton ships DXVK + vkd3d-proton
        pfx = PROTON_PREFIX if o["prefix"] == "default" else prefix_path(o["prefix"])
        if not os.path.isdir(pfx):
            pre.append({"step": "mkdir", "prefix": pfx})
        env.update({"WINEPREFIX": pfx, "GAMEID": o["gameid"]})
        pp = o["proton"] if o["proton"] and os.path.isfile(os.path.join(o["proton"], "proton")) else ""
        if o["proton"] and not pp:
            notes.append("Proton not found: " + o["proton"] + "; choosing automatically")
        pp = pp or auto_proton(find_protons())
        if pp:
            env["PROTONPATH"] = pp
        else:
            notes.append("no Proton installed; umu-run will download UMU-Proton itself")
    elif wine:
        pfx = prefix_path(o["prefix"])
        env.update({"WINEPREFIX": pfx, "WINEDEBUG": "-all", "DXVK_LOG_LEVEL": "none"})
        if not os.path.exists(os.path.join(pfx, "system.reg")):
            pre.append({"step": "wineboot", "prefix": pfx})
        if o["dxvk"]:
            src = dxvk_dir()
            if src:
                pre.append({"step": "dxvk", "prefix": pfx, "src": src})
                env["WINEDLLOVERRIDES"] = "d3d9,d3d10core,d3d11,dxgi=n,b"
            else:
                notes.append("DXVK not found (scripts/get-dxvk.sh); using Wine's own Direct3D")

    if o["gpu"] == "discrete":
        if has_nvidia():
            env.update(NVIDIA_ENV)
        else:
            notes.append("no NVIDIA driver loaded; GPU left on auto")
    elif o["gpu"] == "integrated":
        env.update(INTEGRATED_ENV)

    # Wrappers, innermost first:  gamescope -f -- gamemoderun mangohud <cmd>  (same order as the Steam launch string)
    if o["overlay"]:
        if wine:
            if which("mangohud"):
                env["MANGOHUD"] = "1"      # Vulkan layer (DXVK); 64-bit only
            else:
                notes.append("mangohud not installed, skipping overlay")
        elif which("mangohud"):
            cmd = ["mangohud"] + cmd
        else:
            notes.append("mangohud not installed, skipping overlay")
    if o["gamemode"]:
        if which("gamemoderun"):
            cmd = ["gamemoderun"] + cmd
        else:
            notes.append("gamemoderun not installed, skipping GameMode")
    if o["gamescope"]:
        if which("gamescope"):
            gs = ["gamescope", "-f"]
            if o["scopeRes"]:
                w, h = o["scopeRes"].split("x")
                gs += ["-w", w, "-h", h, "-W", w, "-H", h]
            if o["scopeFps"]:
                gs += ["-r", str(o["scopeFps"])]
            cmd = gs + ["--"] + cmd
        else:
            notes.append("gamescope not installed, skipping Gamescope")

    env.update(parse_env(o["env"]))
    extra = split_args(o["args"])
    if extra:
        # extra launch arguments go after the game's own command line
        cmd = cmd + extra

    # Flatpak: the sandbox does not inherit the environment, pass it with --env=.
    if "flatpak" in cmd and "run" in cmd:
        i = cmd.index("run")
        cmd = cmd[:i + 1] + ["--env=%s=%s" % kv for kv in env.items()] + cmd[i + 1:]
    return {"id": gid, "argv": cmd, "env": env, "cwd": cwd, "pre": pre, "notes": notes}


def dry_run():
    return os.environ.get("ULTIMIT_DRY_RUN") == "1"


def dry_log(obj):
    path = os.environ.get("ULTIMIT_DRY_RUN_LOG") or os.path.join(HOME, ".cache", "ultimit", "dry-run.log")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    line = "DRYRUN " + json.dumps(obj, sort_keys=True)
    with open(path, "a") as f:
        f.write(line + "\n")
    print(line, file=sys.stderr)


# ---------------------------------------------------------------- installer flow
# "Add game" with an installer .exe: the dialog asks install-plan for a fresh per-game
# prefix and the argv/env to run the installer, runs it via install-run, then offers the
# executables install-scan found. The chosen one is registered with add-manual (kind wine),
# so launching reuses the normal plan() path (umu/Proton, GameMode, GPU, ...).

# Directory fragments are matched against the path below drive_c (so a prefix living in
# /tmp or a folder named "windows-games" is not filtered out); name fragments against the
# basename only (so "Crashlands.exe" is not caught by "crash"-style debris names).
INSTALLER_SKIP_DIRS = ("/windows/", "/appdata/", "/$", "/tmp/", "/temp/",
                       "/users/public/", "/program files/common files/",
                       "/program files (x86)/common files/")
INSTALLER_SKIP_NAMES = ("unins", "uninstall", "setup.exe", "setup_", "installer", "updater",
                        "update.exe", "redist", "directx", "dotnet", "vcred", "vcruntime",
                        "dxsetup", "__installer")


def installer_name(path):
    """Display name from an installer filename: setup_the_witcher_2_1.0.2_(12345).exe ->
    'the witcher 2'."""
    stem = os.path.splitext(os.path.basename(path))[0]
    for pfx in ("setup_", "setup-", "install_", "install-"):
        if stem.lower().startswith(pfx):
            stem = stem[len(pfx):]
    stem = re.sub(r"[\s._-]*\(\d+\)$", "", stem)                 # GOG build number
    stem = re.sub(r"[_-]?v?\d+(\.\d+)+[a-z]*$", "", stem, flags=re.I)
    stem = re.sub(r"[._-]+", " ", stem).strip(" -_")
    return " ".join(stem.split()) or os.path.basename(path)


def slugify(name):
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    return slug or "game"


def install_plan(installer, name="", runner="proton", proton="", installer_mode=True,
                 winver="win10", log=False):
    """Where and how to run an installer .exe. JSON-safe dict; raises ValueError.

    installer_mode maximizes the chance the installer completes: WineD3D instead of
    DXVK (Proton), an older Windows version when asked (XP implies a 32-bit prefix
    with the Wine runner), and an optional Proton log for failed installs."""
    installer = os.path.abspath(os.path.expanduser(installer))
    if not os.path.isfile(installer):
        raise ValueError("installer not found: " + installer)
    name = (name or "").strip() or installer_name(installer)
    base = os.path.dirname(PROTON_PREFIX)                        # ~/.local/share/ultimit/proton
    slug, n = slugify(name), 2
    prefix = os.path.join(base, slug)
    while os.path.exists(prefix):
        slug, n = "%s-%d" % (slugify(name), n), n + 1
        prefix = os.path.join(base, slug)
    notes, env = [], {"WINEPREFIX": prefix, "GAMEID": "umu-" + slug}
    pp = ""
    if runner == "proton":
        if not which("umu-run"):
            notes.append("umu-run is not installed; install umu-launcher")
        argv = [which("umu-run") or "umu-run", installer]
        if installer_mode:
            env["PROTON_USE_WINED3D"] = "1"      # DXVK is for games; some installers crash on it
        if proton and os.path.isfile(os.path.join(proton, "proton")):
            pp = proton
        elif proton:
            notes.append("Proton not found: " + proton + "; choosing automatically")
        pp = pp or auto_proton(find_protons())
        if pp:
            env["PROTONPATH"] = pp
        else:
            notes.append("no Proton installed; umu-run will download UMU-Proton itself")
        if log:
            env["PROTON_LOG"] = "1"
    else:
        runner = "wine"
        if not which("wine"):
            notes.append("wine is not installed")
        argv = [which("wine") or "wine", installer]
        env["WINEDEBUG"] = "-all"
    winver = winver if winver in ("win10", "win11", "win7", "winxp") else "win10"
    if winver == "winxp" and runner == "wine":
        env["WINEARCH"] = "win32"                # fresh prefix, so the arch can still be chosen
    return {"name": name, "slug": slug, "prefix": prefix, "runner": runner, "proton": pp,
            "gameid": env["GAMEID"], "installer": installer, "installer_mode": installer_mode,
            "winver": winver, "log": bool(log), "argv": argv, "env": env, "notes": notes}


def install_run(plan):
    """Run the installer from a plan (blocking, inherits stdio).

    Applies the plan's Windows version first when it is older than 10 (the prefix is
    fresh, so the registry write is cheap). Returns {rc[, error]}."""
    env = dict(os.environ)
    env.update(plan["env"])
    os.makedirs(plan["prefix"], exist_ok=True)
    runner = plan["argv"][0]
    winver = plan.get("winver", "win10")
    steps = [plan["argv"]]
    if winver not in ("", "win10", "win11"):
        if plan.get("runner") == "proton":
            setup = [[runner, "wineboot", "-u"]]
        else:
            setup = [[which("wineboot") or "wineboot", "-u"]]
        setup.append([runner, "reg", "add", r"HKCU\Software\Wine", "/v", "Version",
                      "/d", winver, "/f"])
        steps = setup + steps
    rc = 0
    map_ok = os.environ.get("ULTIMIT_NO_DRIVE_MAP") != "1"       # test hook
    if map_ok and not os.path.isdir(os.path.join(plan["prefix"], "dosdevices")) and steps[0] is plan["argv"]:
        # fresh prefix: create it first so the drives can be mapped before the installer starts
        if plan.get("runner") == "proton":
            steps = [[runner, "wineboot", "-u"]] + steps
        else:
            steps = [[which("wineboot") or "wineboot", "-u"]] + steps
    try:
        for cmd in steps:
            if map_ok and cmd is plan["argv"]:
                try:
                    map_drives(plan["prefix"])
                except OSError as e:
                    print("ultimit: drive mapping failed: %s" % e, file=sys.stderr)
            rc = subprocess.call(cmd, env=env,
                                 cwd=os.path.dirname(plan["installer"]) or None)
            if cmd is not plan["argv"] and rc != 0:
                print("ultimit: setup step failed (%d): %s" % (rc, " ".join(cmd)),
                      file=sys.stderr)
        return {"rc": rc}
    except OSError as e:
        return {"rc": 127, "error": str(e)}


def scan_prefix(prefix):
    """Game executables under a prefix's drive_c (installer debris filtered out),
    largest first: [{path, size}]."""
    drive = os.path.join(prefix, "drive_c")
    out = []
    if os.path.isdir(drive):
        for dirpath, dirnames, filenames in os.walk(drive):
            dirnames[:] = sorted(dirnames)
            for fn in sorted(filenames):
                if not fn.lower().endswith(".exe"):
                    continue
                full = os.path.join(dirpath, fn)
                rel = full.lower().split("drive_c", 1)[-1]
                if any(tok in rel for tok in INSTALLER_SKIP_DIRS) \
                        or any(tok in fn.lower() for tok in INSTALLER_SKIP_NAMES):
                    continue
                out.append({"path": full, "size": os.path.getsize(full)})
    out.sort(key=lambda c: -c["size"])
    return out


# ---------------------------------------------------------------- scan / CLI

def scan():
    root = find_root()
    conf = load_settings()
    binary = steam_binary()
    steam = scan_steam(root) if root else []
    apps = scan_desktop(hidden=set(conf.get("hidden", []))) + manual_games(conf)
    for g in apps:
        g["lastPlayed"] = effective(conf["games"].get(g["id"]))["lastLaunched"]
    games = steam + apps
    games.sort(key=lambda g: (-g["lastPlayed"], g["name"].lower()))
    dx = dxvk_dir()
    return {
        "steamRoot": root or "", "steamBinary": bool(binary), "steamState": steam_state(root, binary),
        "games": games,
        "tools": {"gamemode": bool(which("gamemoderun")), "mangohud": bool(which("mangohud")),
                  "gamescope": bool(which("gamescope")), "nvidia": has_nvidia(), "wine": bool(which("wine")),
                  "umu": bool(which("umu-run")),
                  "dxvk": bool(dx), "dxvkDir": dx},
        "protons": find_protons(), "winePrefix": DEFAULT_PREFIX, "home": HOME, "dryRun": dry_run(),
        "settings": conf,
    }


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "scan"
    if cmd == "scan":
        print(json.dumps(scan()))
    elif cmd == "save":
        with locked():
            write_settings(normalize(json.loads(argv[2])))
    elif cmd == "set":
        patch = json.loads(argv[3])
        update(lambda d: d["games"].setdefault(argv[2], {}).update(patch))
    elif cmd == "top":
        update(lambda d: d.__setitem__(argv[2], json.loads(argv[3])))
    elif cmd == "touch":
        touch(argv[2])
    elif cmd == "session":
        print(json.dumps(record_session(argv[2], json.loads(argv[3]))))
    elif cmd == "add-manual":
        m = json.loads(argv[2])
        if not (str(m.get("id", "")).startswith("manual:") and str(m.get("name", "")).strip()
                and m.get("kind") in ("wine", "command") and str(m.get("target", "")).strip()):
            sys.exit("add-manual: need id (manual:..), name, kind (wine|command) and target")
        rec = {k: str(m[k]).strip() for k in ("id", "name", "kind", "target")}
        def add(d):
            d["manual"] = [x for x in d["manual"] if x.get("id") != rec["id"]] + [rec]
            g = d["games"].setdefault(rec["id"], {})
            for k in ("prefix", "runner", "proton", "gameid"):
                g[k] = str(m.get(k, "") or "")     # authoritative: "" clears a stale value
        update(add)
    elif cmd == "remove-manual":
        def rm(d):
            d["manual"] = [x for x in d["manual"] if x.get("id") != argv[2]]
            d["games"].pop(argv[2], None)
        update(rm)
        if len(argv) > 3 and argv[3]:
            root = os.path.realpath(os.path.join(DATA_HOME, "ultimit")) + os.sep
            target = os.path.realpath(os.path.expanduser(argv[3]))
            if not target.startswith(root) or not os.path.isdir(target):
                sys.exit("refusing to delete: " + target)
            shutil.rmtree(target)
            print("deleted " + target)
    elif cmd == "install-plan":
        opts = json.loads(argv[2])
        print(json.dumps(install_plan(opts.get("installer", ""), opts.get("name", ""),
                                      opts.get("runner", "proton"), opts.get("proton", ""),
                                      opts.get("installerMode", True), opts.get("winver", "win10"),
                                      opts.get("log", False)), indent=2))
    elif cmd == "install-run":
        print(json.dumps(install_run(json.loads(argv[2]))))
    elif cmd == "install-scan":
        print(json.dumps({"candidates": scan_prefix(argv[2])}))
    elif cmd == "plan":
        print(json.dumps(plan(argv[2], argv[3:] or None), indent=2))
    elif cmd == "dry-log":
        dry_log({"direct": json.loads(argv[2])})
    else:
        sys.exit("usage: scan.py scan|save|set|top|touch|session|add-manual|remove-manual|plan|dry-log")


if __name__ == "__main__":
    main(sys.argv)
