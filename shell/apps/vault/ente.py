"""ente.py - Ente Auth codes for vaultd (VAULT's CODES list and Super+P).

Runs Ente's official CLI (`ente`, installed in /opt/ultimit/ente) with its own data directory
(~/.local/share/ultimit/vault/ente). That directory is encrypted by the CLI with a vault key
(ENTE_CLI_VAULT_KEY); the key is kept in Bitwarden as a secure note ("Ultimit · Ente Auth key"), so the
Ente codes open only while VAULT is unlocked and lock with it. The key reaches the CLI only in its
environment, the Ente password only on its stdin.

After unlock and every few minutes the codes are pulled (`auth code list` for names, `auth export
--plaintext` to stdout for the secrets) and kept only in vaultd's memory. Codes in Ente's Trash are left out.
HOTP codes (counter based) are listed by Ente but not offered: typing one would need to advance the counter.

Test hook (normal user only): VAULT_ENTE=<ente program>.
"""
import base64
import binascii
import json
import os
import secrets
import shutil
import subprocess
import threading
import time
import urllib.parse

NOTE_NAME = "Ultimit · Ente Auth key"
SYNC_EVERY = 300          # seconds
DEFAULT_HOST = "https://api.ente.com"


def _err_text(stderr):
    for line in (stderr or "").splitlines():
        line = line.strip()
        if line:
            return (line[7:] if line.startswith("Error: ") else line)[:300]
    return ""


class Ente:
    def __init__(self, vault, data_dir, prefix, dev, error_cls):
        self.v = vault                      # vaultd.Vault (its items hold the key note)
        self.home = os.path.join(data_dir, "ente")
        self.prefix, self.dev, self.Error = prefix, dev, error_cls
        self.run_lock = threading.Lock()    # one ente process at a time (they share the data dir)
        self.gen = 0                        # bumped on lock: a sync started before it is thrown away
        self.reset()

    def reset(self):
        self.gen += 1
        self.codes = []                     # [{id, name, issuer, account, type, spec}] spec = the secret
        self.account = None                 # {email, host} once known to be signed in
        self.last_sync = 0
        self.error = ""
        self.syncing = False
        self.pending = {}                   # token -> sign-in waiting for a code {email, password, host, otp?, t}

    # ------------------------------------------------------------ cli
    def prog(self):
        for p in ((self.dev and os.environ.get("VAULT_ENTE")) or "", os.path.join(self.prefix, "ente", "ente"),
                  "/opt/ultimit/ente/ente"):
            if p and os.access(p, os.X_OK):
                return p
        return ""

    def run(self, args, key, data=None, timeout=90):
        prog = self.prog()
        if not prog:
            raise self.Error("Ente's command-line tool isn't installed (run the Ultimit update).")
        os.makedirs(self.home, mode=0o700, exist_ok=True)
        env = {k: v for k, v in os.environ.items() if not k.startswith("ENTE_")}
        env.update({"ENTE_CLI_HOME": self.home, "ENTE_CLI_VAULT_KEY": key, "NO_COLOR": "1"})
        with self.run_lock:
            try:
                p = subprocess.run([prog, *args, "--no-input"], env=env, capture_output=True, text=True,
                                   input=data if data is not None else None,
                                   stdin=subprocess.DEVNULL if data is None else None, timeout=timeout)
            except subprocess.TimeoutExpired:
                raise self.Error("Ente didn't answer in time. Check the network and try again.")
        if p.returncode != 0:
            raise self.Error(_err_text(p.stderr) or _err_text(p.stdout) or "Ente's tool failed.")
        return p.stdout

    # ------------------------------------------------------------ the key (a Bitwarden secure note)
    def note(self):
        return next((i for i in self.v.items if i.get("type") == 2 and i.get("name") == NOTE_NAME
                     and not i.get("deletedDate")), None)

    def key(self):
        n = self.note()
        k = ((n or {}).get("notes") or "").strip()
        try:
            if len(base64.b64decode(k, validate=True)) == 32:
                return k
        except (binascii.Error, ValueError):
            pass
        return None

    def make_key(self):
        """A new vault key, saved in Bitwarden first. Whatever the old data directory held can't be opened
        without its key, so it goes."""
        k = base64.b64encode(secrets.token_bytes(32)).decode()
        old = self.note()
        if old:
            self.v.bw("edit", "item", old["id"], data=dict(old, notes=k))
        else:
            item = self.v.bw("get", "template", "item")
            item.update({"type": 2, "name": NOTE_NAME, "folderId": None, "login": None, "favorite": False,
                         "secureNote": {"type": 0}, "notes": k, "fields": [], "reprompt": 0})
            self.v.bw("create", "item", data=item)
        self.v.load()
        shutil.rmtree(self.home, ignore_errors=True)
        if self.key() != k:
            raise self.Error("Couldn't keep the Ente key in Bitwarden.")
        return k

    # ------------------------------------------------------------ state
    def check_account(self, key):
        try:
            accts = json.loads(self.run(["account", "list", "--json"], key, timeout=30) or "[]")
        except (self.Error, ValueError):
            accts = []
        a = next((a for a in accts if "auth" in (a.get("apps") or []) and a.get("selected")), None) \
            or next((a for a in accts if "auth" in (a.get("apps") or [])), None)
        self.account = a and {"email": a.get("email") or "", "host": a.get("host") or ""}

    def status(self):
        return {"ok": True, "installed": bool(self.prog()), "locked": not self.v.session,
                "signedIn": bool(self.account), "email": (self.account or {}).get("email", ""),
                "host": (self.account or {}).get("host", ""), "count": len(self.codes),
                "lastSync": self.last_sync, "syncing": self.syncing, "error": self.error,
                "pending": bool(self.pending)}

    def on_unlock(self):
        """vaultd unlocked (it holds v.lock). Look for the account and pull the codes in the background."""
        if self.key() and self.prog():
            threading.Thread(target=self.sync, args=(True,), daemon=True).start()

    def due(self):
        return self.v.session and self.account and not self.syncing and time.time() - self.last_sync > SYNC_EVERY

    # ------------------------------------------------------------ sign in / out
    def login(self, email, password, host):
        if not self.v.session:
            raise self.Error("Unlock VAULT first.")
        if not email or not password:
            raise self.Error("Enter your Ente email and password.")
        host = (host or "").strip().rstrip("/")
        if host:
            u = urllib.parse.urlparse(host)
            if u.scheme != "https" or not u.netloc:
                raise self.Error("The Ente server address has to start with https://")
        if not self.account:        # a fresh sign-in starts from an empty data directory
            shutil.rmtree(self.home, ignore_errors=True)
        return self.attempt({"email": email, "password": password, "host": host})

    def login_code(self, token, otp, totp):
        p = self.pending.get(token)
        if not p:
            raise self.Error("That sign-in expired. Start again.")
        if otp:
            p["otp"] = otp.strip()
        if totp:
            p["totp"] = totp.strip()
        return self.attempt(p, token)

    def attempt(self, p, token=None):
        key = self.key() or self.make_key()
        args = ["account", "login", "--app", "auth", "--input", "-", "--json"]
        if p.get("host"):
            args += ["--host", p["host"]]
        creds = {"email": p["email"], "password": p["password"]}
        for f in ("otp", "totp"):
            if p.get(f):
                creds[f] = p[f]
        try:
            self.run(args, key, data=json.dumps(creds), timeout=120)
        except self.Error as e:
            msg = str(e)
            low = msg.lower()
            need = None
            if "requires otp" in low or ("email verification code" in low and "supply otp" in low):
                need = ["otp"]
            elif "supply totp" in low:
                # the email code was used up on the way to the second step: ask for a fresh one with it
                need = ["otp", "totp"] if p.get("otp") else ["totp"]
            if need:
                if "otp" in need:
                    self.request_otp(p, key)
                    p.pop("otp", None)
                p.pop("totp", None)
                token = token or secrets.token_urlsafe(18)
                p["t"] = time.time()
                self.pending = {token: p}
                prompt = ("Ente emailed you a code. Enter it" + (", and the code from your authenticator app." if "totp" in need else ".")
                          if "otp" in need else "Enter the code from your authenticator app.")
                return {"ok": False, "need": need, "token": token, "prompt": prompt}
            self.pending = {}
            if "passkey" in low:
                raise self.Error("This Ente account uses a passkey as its second step. Turn on an authenticator "
                                 "code as well in Ente's settings, then sign in here with that.")
            if "incorrectpassword" in low.replace(" ", "") or "incorrect password" in low or "wrong password" in low:
                raise self.Error("Wrong Ente email or password.")
            if "incorrect" in low and ("code" in low or "otp" in low or "totp" in low):
                raise self.Error("That code wasn't accepted. Start the sign-in again.")
            raise self.Error(msg)
        self.pending = {}
        self.check_account(key)
        threading.Thread(target=self.sync, daemon=True).start()
        return {"ok": True}

    def request_otp(self, p, key):
        args = ["account", "request-otp", "--email", p["email"], "--app", "auth", "--purpose", "login"]
        if p.get("host"):
            args += ["--host", p["host"]]
        try:
            self.run(args, key, timeout=60)
        except self.Error as e:
            raise self.Error("Ente couldn't send the email code: " + str(e))

    def logout(self):
        key = self.key()
        self.pending = {}
        if key and self.account:
            try:
                self.run(["account", "logout", "--app", "auth"], key, timeout=60)
            except self.Error:
                self.run(["account", "logout", "--app", "auth", "--local"], key, timeout=30)
        self.gen += 1
        self.codes, self.account, self.last_sync, self.error = [], None, 0, ""
        return {"ok": True}

    def expire(self):
        self.pending = {t: p for t, p in self.pending.items() if time.time() - p["t"] < 600}

    # ------------------------------------------------------------ codes
    def sync(self, find_account=False):
        """Background thread; doesn't take vaultd's lock (the key is read once, results stored only if the
        vault didn't lock meanwhile)."""
        gen, key = self.gen, self.key()
        if not key or self.syncing:
            return
        self.syncing = True
        try:
            if find_account or not self.account:
                self.check_account(key)
                if not self.account:
                    return
            listed = json.loads(self.run(["auth", "code", "list", "--all", "--json"], key) or "[]")
            lines = self.run(["auth", "export", "--plaintext", "--output", "-", "--offline"], key, timeout=60)
            codes = match_codes(listed, lines.splitlines())
            if gen == self.gen:
                self.codes, self.last_sync, self.error = codes, time.time(), ""
        except (self.Error, ValueError) as e:
            if gen == self.gen:
                self.error = str(e) or "Couldn't get the Ente codes."
                self.last_sync = time.time()       # try again on the next round, not every tick
        finally:
            self.syncing = False

    def find(self, cid):
        c = next((c for c in self.codes if c["id"] == cid), None)
        if not c:
            raise self.Error("That code isn't in Ente any more.")
        return c

    def list(self, query, totp_now):
        q = (query or "").lower().strip()
        out = []
        for c in self.codes:
            if q and not all(w in (c["name"] + " " + c["issuer"] + " " + c["account"]).lower() for w in q.split()):
                continue
            t = totp_now(c["spec"]) or {}
            out.append({"id": c["id"], "name": c["name"], "issuer": c["issuer"], "account": c["account"],
                        "type": c["type"], "code": t.get("code", ""), "left": t.get("left", 0),
                        "period": t.get("period", 30)})
        out.sort(key=lambda c: (c["issuer"] or c["name"]).lower())
        return out


def _label(uri):
    """(issuer, account) of an otpauth:// line, as Ente writes it."""
    u = urllib.parse.urlparse(uri)
    label = urllib.parse.unquote(u.path.lstrip("/"))
    q = urllib.parse.parse_qs(u.query)
    issuer = (q.get("issuer") or [""])[0]
    if ":" in label:
        li, acct = label.split(":", 1)
        issuer = issuer or li
    else:
        acct = label
    return issuer.strip().lower(), acct.strip().lower(), (u.netloc or "").lower()


def match_codes(listed, lines):
    """Pair the listed codes (names, no secrets, Trash excluded) with the export lines (secrets, Trash
    included) by issuer and account; leftovers in the export are in Trash and are dropped."""
    pool = {}
    for line in lines:
        line = line.strip()
        if line.lower().startswith("otpauth://"):
            iss, acct, kind = _label(line)
            pool.setdefault((iss, acct), []).append((line, kind))
    out = []
    for c in listed:
        kind = (c.get("type") or "totp").lower()
        if kind == "hotp":
            continue
        hits = pool.get(((c.get("issuer") or "").strip().lower(), (c.get("accountName") or "").strip().lower()))
        if not hits:
            continue
        uri, ukind = hits.pop(0)
        spec = uri
        if kind == "steam" or ukind == "steam":
            sec = (urllib.parse.parse_qs(urllib.parse.urlparse(uri).query).get("secret") or [""])[0]
            spec = "steam://" + sec
        elif ukind == "hotp":
            continue
        out.append({"id": str(c.get("id") or ""), "name": c.get("name") or c.get("issuer") or "",
                    "issuer": c.get("issuer") or "", "account": c.get("accountName") or "", "type": kind,
                    "spec": spec})
    return out
