#!/usr/bin/python3 -I
"""vaultd.py - the Ultimit vault service: Bitwarden for the desktop (VAULT app, Super+P fill, passkeys).

One per session, started on demand by vault.py. It runs Bitwarden's official CLI (`bw`) and keeps the
unlocked vault only in its own memory; nothing decrypted is written to disk. Clients talk to it over a
Unix socket that only this user can open ($XDG_RUNTIME_DIR/ultimit-vault/sock, dir 0700, peer uid
checked). One JSON request per connection, one JSON reply:

  {"cmd": "status"}                                    state, server, email, last sync, item count
  {"cmd": "server", "url": "us"|"eu"|"https://..."}    pick the server (only while logged out)
  {"cmd": "login", "email", "password", "method"?}     -> {ok} | {need: "code", prompt, token}
  {"cmd": "login-code", "token", "code"}               answer a two-step / new-device prompt
  {"cmd": "login-apikey", "clientId", "clientSecret"}  then unlock with the master password
  {"cmd": "unlock", "password"} | {"cmd": "lock"} | {"cmd": "logout"} | {"cmd": "sync"}
  {"cmd": "list", "query"?}                            items without secrets
  {"cmd": "get", "id"}                                 one item with its secrets (VAULT shows it)
  {"cmd": "copy", "id", "field": "username"|"password"|"totp"}   clipboard, cleared after a while
  {"cmd": "totp", "id"}                                current code + seconds left
  {"cmd": "generate", "length"?}                       a new random password
  {"cmd": "match", "app", "title"}                     fill popup: entries mapped to / looking like that window
  {"cmd": "fill", "id", "what"?, "app"?, "title"?, "remember"?, "enter"?}
                                                       type into the focused window (what: login | username |
                                                       password | totp); remember maps the entry to the app
  {"cmd": "mappings"} | {"cmd": "unmap", "app", "title", "id"}   the remembered app -> entry list
  {"cmd": "key-pending"} | {"cmd": "key-answer", "id", "allow", "choice"?}   the passkey prompt (VaultKey.qml)

Ente Auth (ente.py; its key lives in Bitwarden, so these work only while unlocked):
  {"cmd": "ente-status"}                               signed in?, email, code count, last sync, error
  {"cmd": "ente-login", "email", "password", "host"?}  -> {ok} | {need: ["otp"?, "totp"?], prompt, token}
  {"cmd": "ente-login-code", "token", "otp"?, "totp"?} | {"cmd": "ente-logout"} | {"cmd": "ente-sync"}
  {"cmd": "codes", "query"?}                           the codes with their current values (no secrets)
  {"cmd": "code-copy", "id"} | {"cmd": "code-fill", "id", "app"?, "enter"?}

Passkeys: while unlocked, vaultd is also a FIDO2 security key (passkey.py, through the root relay
ultimit-passkey-relay), so browsers and apps can make and use passkeys stored in Bitwarden. Every use asks
first on screen; "passkeys": false in vault.json turns it off.

Passwords reach `bw` through a pipe (--passwordfile /dev/fd/N), never argv; the session key only in
bw's environment. The vault locks itself after `lockAfterMinutes` without use and whenever the screen
locks (LockScreen.qml runs `vault.py lock`).

Settings: ~/.config/ultimit/vault.json  {"lockAfterMinutes": 30, "clipboardClearSeconds": 30, "passkeys": true}
Test hooks (normal user only): VAULT_BW=<bw program>, VAULT_DIR=<data dir>, VAULT_SOCK=<socket path>,
VAULT_RELAY=<passkey relay socket>, VAULT_ENTE=<ente program>.
"""
import base64
import copy
import hashlib
import hmac
import json
import os
import pty
import re
import secrets
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
import urllib.parse

_dev = os.getuid() != 0
HERE = os.path.dirname(os.path.abspath(__file__))
PREFIX = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))     # /opt/ultimit
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
SOCK = (_dev and os.environ.get("VAULT_SOCK")) or os.path.join(RUNTIME, "ultimit-vault", "sock")
DATA = (_dev and os.environ.get("VAULT_DIR")) or os.path.join(
    os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "ultimit", "vault")
CONFIG = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "ultimit", "vault.json")
MAPS = os.path.join(DATA, "mappings.json")      # [{"app", "title", "id"}]  remembered app -> entry
CLIP_PAUSE = os.path.join(RUNTIME, "ultimit-vault", "clip-skip")   # clip.py: don't record the next copy
SERVERS = {"us": "https://vault.bitwarden.com", "eu": "https://vault.bitwarden.eu"}


def find_bw():
    for p in ((_dev and os.environ.get("VAULT_BW")) or "", os.path.join(PREFIX, "bitwarden", "bw"),
              "/opt/ultimit/bitwarden/bw", shutil.which("bw") or ""):
        if p and os.access(p, os.X_OK):
            return p
    return ""


def settings():
    s = {"lockAfterMinutes": 30, "clipboardClearSeconds": 30, "passkeys": True}
    try:
        with open(CONFIG) as f:
            s.update({k: v for k, v in json.load(f).items() if k in s and isinstance(v, (int, float))})
    except (OSError, ValueError, AttributeError):
        pass
    return s


class BwError(Exception):
    pass


class Vault:
    def __init__(self):
        self.lock = threading.RLock()
        self.session = None          # bw session key while unlocked
        self.items = []              # decrypted items while unlocked
        self.folders = {}
        self.last_use = time.time()
        self.logins = {}             # token -> pending interactive `bw login` (pty)
        self.status_cache = None
        self.clip = None             # (secret, deadline) we put on the clipboard
        self.syncing = False
        self.device = None           # passkey.Device while unlocked
        self.prompt = None           # the passkey question on screen: {id, kind, info, done, answer}
        if HERE not in sys.path:     # python -I leaves the script's own directory off the path
            sys.path.insert(0, HERE)
        import ente
        self.ente = ente.Ente(self, DATA, PREFIX, _dev, BwError)

    # ---------------------------------------------------------------- bw
    def env(self, session=True):
        e = {k: v for k, v in os.environ.items() if not k.startswith("BW_")}
        e["BITWARDENCLI_APPDATA_DIR"] = os.path.join(DATA, "bw")
        e["BW_NOINTERACTION"] = "true"
        e["NODE_NO_WARNINGS"] = "1"
        if session and self.session:
            e["BW_SESSION"] = self.session
        return e

    def bw(self, *args, password=None, session=True, timeout=120, env_extra=None, data=None):
        """data: an object for `bw create|edit`, handed over base64-encoded on stdin (it may hold a key)."""
        prog = find_bw()
        if not prog:
            raise BwError("Bitwarden's command-line tool isn't installed (run the Ultimit update).")
        os.makedirs(os.path.join(DATA, "bw"), mode=0o700, exist_ok=True)
        cmd = [prog, *args]
        fds = ()
        r = None
        if password is not None:
            r, w = os.pipe()
            os.write(w, password.encode() + b"\n")   # a pipe holds 64 KB; a password is far less
            os.close(w)
            cmd += ["--passwordfile", f"/dev/fd/{r}"]
            fds = (r,)
        env = self.env(session)
        if env_extra:
            env.update(env_extra)
        try:
            p = subprocess.run(cmd + ["--nointeraction", "--response"], env=env, pass_fds=fds,
                               input=None if data is None else base64.b64encode(json.dumps(data).encode()).decode(),
                               stdin=subprocess.DEVNULL if data is None else None,
                               capture_output=True, text=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise BwError("Bitwarden didn't answer in time. Check the network and try again.")
        finally:
            if r is not None:
                os.close(r)
        try:
            o = json.loads(p.stdout)
        except ValueError:
            raise BwError(_first_line(p.stderr) or _first_line(p.stdout) or "Bitwarden's tool failed.")
        if not o.get("success"):
            raise BwError(o.get("message") or "Bitwarden refused that.")
        d = o.get("data")
        if isinstance(d, dict):
            if d.get("object") in ("string", "list"):
                return d.get("data")
            if d.get("object") == "template":
                return d.get("template")
        return d

    def status(self):
        try:
            st = self.bw("status", session=bool(self.session), timeout=30)
        except BwError as e:
            return {"ok": False, "error": str(e), "installed": bool(find_bw())}
        state = st.get("status", "unauthenticated")
        if state == "unlocked" and not self.session:
            state = "locked"     # unlocked for some other bw session, not ours
        if state != "unlocked" and self.session:
            self.forget()
        url = st.get("serverUrl") or SERVERS["us"]
        server = next((k for k, v in SERVERS.items() if url.rstrip("/") == v), "custom")
        return {"ok": True, "installed": True, "state": state, "server": server, "serverUrl": url,
                "email": st.get("userEmail") or "", "lastSync": st.get("lastSync") or "",
                "count": len(self.items), "syncing": self.syncing}

    # ---------------------------------------------------------------- lock / unlock
    def forget(self):
        self.session = None
        self.items = []
        self.folders = {}
        if self.device:
            self.device.stop()
            self.device = None
        if self.prompt:
            self.prompt["done"].set()
        self.ente.reset()

    def load(self):
        items = self.bw("list", "items", timeout=180)
        folders = self.bw("list", "folders", timeout=60)
        self.items = [i for i in items if not i.get("deletedDate")]
        self.folders = {f.get("id"): f.get("name") for f in folders if f.get("id")}

    def unlock(self, password):
        d = self.bw("unlock", password=password, session=False)
        key = d.get("raw") if isinstance(d, dict) else d      # MessageResponse carries the key in "raw"
        if not isinstance(key, str) or not key:
            raise BwError("Bitwarden didn't return a session key.")
        self.session = key
        self.last_use = time.time()
        self.load()
        threading.Thread(target=self.sync_bg, daemon=True).start()
        self.start_passkeys()
        self.ente.on_unlock()

    def sync_bg(self):
        with self.lock:
            if self.syncing or not self.session:
                return
            self.syncing = True
        try:
            self.bw("sync", timeout=300)
            with self.lock:
                if self.session:
                    self.load()
        except BwError:
            pass
        finally:
            self.syncing = False

    def do_lock(self):
        had = self.session is not None
        self.forget()
        if had:
            try:
                self.bw("lock", session=False, timeout=30)
            except BwError:
                pass

    def check_idle(self):
        mins = settings()["lockAfterMinutes"]
        if self.session and mins > 0 and time.time() - self.last_use > mins * 60:
            self.do_lock()

    # ---------------------------------------------------------------- login
    def login(self, email, password, method):
        args = ["login", email, "--raw"]
        if method in ("0", "1", "3"):
            args += ["--method", method]
        return self.pty_login(args, password)

    def pty_login(self, args, password, env_extra=None):
        """bw login may ask for a two-step or new-device code, so it runs on a pty; prompts come back
        to the client as {need: "code"} and its answer goes in through login-code."""
        prog = find_bw()
        if not prog:
            raise BwError("Bitwarden's command-line tool isn't installed (run the Ultimit update).")
        os.makedirs(os.path.join(DATA, "bw"), mode=0o700, exist_ok=True)
        r = None
        cmd = [prog, *args]
        fds = ()
        if password is not None:
            r, w = os.pipe()
            os.write(w, password.encode() + b"\n")
            os.close(w)
            cmd += ["--passwordfile", f"/dev/fd/{r}"]
            fds = (r,)
        env = self.env(False)
        env.pop("BW_NOINTERACTION", None)
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        if env_extra:
            env.update(env_extra)
        master, slave = pty.openpty()
        p = subprocess.Popen(cmd, env=env, pass_fds=fds, stdin=slave, stdout=slave, stderr=slave,
                             start_new_session=True, close_fds=True)
        os.close(slave)
        if r is not None:
            os.close(r)
        token = secrets.token_hex(12)
        self.logins[token] = {"p": p, "fd": master, "buf": "", "t": time.time()}
        return self.pty_step(token)

    def pty_step(self, token):
        L = self.logins.get(token)
        if not L:
            raise BwError("That sign-in expired. Start again.")
        p, fd = L["p"], L["fd"]
        quiet_since = time.time()
        deadline = time.time() + 120
        out = L["buf"]
        while time.time() < deadline:
            rl, _, _ = select.select([fd], [], [], 0.25)
            if rl:
                try:
                    chunk = os.read(fd, 4096).decode(errors="replace")
                except OSError:
                    chunk = ""
                if chunk:
                    out += chunk
                    quiet_since = time.time()
                    continue
            if p.poll() is not None:
                break
            tail = _clean(out[L.get("consumed", 0):]).strip().splitlines()
            last = tail[-1] if tail else ""
            # A prompt: bw printed a question and has gone quiet waiting for input.
            if last and time.time() - quiet_since > 0.8 and re.search(r"(code|token|method|\?).*[:?]\s*$|^\?", last, re.I):
                L["buf"] = out
                L["consumed"] = len(out)
                return {"ok": True, "need": "code", "token": token, "prompt": _prompt_text(last)}
        if p.poll() is None:
            p.kill()
            p.wait()
        os.close(fd)
        self.logins.pop(token, None)
        text = _clean(out).strip()
        if p.returncode == 0:
            key = text.splitlines()[-1].strip() if text else ""
            if re.fullmatch(r"[A-Za-z0-9+/=]{40,}", key):
                self.session = key
                self.last_use = time.time()
                self.load()
                threading.Thread(target=self.sync_bg, daemon=True).start()
                return {"ok": True, "state": "unlocked"}
            return {"ok": True, "state": "locked"}      # e.g. API-key login: unlock next
        raise BwError(_login_error(text))

    def login_code(self, token, code):
        L = self.logins.get(token)
        if not L:
            raise BwError("That sign-in expired. Start again.")
        os.write(L["fd"], code.strip().encode() + b"\r")
        return self.pty_step(token)

    def login_apikey(self, cid, csecret):
        try:
            self.bw("login", "--apikey", session=False, env_extra={"BW_CLIENTID": cid, "BW_CLIENTSECRET": csecret})
        except BwError as e:
            raise BwError(_login_error(str(e)))
        return {"ok": True, "state": "locked"}

    # ---------------------------------------------------------------- items
    def find(self, iid):
        for i in self.items:
            if i.get("id") == iid:
                return i
        raise BwError("That entry isn't in the vault any more.")

    def summary(self, i):
        login = i.get("login") or {}
        uris = [u.get("uri") for u in (login.get("uris") or []) if u.get("uri")]
        return {"id": i.get("id"), "name": i.get("name") or "", "type": {1: "login", 2: "note", 3: "card", 4: "identity", 5: "sshkey"}.get(i.get("type"), "other"),
                "username": login.get("username") or "", "uris": uris, "hasPassword": bool(login.get("password")),
                "hasTotp": bool(login.get("totp")), "passkeys": len(login.get("fido2Credentials") or []),
                "folder": self.folders.get(i.get("folderId"), ""), "favorite": bool(i.get("favorite")),
                "revision": i.get("revisionDate") or ""}

    def list(self, query=""):
        q = (query or "").lower().strip()
        out = []
        for i in self.items:
            s = self.summary(i)
            if q and q not in (s["name"] + " " + s["username"] + " " + " ".join(s["uris"]) + " " + s["folder"]).lower():
                continue
            out.append(s)
        out.sort(key=lambda s: (not s["favorite"], s["name"].lower()))
        return out

    def get(self, iid):
        i = self.find(iid)
        s = self.summary(i)
        login = i.get("login") or {}
        s.update({"password": login.get("password") or "", "notes": i.get("notes") or "",
                  "fields": [{"name": f.get("name") or "", "value": f.get("value") or "", "hidden": f.get("type") == 1}
                             for f in (i.get("fields") or [])],
                  "passkeyList": [{"rpId": c.get("rpId") or "", "userName": c.get("userName") or "",
                                   "created": c.get("creationDate") or ""} for c in (login.get("fido2Credentials") or [])]})
        if login.get("totp"):
            s["totp"] = totp_now(login["totp"])
        return s

    def secret(self, iid, field):
        i = self.find(iid)
        login = i.get("login") or {}
        if field == "username":
            return login.get("username") or ""
        if field == "password":
            return login.get("password") or ""
        if field == "totp":
            t = totp_now(login.get("totp") or "")
            return t["code"] if t else ""
        if field == "notes":
            return i.get("notes") or ""
        raise BwError("Unknown field.")

    # ---------------------------------------------------------------- clipboard
    def copy(self, text, sensitive=True):
        if not text:
            raise BwError("That entry has nothing to copy there.")
        if sensitive:
            try:
                with open(CLIP_PAUSE, "w") as f:
                    f.write(str(time.time() + 3))
            except OSError:
                pass
        p = subprocess.run(["wl-copy", "--type", "text/plain;charset=utf-8"], input=text.encode(),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
        if p.returncode != 0:
            raise BwError("Couldn't reach the clipboard.")
        secs = settings()["clipboardClearSeconds"]
        if sensitive and secs > 0:
            self.clip = (hashlib.sha256(text.encode()).digest(), time.time() + secs)
        return {"ok": True, "clearIn": secs if sensitive else 0}

    def check_clip(self):
        if not self.clip or time.time() < self.clip[1]:
            return
        h, _ = self.clip
        self.clip = None
        try:
            cur = subprocess.run(["wl-paste", "-n"], capture_output=True, timeout=5).stdout
        except (OSError, subprocess.TimeoutExpired):
            return
        if hmac.compare_digest(hashlib.sha256(cur).digest(), h):
            subprocess.run(["wl-copy", "--clear"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)


    # ---------------------------------------------------------------- fill (Super+P)
    def maps(self):
        try:
            with open(MAPS) as f:
                m = json.load(f)
            return [x for x in m if isinstance(x, dict) and x.get("app") and x.get("id")]
        except (OSError, ValueError, TypeError):
            return []

    def save_maps(self, m):
        os.makedirs(DATA, mode=0o700, exist_ok=True)
        tmp = MAPS + ".tmp"
        with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            json.dump(m, f, indent=1)
        os.replace(tmp, MAPS)

    @staticmethod
    def map_hits(m, app, title):
        app, title = (app or "").lower(), (title or "").lower()
        return m["app"].lower() == app and (not m.get("title") or m["title"].lower() in title)

    def match(self, app, title):
        mapped_ids = [m["id"] for m in self.maps() if self.map_hits(m, app, title)]
        mapped = [self.summary(i) for iid in dict.fromkeys(mapped_ids) for i in self.items if i.get("id") == iid]
        # Suggestions: an entry whose name or website host shares a word with the app id or window title.
        words = {w for w in re.split(r"[^a-z0-9]+", f"{app} {title}".lower()) if len(w) >= 3}
        words -= {"com", "org", "net", "www", "the", "and", "app", "desktop", "login", "sign", "launcher", "client"}
        sugg = []
        for i in self.items:
            if i.get("type") != 1 or i.get("id") in mapped_ids:
                continue
            s = self.summary(i)
            hosts = " ".join(urllib.parse.urlparse(u if "://" in u else "https://" + u).hostname or "" for u in s["uris"])
            mine = {w for w in re.split(r"[^a-z0-9]+", f"{s['name']} {hosts}".lower()) if len(w) >= 3}
            if words & mine:
                sugg.append(s)
        sugg.sort(key=lambda s: (not s["favorite"], s["name"].lower()))
        return {"ok": True, "mapped": mapped, "suggested": sugg[:12]}

    def remember(self, app, title, iid):
        m = [x for x in self.maps() if not (x["app"].lower() == app.lower() and (x.get("title") or "") == title and x["id"] == iid)]
        m.insert(0, {"app": app, "title": title, "id": iid})
        self.save_maps(m)

    def type_text(self, text):
        if text:
            p = subprocess.run(["wtype", "-"], input=text.encode(), stdout=subprocess.DEVNULL,
                               stderr=subprocess.PIPE, timeout=60)
            if p.returncode != 0:
                raise BwError("Couldn't type into the window (wtype: " + _first_line(p.stderr.decode(errors="replace")) + ")")

    def key(self, name):
        subprocess.run(["wtype", "-k", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)

    def fill(self, iid, what, app, title, enter):
        i = self.find(iid)
        login = i.get("login") or {}
        user, pw = login.get("username") or "", login.get("password") or ""
        if what == "login" and not (user or pw):
            raise BwError("That entry has no username or password.")
        seq = {"login": [user, "Tab", pw] if user and pw else [user or pw],
               "username": [user], "password": [pw], "totp": [self.secret(iid, "totp")]}.get(what)
        if seq is None:
            raise BwError("Unknown field.")
        if not any(x for x in seq if x != "Tab"):
            raise BwError("That entry has nothing to type there.")
        return self.type_into(app, seq, enter)

    def type_into(self, app, seq, enter):
        """seq: texts, with "Tab" at odd positions meaning the Tab key."""
        # Type only into the window the popup was opened for: it closed a moment ago and focus is going back.
        if app:
            for _ in range(20):
                f = focused_window()
                if f is not None and f.get("app_id", "") == app:
                    break
                time.sleep(0.05)
            else:
                raise BwError("The window you were filling isn't focused any more, so nothing was typed.")
        time.sleep(0.08)
        for j, x in enumerate(seq):
            if x == "Tab" and j % 2 == 1:
                self.key("Tab")
                time.sleep(0.05)
            else:
                self.type_text(x)
        if enter:
            self.key("Return")
        return {"ok": True}

    # ---------------------------------------------------------------- passkeys (store for passkey.py)
    def start_passkeys(self):
        if self.device or not settings()["passkeys"] or not os.path.exists(passkey_relay()):
            return
        try:
            import passkey
        except ImportError as e:      # python3-cbor2 / python3-cryptography missing
            print("vaultd: passkeys off:", e, file=sys.stderr)
            return
        self.device = passkey.Device(self, passkey_relay())

    def creds(self, rp_id):
        with self.lock:
            self.last_use = time.time()
            return [{"item": i.get("id"), "name": i.get("name") or "", "cred": c}
                    for i in self.items if i.get("type") == 1
                    for c in ((i.get("login") or {}).get("fido2Credentials") or []) if c.get("rpId") == rp_id]

    def save(self, rp, user, cred):
        """A new passkey goes on the login for that site and account if there is one without a passkey
        (Bitwarden keeps one per login), else on a new login."""
        rp_id, name = rp["id"], user.get("name") or ""
        with self.lock:
            if not self.session:
                raise BwError("The vault locked.")
            for i in self.items:
                login = i.get("login") or {}
                if i.get("type") != 1 or login.get("fido2Credentials") or (login.get("username") or "") not in ("", name):
                    continue
                hosts = [urllib.parse.urlparse(u.get("uri") if "://" in (u.get("uri") or "") else "https://" + (u.get("uri") or "")).hostname or ""
                         for u in (login.get("uris") or [])]
                if any(h == rp_id or h.endswith("." + rp_id) for h in hosts):
                    item = copy.deepcopy(i)
                    item["login"]["fido2Credentials"] = [cred]
                    if not item["login"].get("username"):
                        item["login"]["username"] = name
                    self.bw("edit", "item", i["id"], data=item)
                    break
            else:
                item = self.bw("get", "template", "item")
                item.update({"type": 1, "name": rp.get("name") or rp_id, "notes": None, "folderId": None,
                             "login": {"username": name, "password": None, "totp": None,
                                       "uris": [{"match": None, "uri": "https://" + rp_id}],
                                       "fido2Credentials": [cred]}})
                self.bw("create", "item", data=item)
            self.load()

    def ask(self, kind, info, cancelled):
        """Put the question on screen (VaultKeyPanel.qml) and wait up to a minute for the answer.
        None = no / closed / timed out; else the chosen account's index (0 when there is no choice)."""
        with self.lock:
            if not self.session:
                return None
            p = {"id": secrets.token_hex(8), "kind": kind, "info": info, "done": threading.Event(), "answer": None}
            if self.prompt:
                self.prompt["done"].set()
            self.prompt = p
        try:
            subprocess.Popen(["qs", "-p", os.environ.get("ULTIMIT_SHELL_DIR") or os.path.join(PREFIX, "shell"),
                              "ipc", "call", "vaultkey", "ask"], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        except OSError:
            pass
        end = time.time() + 60
        while not p["done"].wait(0.2) and not cancelled.is_set() and time.time() < end:
            pass
        with self.lock:
            if self.prompt is p:
                self.prompt = None
        return p["answer"]

    def key_answer(self, pid, allow, choice):
        p = self.prompt
        if p and p["id"] == pid:
            if allow and p["kind"] in ("create", "get", "select"):
                p["answer"] = choice if isinstance(choice, int) and choice >= 0 else 0
            p["done"].set()
        return {"ok": True}

    # ---------------------------------------------------------------- requests
    def handle(self, req):
        cmd = req.get("cmd")
        if cmd == "ping":
            return {"ok": True}
        if cmd == "status":
            return self.status()
        if cmd == "lock":
            self.do_lock()
            return {"ok": True, "state": "locked"}
        if cmd == "server":
            url = req.get("url") or "us"
            url = SERVERS.get(url, url)
            u = urllib.parse.urlparse(url)
            if u.scheme != "https" or not u.netloc:
                raise BwError("The server address has to start with https://")
            self.bw("config", "server", url, session=False)
            return {"ok": True}
        if cmd == "login":
            email = (req.get("email") or "").strip()
            if not email or not req.get("password"):
                raise BwError("Enter your email and master password.")
            return self.login(email, req["password"], str(req.get("method", "")))
        if cmd == "login-code":
            return self.login_code(req.get("token") or "", req.get("code") or "")
        if cmd == "login-apikey":
            return self.login_apikey((req.get("clientId") or "").strip(), (req.get("clientSecret") or "").strip())
        if cmd == "unlock":
            if not req.get("password"):
                raise BwError("Enter your master password.")
            try:
                self.unlock(req["password"])
            except BwError as e:
                raise BwError("Wrong master password." if "invalid" in str(e).lower() else str(e))
            return {"ok": True, "state": "unlocked"}
        if cmd == "logout":
            self.forget()
            try:
                self.bw("logout", session=False, timeout=30)
            except BwError:
                pass
            return {"ok": True, "state": "unauthenticated"}
        if cmd == "generate":
            n = max(8, min(128, int(req.get("length") or 24)))
            return {"ok": True, "password": self.bw("generate", "-ulns", "--length", str(n), session=False, timeout=30)}

        if cmd == "mappings":
            names = {i.get("id"): i.get("name") or "" for i in self.items}
            return {"ok": True, "mappings": [dict(m, name=names.get(m["id"], "")) for m in self.maps()],
                    "locked": not self.session}
        if cmd == "unmap":
            m = [x for x in self.maps() if not (x["app"] == req.get("app") and (x.get("title") or "") == (req.get("title") or "")
                                                 and x["id"] == req.get("id"))]
            self.save_maps(m)
            return {"ok": True}

        if cmd == "key-pending":
            p = self.prompt
            return {"ok": True, "prompt": p and {"id": p["id"], "kind": p["kind"], **p["info"]}}
        if cmd == "key-answer":
            return self.key_answer(req.get("id") or "", bool(req.get("allow")), req.get("choice"))
        if cmd == "ente-status":
            return self.ente.status()

        # everything below needs the vault open
        if not self.session:
            return {"ok": False, "locked": True, "error": "The vault is locked."}
        self.last_use = time.time()
        if cmd == "sync":
            threading.Thread(target=self.sync_bg, daemon=True).start()
            return {"ok": True}
        if cmd == "list":
            return {"ok": True, "items": self.list(req.get("query") or "")}
        if cmd == "get":
            return {"ok": True, "item": self.get(req.get("id") or "")}
        if cmd == "totp":
            t = totp_now((self.find(req.get("id") or "").get("login") or {}).get("totp") or "")
            return {"ok": bool(t), **(t or {"error": "No authenticator key on that entry."})}
        if cmd == "copy":
            return self.copy(self.secret(req.get("id") or "", req.get("field") or ""),
                             sensitive=req.get("field") != "username")
        if cmd == "match":
            return self.match(req.get("app") or "", req.get("title") or "")
        if cmd == "ente-login":
            return self.ente.login((req.get("email") or "").strip(), req.get("password") or "", req.get("host") or "")
        if cmd == "ente-login-code":
            return self.ente.login_code(req.get("token") or "", req.get("otp") or "", req.get("totp") or "")
        if cmd == "ente-logout":
            return self.ente.logout()
        if cmd == "ente-sync":
            threading.Thread(target=self.ente.sync, daemon=True).start()
            return {"ok": True}
        if cmd == "codes":
            return {"ok": True, "codes": self.ente.list(req.get("query") or "", totp_now), **self.ente.status()}
        if cmd in ("code-copy", "code-fill"):
            t = totp_now(self.ente.find(req.get("id") or "")["spec"])
            if not t:
                raise BwError("That code's secret couldn't be read.")
            if cmd == "code-copy":
                return self.copy(t["code"])
            return self.type_into(req.get("app") or "", [t["code"]], bool(req.get("enter")))
        if cmd == "fill":
            iid, app, title = req.get("id") or "", req.get("app") or "", req.get("title") or ""
            r = self.fill(iid, req.get("what") or "login", app, title, bool(req.get("enter")))
            if req.get("remember") and app:
                self.remember(app, req.get("rememberTitle") or "", iid)
            return r
        return {"ok": False, "error": f"unknown command {cmd!r}"}


def passkey_relay():
    return (_dev and os.environ.get("VAULT_RELAY")) or "/run/ultimit-passkey/sock"


def focused_window():
    """The compositor's focused window ({app_id, title, pid}), or None while a popup / lock screen has the keys."""
    ctl = os.path.join(PREFIX, "shell", "bin", "ultimitctl")
    try:
        p = subprocess.run([sys.executable, "-I", ctl, "state"], capture_output=True, timeout=5)
        st = json.loads(p.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None
    if st.get("locked") or st.get("focused_layer"):
        return None
    return next((w for w in st.get("windows") or [] if w.get("focused")), None)


# -------------------------------------------------------------------- TOTP (RFC 6238, Steam)
STEAM_CHARS = "23456789BCDFGHJKMNPQRTVWXY"


def _posint(s, default):
    try:
        n = int(s)
    except (TypeError, ValueError):
        return default
    return n if n > 0 else default


def totp_now(spec, now=None):
    spec = (spec or "").strip()
    if not spec:
        return None
    digits, period, algo, steam = 6, 30, "sha1", False
    secret = spec
    if spec.lower().startswith("otpauth://"):
        u = urllib.parse.urlparse(spec)
        q = urllib.parse.parse_qs(u.query)
        secret = (q.get("secret") or [""])[0]
        # Ente writes "period=null" / "digits=null" for codes that never set them: those mean the defaults.
        digits = _posint((q.get("digits") or [""])[0], 6)
        period = _posint((q.get("period") or [""])[0], 30)
        algo = (q.get("algorithm") or ["sha1"])[0].lower()
    elif spec.lower().startswith("steam://"):
        secret, steam, digits = spec[8:], True, 5
    try:
        s = secret.replace(" ", "").upper()
        key = base64.b32decode(s + "=" * (-len(s) % 8))
    except (ValueError, TypeError):
        return None
    if algo not in ("sha1", "sha256", "sha512"):
        algo = "sha1"
    t = int(now if now is not None else time.time())
    mac = hmac.new(key, struct.pack(">Q", t // period), algo).digest()
    o = mac[-1] & 0x0F
    n = struct.unpack(">I", mac[o:o + 4])[0] & 0x7FFFFFFF
    if steam:
        code = ""
        for _ in range(digits):
            code += STEAM_CHARS[n % len(STEAM_CHARS)]
            n //= len(STEAM_CHARS)
    else:
        code = str(n % (10 ** digits)).zfill(digits)
    return {"code": code, "left": period - t % period, "period": period}


# -------------------------------------------------------------------- helpers
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\r")


def _clean(s):
    return ANSI.sub("", s)


def _first_line(s):
    for line in (s or "").splitlines():
        line = line.strip()
        if line and not line.startswith(("node:", "at ", "^")):
            return line[:300]
    return ""


def _prompt_text(line):
    t = line.strip().lstrip("?").strip().rstrip(":").strip()
    return t or "Enter the code Bitwarden sent you"


def _login_error(text):
    low = text.lower()
    if "invalid master password" in low or "username or password is incorrect" in low:
        return "Wrong email or master password (or this account lives on another server)."
    if "already logged in" in low:
        return "Already signed in. Unlock instead."
    if "client_id" in low or "invalid_client" in low:
        return "That API key wasn't accepted."
    return _first_line(text) or "Bitwarden couldn't sign in."


# -------------------------------------------------------------------- server
def serve():
    d = os.path.dirname(SOCK)
    os.makedirs(d, mode=0o700, exist_ok=True)
    os.chmod(d, 0o700)
    st = os.stat(d)
    if st.st_uid != os.getuid():
        sys.exit("vaultd: socket directory belongs to someone else")
    # Only one vaultd: if the socket answers, leave.
    try:
        c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        c.connect(SOCK)
        c.close()
        return 0
    except OSError:
        pass
    try:
        os.unlink(SOCK)
    except FileNotFoundError:
        pass
    os.umask(0o077)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    srv.listen(16)
    v = Vault()

    def tick():
        while True:
            time.sleep(5)
            with v.lock:
                try:
                    v.check_idle()
                    v.check_clip()
                    v.ente.expire()
                    if v.ente.due():
                        threading.Thread(target=v.ente.sync, daemon=True).start()
                    for t, L in list(v.logins.items()):       # abandoned sign-ins
                        if time.time() - L["t"] > 600:
                            L["p"].kill()
                            os.close(L["fd"])
                            v.logins.pop(t, None)
                except Exception as e:     # keep ticking
                    print("vaultd tick:", e, file=sys.stderr)
    threading.Thread(target=tick, daemon=True).start()

    def client(conn):
        with conn:
            try:
                cred = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
                _pid, uid, _gid = struct.unpack("3i", cred)
                if uid != os.getuid():
                    return
                conn.settimeout(30)
                buf = b""
                while not buf.endswith(b"\n") and len(buf) < 1 << 20:
                    chunk = conn.recv(65536)
                    if not chunk:
                        break
                    buf += chunk
                req = json.loads(buf or b"{}")
                with v.lock:
                    try:
                        rep = v.handle(req if isinstance(req, dict) else {})
                    except BwError as e:
                        rep = {"ok": False, "error": str(e)}
                conn.settimeout(None)
                conn.sendall(json.dumps(rep).encode() + b"\n")
            except (OSError, ValueError) as e:
                try:
                    conn.sendall(json.dumps({"ok": False, "error": f"bad request: {e}"}).encode() + b"\n")
                except OSError:
                    pass

    signal.signal(signal.SIGTERM, lambda *_: (v.do_lock(), os._exit(0)))
    signal.signal(signal.SIGHUP, signal.SIG_IGN)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=client, args=(conn,), daemon=True).start()


if __name__ == "__main__":
    sys.exit(serve())
