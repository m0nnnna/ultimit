#!/usr/bin/env python3
"""reel.py - helper for REEL, the Ultimit media player window.

Playback is mpv, started with app_id "ultimit-reel": the compositor pins that window above the others,
never gives it keyboard focus and lets clicks pass through it until Super+Alt is held (move / resize /
close). See compositor/src/view.c (pinned views). mpv is driven over its JSON IPC socket.

  reel.py play TARGET [--start SECS] [--title T]   play a file or URL (replaces what is playing)
  reel.py ctl pause|stop|mute|seek N|volume N      control the player
  reel.py local [DIR]                              JSON {dir, parent, places, dirs, files}
  reel.py jf status                                JSON {ok, server, user} (logged in?)
  reel.py jf login URL USER                        password in $REEL_PASS; JSON {ok, err}
  reel.py jf logout
  reel.py jf views | resume | items PARENT [START] JSON {ok, items: [...]}
  reel.py jf play ITEMID [--restart]               play from Jellyfin, resuming, and report progress
  reel.py watch ITEMID                             (internal) progress reporter for one Jellyfin item

The Jellyfin token is kept with secret-tool (libsecret) when it exists, otherwise in
~/.config/ultimit/reel-jellyfin.json (mode 0600). Only stdlib is used.
"""
import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

HOME = os.path.expanduser("~")
CONF_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "ultimit")
CONF = os.path.join(CONF_DIR, "reel.json")                 # {"folders": [...]} extra library folders
JF_CONF = os.path.join(CONF_DIR, "reel-jellyfin.json")     # {server, user, userId, deviceId[, token]}
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
SOCK = os.path.join(RUNTIME, "ultimit-reel.sock")
APP_ID = "ultimit-reel"
VERSION = "1.0"

VIDEO_EXT = {"mp4", "m4v", "mkv", "webm", "avi", "mov", "wmv", "flv", "mpg", "mpeg", "ts", "m2ts", "mts",
             "ogv", "3gp", "vob", "divx", "rmvb", "asf", "f4v"}


def out(o):
    sys.stdout.write(json.dumps(o))
    sys.stdout.write("\n")


# ------------------------------------------------------------------ mpv
def mpv_cmd(*cmd, want=False):
    """Send one IPC command; returns its data (want=True) or True. None if no player is running."""
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(2)
        s.connect(SOCK)
    except OSError:
        return None
    try:
        s.sendall((json.dumps({"command": list(cmd), "request_id": 1}) + "\n").encode())
        buf = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                return None
            buf += chunk
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                try:
                    msg = json.loads(line)
                except ValueError:
                    continue
                if msg.get("request_id") == 1:
                    if msg.get("error") != "success":
                        return None if want else False
                    return msg.get("data") if want else True
    except OSError:
        return None
    finally:
        s.close()


def mpv_alive():
    return mpv_cmd("get_property", "pid", want=True) is not None


def play(target, start=0.0, title=""):
    opts = {}
    if start and start > 1:
        opts["start"] = "%.1f" % start
    if title:
        opts["force-media-title"] = title
    if mpv_alive():
        # loadfile <url> replace <index> <options> (mpv >= 0.38)
        mpv_cmd("loadfile", target, "replace", -1, opts)
        mpv_cmd("set_property", "pause", False)
        return True
    if os.path.exists(SOCK):
        try:
            os.unlink(SOCK)
        except OSError:
            pass
    args = ["mpv", "--wayland-app-id=" + APP_ID, "--no-border", "--input-ipc-server=" + SOCK,
            "--autofit=40%", "--keep-open=yes", "--force-window=immediate", "--idle=no",
            "--title=${?media-title:${media-title}}${!media-title:REEL} — REEL",
            "--save-position-on-quit=no", "--osd-on-seek=msg-bar"]
    if start and start > 1:
        args.append("--start=%.1f" % start)
    if title:
        args.append("--force-media-title=" + title)
    args += ["--", target]
    subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    for _ in range(50):         # wait for the socket so a following ctl / watch finds it
        if mpv_alive():
            return True
        time.sleep(0.1)
    return False


def ctl(args):
    if not args:
        return False
    a = args[0]
    if a == "pause":
        return mpv_cmd("cycle", "pause")
    if a == "mute":
        return mpv_cmd("cycle", "mute")
    if a == "stop":
        return mpv_cmd("quit")
    if a == "seek" and len(args) > 1:
        return mpv_cmd("seek", float(args[1]), "relative")
    if a == "volume" and len(args) > 1:
        return mpv_cmd("add", "volume", float(args[1]))
    if a == "state":
        if not mpv_alive():
            out({"playing": False})
            return True
        out({"playing": True, "title": mpv_cmd("get_property", "media-title", want=True) or "",
             "pos": mpv_cmd("get_property", "time-pos", want=True),
             "duration": mpv_cmd("get_property", "duration", want=True),
             "paused": mpv_cmd("get_property", "pause", want=True)})
        return True
    return False


# ------------------------------------------------------------------ local library
def read_json(p, default):
    try:
        with open(p) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def places():
    res = []
    seen = set()

    def add(p, n=None):
        p = os.path.realpath(os.path.expanduser(p))
        if p in seen or not os.path.isdir(p):
            return
        seen.add(p)
        res.append({"p": p, "n": n or os.path.basename(p) or p})

    vids = None
    try:
        vids = subprocess.run(["xdg-user-dir", "VIDEOS"], capture_output=True, text=True, timeout=2).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        pass
    add(vids or os.path.join(HOME, "Videos"), "Videos")
    for f in read_json(CONF, {}).get("folders", []):
        if isinstance(f, str):
            add(f)
    add(os.path.join(HOME, "Downloads"), "Downloads")
    add(HOME, "Home")
    return res


def is_video(name):
    return name.rsplit(".", 1)[-1].lower() in VIDEO_EXT if "." in name else False


def local(d):
    pl = places()
    if not d:
        d = pl[0]["p"] if pl else HOME
    d = os.path.realpath(os.path.expanduser(d))
    o = {"ok": True, "dir": d, "parent": os.path.dirname(d) if d != "/" else "", "places": pl,
         "dirs": [], "files": []}
    try:
        ents = sorted(os.scandir(d), key=lambda e: e.name.lower())
    except OSError as e:
        o.update(ok=False, err=e.strerror or "Cannot open")
        return o
    for e in ents:
        if e.name.startswith("."):
            continue
        try:
            if e.is_dir():
                o["dirs"].append({"p": e.path, "n": e.name})
            elif e.is_file() and is_video(e.name):
                st = e.stat()
                o["files"].append({"p": e.path, "n": e.name, "size": st.st_size, "mtime": int(st.st_mtime)})
        except OSError:
            continue
    return o


# ------------------------------------------------------------------ Jellyfin
def have_secret_tool():
    return any(os.access(os.path.join(p, "secret-tool"), os.X_OK)
               for p in os.environ.get("PATH", "/usr/bin").split(os.pathsep))


SECRET_ATTRS = ["application", "ultimit-reel", "service", "jellyfin"]


def jf_conf():
    return read_json(JF_CONF, {})


def jf_save(c):
    os.makedirs(CONF_DIR, exist_ok=True)
    tmp = JF_CONF + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(c, f, indent=1)
    os.replace(tmp, JF_CONF)


def jf_token(c):
    if c.get("token"):
        return c["token"]
    if c.get("keyring") and have_secret_tool():
        try:
            r = subprocess.run(["secret-tool", "lookup"] + SECRET_ATTRS, capture_output=True, text=True, timeout=10)
            return r.stdout.strip() or None
        except (OSError, subprocess.SubprocessError):
            return None
    return None


def jf_auth_header(c, token=None):
    h = 'MediaBrowser Client="Ultimit REEL", Device="%s", DeviceId="%s", Version="%s"' % (
        socket.gethostname().replace('"', ""), c.get("deviceId", ""), VERSION)
    if token:
        h += ', Token="%s"' % token
    return h


def jf_req(c, path, token=None, body=None, method=None, timeout=15):
    url = c["server"].rstrip("/") + path
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method or ("POST" if data is not None else "GET"))
    req.add_header("Authorization", jf_auth_header(c, token))
    req.add_header("Accept", "application/json")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        raw = r.read()
    return json.loads(raw) if raw else None


def jf_err(e):
    if isinstance(e, urllib.error.HTTPError):
        return "Wrong user name or password" if e.code == 401 else "Server said %d %s" % (e.code, e.reason)
    if isinstance(e, urllib.error.URLError):
        return "Cannot reach the server (%s)" % (e.reason,)
    return str(e) or "Request failed"


def jf_login(server, user, password):
    server = server.strip().rstrip("/")
    if not server:
        return {"ok": False, "err": "Enter the server address"}
    if "://" not in server:
        server = "http://" + server
    c = jf_conf()
    c = {"server": server, "user": user, "deviceId": c.get("deviceId") or uuid.uuid4().hex}
    try:
        r = jf_req(c, "/Users/AuthenticateByName", body={"Username": user, "Pw": password})
    except Exception as e:  # noqa: BLE001 - report anything as a login error
        return {"ok": False, "err": jf_err(e)}
    token, uid = r.get("AccessToken"), (r.get("User") or {}).get("Id")
    if not token or not uid:
        return {"ok": False, "err": "Unexpected answer from the server"}
    c["userId"] = uid
    c["user"] = (r.get("User") or {}).get("Name") or user
    stored = False
    if have_secret_tool():
        try:
            p = subprocess.run(["secret-tool", "store", "--label=Ultimit REEL (Jellyfin)"] + SECRET_ATTRS,
                               input=token, text=True, capture_output=True, timeout=20)
            stored = p.returncode == 0
        except (OSError, subprocess.SubprocessError):
            stored = False
    if stored:
        c["keyring"] = True
    else:
        c["token"] = token
    jf_save(c)
    return {"ok": True, "server": server, "user": c["user"]}


def jf_logout():
    c = jf_conf()
    tok = jf_token(c)
    if tok and c.get("server"):
        try:
            jf_req(c, "/Sessions/Logout", token=tok, body={}, timeout=5)
        except Exception:  # noqa: BLE001 - best effort
            pass
    if c.get("keyring") and have_secret_tool():
        subprocess.run(["secret-tool", "clear"] + SECRET_ATTRS, capture_output=True)
    keep = {k: c[k] for k in ("server", "user", "deviceId") if k in c}
    jf_save(keep)
    return {"ok": True}


def jf_session():
    c = jf_conf()
    tok = jf_token(c)
    if not c.get("server") or not c.get("userId") or not tok:
        return None, None
    return c, tok


ITEM_FIELDS = "UserData,RunTimeTicks,ProductionYear,ChildCount"


def jf_item(c, tok, it):
    t = it.get("Type", "")
    ud = it.get("UserData") or {}
    ticks = it.get("RunTimeTicks") or 0
    pos = ud.get("PlaybackPositionTicks") or 0
    sub = ""
    if t == "Episode":
        s, e = it.get("ParentIndexNumber"), it.get("IndexNumber")
        sub = (it.get("SeriesName") or "") + (" · S%02dE%02d" % (s, e) if s is not None and e is not None else "")
    elif it.get("ProductionYear"):
        sub = str(it["ProductionYear"])
    img_id = it.get("Id")
    if not (it.get("ImageTags") or {}).get("Primary"):
        img_id = it.get("SeriesId") if it.get("SeriesPrimaryImageTag") else (it.get("ParentThumbItemId") or None)
    return {
        "id": it.get("Id"), "n": it.get("Name") or "", "type": t, "sub": sub,
        "folder": bool(it.get("IsFolder")),
        "playable": not it.get("IsFolder") and it.get("MediaType") in ("Video", "Audio"),
        "pct": round(100.0 * pos / ticks, 1) if ticks and pos else 0,
        "played": bool(ud.get("Played")),
        "mins": int(ticks / 600000000) if ticks else 0,
        "img": "%s/Items/%s/Images/Primary?maxHeight=360&quality=85&api_key=%s" % (
            c["server"], img_id, urllib.parse.quote(tok)) if img_id else "",
    }


def jf_list(kind, arg=None, start=0):
    c, tok = jf_session()
    if not c:
        return {"ok": False, "err": "Not logged in", "login": True}
    uid = c["userId"]
    try:
        if kind == "views":
            r = jf_req(c, "/Users/%s/Views" % uid, token=tok)
        elif kind == "resume":
            r = jf_req(c, "/Users/%s/Items/Resume?MediaTypes=Video&Limit=30&Fields=%s" % (uid, ITEM_FIELDS),
                       token=tok)
        else:
            q = urllib.parse.urlencode({"ParentId": arg, "SortBy": "SortName", "SortOrder": "Ascending",
                                        "Fields": ITEM_FIELDS, "StartIndex": start, "Limit": 200})
            r = jf_req(c, "/Users/%s/Items?%s" % (uid, q), token=tok)
    except Exception as e:  # noqa: BLE001
        o = {"ok": False, "err": jf_err(e)}
        if isinstance(e, urllib.error.HTTPError) and e.code == 401:
            o.update(err="The login has expired", login=True)
        return o
    items = (r or {}).get("Items") or []
    return {"ok": True, "items": [jf_item(c, tok, it) for it in items],
            "total": (r or {}).get("TotalRecordCount", len(items))}


def jf_play(item_id, restart=False):
    c, tok = jf_session()
    if not c:
        return {"ok": False, "err": "Not logged in", "login": True}
    try:
        it = jf_req(c, "/Users/%s/Items/%s" % (c["userId"], item_id), token=tok)
    except Exception as e:  # noqa: BLE001
        return {"ok": False, "err": jf_err(e)}
    start = 0.0
    if not restart:
        start = ((it.get("UserData") or {}).get("PlaybackPositionTicks") or 0) / 1e7
    title = it.get("Name") or ""
    if it.get("Type") == "Episode" and it.get("SeriesName"):
        title = "%s — %s" % (it["SeriesName"], title)
    url = "%s/Videos/%s/stream?static=true&api_key=%s" % (c["server"], item_id, urllib.parse.quote(tok))
    if not play(url, start, title):
        return {"ok": False, "err": "mpv did not start"}
    subprocess.Popen([sys.executable, os.path.abspath(__file__), "watch", item_id],
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    return {"ok": True}


def watch(item_id):
    """Report Jellyfin playback for item_id while mpv plays it: started, progress every 10 s, stopped."""
    c, tok = jf_session()
    if not c:
        return

    def report(path, pos, paused=False):
        body = {"ItemId": item_id, "PositionTicks": int((pos or 0) * 1e7), "IsPaused": bool(paused),
                "PlayMethod": "DirectPlay", "CanSeek": True}
        try:
            jf_req(c, path, token=tok, body=body, timeout=8)
        except Exception:  # noqa: BLE001 - the server being away must not stop playback
            pass

    def mine():
        p = mpv_cmd("get_property", "path", want=True)
        return isinstance(p, str) and ("/Videos/%s/" % item_id) in p

    for _ in range(100):        # the new file may take a moment to replace the old one
        if mine():
            break
        time.sleep(0.1)
    else:
        return
    pos = mpv_cmd("get_property", "time-pos", want=True) or 0
    report("/Sessions/Playing", pos)
    last = 0.0
    while True:
        time.sleep(1)
        if not mine():          # player closed or another file loaded
            break
        p = mpv_cmd("get_property", "time-pos", want=True)
        if isinstance(p, (int, float)):
            pos = p
        if time.monotonic() - last >= 10:
            last = time.monotonic()
            report("/Sessions/Playing/Progress", pos, mpv_cmd("get_property", "pause", want=True))
    report("/Sessions/Playing/Stopped", pos)


def jf_status():
    c = jf_conf()
    tok = jf_token(c)
    return {"ok": bool(c.get("userId") and tok), "server": c.get("server", ""), "user": c.get("user", "")}


# ------------------------------------------------------------------ main
def main(argv):
    if not argv:
        print(__doc__.strip())
        return 2
    cmd, rest = argv[0], argv[1:]
    if cmd == "play" and rest:
        start, title, target = 0.0, "", None
        i = 0
        while i < len(rest):
            if rest[i] == "--start" and i + 1 < len(rest):
                start = float(rest[i + 1]); i += 2
            elif rest[i] == "--title" and i + 1 < len(rest):
                title = rest[i + 1]; i += 2
            else:
                target = rest[i]; i += 1
        if target is None:
            return 2
        if "://" not in target:
            target = os.path.abspath(target)
        ok = play(target, start, title)
        out({"ok": ok} if ok else {"ok": False, "err": "mpv did not start"})
        return 0 if ok else 1
    if cmd == "ctl":
        return 0 if ctl(rest) else 1
    if cmd == "local":
        out(local(rest[0] if rest else ""))
        return 0
    if cmd == "watch" and rest:
        watch(rest[0])
        return 0
    if cmd == "jf" and rest:
        sub = rest[0]
        if sub == "status":
            out(jf_status())
        elif sub == "login" and len(rest) >= 3:
            out(jf_login(rest[1], rest[2], os.environ.get("REEL_PASS", "")))
        elif sub == "logout":
            out(jf_logout())
        elif sub in ("views", "resume"):
            out(jf_list(sub))
        elif sub == "items" and len(rest) >= 2:
            out(jf_list("items", rest[1], int(rest[2]) if len(rest) > 2 else 0))
        elif sub == "play" and len(rest) >= 2:
            out(jf_play(rest[1], "--restart" in rest))
        else:
            return 2
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
