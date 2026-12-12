"""passkey.py - VAULT as a FIDO2 security key: passkeys stored in Bitwarden, usable by any program on the PC.

The root relay (distro/system/usr/libexec/ultimit/passkey-relay) turns a socket connection into a virtual
USB HID security key; browsers and other programs then talk CTAP2 to it like to a hardware key. This file is
the key's brain, run inside vaultd while the vault is unlocked:

  CTAPHID  64-byte reports: channels (INIT), PING, WINK, CANCEL, KEEPALIVE while asking, CBOR
  CTAP2    GetInfo, MakeCredential (new passkey, saved to Bitwarden), GetAssertion (sign in with one)

Passkeys use Bitwarden's own format (login.fido2Credentials: P-256 ECDSA, PKCS#8 key in keyValue), so the
same passkeys work in the Bitwarden browser extension and phone apps. "Touching the key" is the Ultimit
prompt (VaultKeyPanel.qml): nothing is created or signed without the person at the PC saying yes, with the
site's name on screen. The signature counter stays 0 (as Bitwarden does), so signing in never writes to the
vault.

The store (vaultd) gives:  creds(rp_id) -> [{"item", "name", "cred"}],  save(rp, user, cred) -> None,
ask(kind, info, cancelled) -> None (no / timed out) or the chosen index.
"""
import base64
import hashlib
import os
import socket
import threading
import time
import uuid
from datetime import datetime, timezone

import cbor2
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

RELAY = "/run/ultimit-passkey/sock"
REPORT = 64
AAGUID = uuid.UUID("d548826e-79b4-db40-a3d8-11116f7e8349").bytes      # Bitwarden's, so sites show "Bitwarden"

# CTAPHID
BROADCAST = 0xFFFFFFFF
PING, MSG, INIT, WINK, CBOR, CANCEL, KEEPALIVE, ERROR = 0x81, 0x83, 0x86, 0x88, 0x90, 0x91, 0xBB, 0xBF
ERR_INVALID_CMD, ERR_INVALID_PAR, ERR_INVALID_LEN, ERR_INVALID_SEQ = 0x01, 0x02, 0x03, 0x04
ERR_TIMEOUT, ERR_BUSY, ERR_INVALID_CHANNEL, ERR_OTHER = 0x05, 0x06, 0x0B, 0x7F
CAPS = 0x01 | 0x04 | 0x08          # WINK, CBOR, NMSG (no U2F)
STATUS_UPNEEDED = 2

# CTAP2
MAKE_CREDENTIAL, GET_ASSERTION, GET_INFO, GET_NEXT_ASSERTION, SELECTION = 0x01, 0x02, 0x04, 0x08, 0x0B
OK = 0x00
E_INVALID_COMMAND, E_INVALID_CBOR, E_MISSING_PARAMETER = 0x01, 0x12, 0x14
E_CREDENTIAL_EXCLUDED, E_UNSUPPORTED_ALGORITHM, E_OPERATION_DENIED = 0x19, 0x26, 0x27
E_KEEPALIVE_CANCEL, E_NO_CREDENTIALS, E_USER_ACTION_TIMEOUT, E_NOT_ALLOWED = 0x2D, 0x2E, 0x2F, 0x30
E_PIN_AUTH_INVALID, E_PIN_NOT_SET = 0x33, 0x35
ES256 = -7
FLAG_UP, FLAG_UV, FLAG_AT = 0x01, 0x04, 0x40


class CtapError(Exception):
    def __init__(self, code):
        super().__init__(f"CTAP error 0x{code:02x}")
        self.code = code


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def unb64u(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def cred_id_bytes(cid):
    """Bitwarden keeps the credential id as a GUID string, or "b64.<base64url>" for ids made elsewhere."""
    if cid.startswith("b64."):
        return unb64u(cid[4:])
    try:
        return uuid.UUID(cid).bytes
    except ValueError:
        return cid.encode()


def private_key(cred):
    k = serialization.load_der_private_key(unb64u(cred["keyValue"]), password=None)
    if not isinstance(k, ec.EllipticCurvePrivateKey) or k.curve.name != "secp256r1":
        raise CtapError(E_UNSUPPORTED_ALGORITHM)
    return k


def cose_key(pub):
    n = pub.public_numbers()
    return cbor2.dumps({1: 2, 3: ES256, -1: 1, -2: n.x.to_bytes(32, "big"), -3: n.y.to_bytes(32, "big")},
                       canonical=True)


def auth_data(rp_id, flags, cred_id=None, pub=None):
    d = hashlib.sha256(rp_id.encode()).digest() + bytes([flags]) + (0).to_bytes(4, "big")
    if cred_id is not None:
        d += AAGUID + len(cred_id).to_bytes(2, "big") + cred_id + cose_key(pub)
    return d


def new_credential(rp, user, discoverable):
    key = ec.generate_private_key(ec.SECP256R1())
    pkcs8 = key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8,
                              serialization.NoEncryption())
    cred = {"credentialId": str(uuid.uuid4()), "keyType": "public-key", "keyAlgorithm": "ECDSA",
            "keyCurve": "P-256", "keyValue": b64u(pkcs8), "rpId": rp["id"], "rpName": rp.get("name") or rp["id"],
            "userHandle": b64u(user["id"]), "userName": user.get("name") or "",
            "userDisplayName": user.get("displayName") or "", "counter": "0",
            "discoverable": "true" if discoverable else "false",
            "creationDate": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"}
    return cred, key


class Authenticator:
    """CTAP2 over CTAPHID. feed() takes the reports programs send, send(report) gives back the key's."""

    def __init__(self, store, send):
        self.store = store
        self.send_report = send
        self.out = threading.Lock()
        self.channels = set()
        self.partial = {}            # cid -> [cmd, total, data, next seq]
        self.busy = None             # cid of the request being worked on
        self.cancelled = threading.Event()

    # ------------------------------------------------------------ CTAPHID
    def send(self, cid, cmd, data=b""):
        with self.out:
            pkt = cid.to_bytes(4, "big") + bytes([cmd]) + len(data).to_bytes(2, "big") + data[:57]
            self.send_report(pkt.ljust(REPORT, b"\0"))
            rest, seq = data[57:], 0
            while rest:
                self.send_report((cid.to_bytes(4, "big") + bytes([seq]) + rest[:59]).ljust(REPORT, b"\0"))
                rest, seq = rest[59:], seq + 1

    def error(self, cid, code):
        self.send(cid, ERROR, bytes([code]))

    def feed(self, rep):
        if len(rep) != REPORT:
            return
        cid = int.from_bytes(rep[:4], "big")
        b = rep[4]
        if b & 0x80:
            cmd, n = b, int.from_bytes(rep[5:7], "big")
            if n > 7609:
                self.error(cid, ERR_INVALID_LEN)
                return
            if cid in self.partial and cmd != INIT:
                self.partial.pop(cid)
                self.error(cid, ERR_INVALID_SEQ)
                return
            self.partial[cid] = [cmd, n, rep[7:7 + min(n, 57)], 0]
        else:
            p = self.partial.get(cid)
            if p is None:
                return                      # stray continuation: ignore, as the spec says
            if b != p[3]:
                self.partial.pop(cid)
                self.error(cid, ERR_INVALID_SEQ)
                return
            p[2] += rep[5:5 + min(59, p[1] - len(p[2]))]
            p[3] += 1
        p = self.partial[cid]
        if len(p[2]) >= p[1]:
            del self.partial[cid]
            self.message(cid, p[0], p[2])

    def message(self, cid, cmd, data):
        if cmd == INIT:
            if len(data) != 8:
                self.error(cid, ERR_INVALID_LEN)
                return
            if cid == BROADCAST:
                new = int.from_bytes(os.urandom(4), "big") & 0x7FFFFFFF or 1
                self.channels.add(new)
            else:
                new = cid
                if self.busy == cid:
                    self.cancelled.set()
            self.send(cid, INIT, data + new.to_bytes(4, "big") + bytes([2, 1, 0, 0, CAPS]))
            return
        if cid == BROADCAST or cid == 0 or cid not in self.channels:
            self.error(cid, ERR_INVALID_CHANNEL)
            return
        if cmd == CANCEL:
            if self.busy == cid:
                self.cancelled.set()
            return                           # CANCEL gets no answer of its own
        if self.busy is not None:
            self.error(cid, ERR_BUSY)
            return
        if cmd == PING:
            self.send(cid, PING, data)
        elif cmd == WINK:
            self.send(cid, WINK)
        elif cmd == CBOR:
            if not data:
                self.error(cid, ERR_INVALID_LEN)
                return
            self.busy = cid
            self.cancelled.clear()
            threading.Thread(target=self.work, args=(cid, data), daemon=True).start()
        else:
            self.error(cid, ERR_INVALID_CMD)

    def work(self, cid, data):
        try:
            try:
                rep = bytes([OK]) + self.ctap(cid, data[0], data[1:])
            except CtapError as e:
                rep = bytes([e.code])
            except Exception as e:           # a broken request must not take the key down
                print("passkey:", repr(e), flush=True)
                rep = bytes([ERR_OTHER])
            self.send(cid, CBOR, rep)
        finally:
            self.busy = None

    def ask(self, cid, kind, info):
        """Show the Ultimit prompt, sending KEEPALIVE (waiting for the user) meanwhile."""
        done = threading.Event()

        def keepalive():
            while not done.wait(0.1):
                self.send(cid, KEEPALIVE, bytes([STATUS_UPNEEDED]))
        threading.Thread(target=keepalive, daemon=True).start()
        try:
            r = self.store.ask(kind, info, self.cancelled)
        finally:
            done.set()
        if self.cancelled.is_set():
            raise CtapError(E_KEEPALIVE_CANCEL)
        return r

    # ------------------------------------------------------------ CTAP2
    def ctap(self, cid, cmd, body):
        try:
            req = cbor2.loads(body) if body else {}
        except Exception:
            raise CtapError(E_INVALID_CBOR)
        if not isinstance(req, dict):
            raise CtapError(E_INVALID_CBOR)
        if cmd == GET_INFO:
            return cbor2.dumps({1: ["FIDO_2_0"], 2: [], 3: AAGUID,
                                4: {"rk": True, "up": True, "uv": True, "plat": False},
                                5: 1200, 9: ["usb"], 10: [{"alg": ES256, "type": "public-key"}]}, canonical=True)
        if cmd == MAKE_CREDENTIAL:
            return self.make_credential(cid, req)
        if cmd == GET_ASSERTION:
            return self.get_assertion(cid, req)
        if cmd in (GET_NEXT_ASSERTION, SELECTION):
            raise CtapError(E_NOT_ALLOWED)
        raise CtapError(E_INVALID_COMMAND)      # no PIN, reset or credential management: Bitwarden does that

    def selection(self, cid, rp_id=""):
        """Browsers ask every key for a touch to pick one; answer as a key with no PIN would."""
        if self.ask(cid, "select", {"rpId": rp_id}) is None:
            raise CtapError(E_OPERATION_DENIED)
        raise CtapError(E_PIN_NOT_SET)

    def make_credential(self, cid, req):
        cdh, rp, user, params = req.get(1), req.get(2), req.get(3), req.get(4)
        if not isinstance(cdh, bytes) or not isinstance(rp, dict) or not isinstance(user, dict) \
                or not isinstance(params, list) or not isinstance(rp.get("id"), str) \
                or not isinstance(user.get("id"), bytes):
            raise CtapError(E_MISSING_PARAMETER)
        if 8 in req:
            if req[8] == b"":
                self.selection(cid, rp["id"])
            raise CtapError(E_PIN_AUTH_INVALID)
        if rp["id"] == ".dummy":
            self.selection(cid)
        if not any(isinstance(p, dict) and p.get("alg") == ES256 and p.get("type") == "public-key" for p in params):
            raise CtapError(E_UNSUPPORTED_ALGORITHM)
        opts = req.get(7) or {}
        rk = bool(opts.get("rk"))
        info = {"rpId": rp["id"], "rpName": rp.get("name") or "", "userName": user.get("name") or "",
                "userDisplayName": user.get("displayName") or ""}
        excl = {bytes(c.get("id")) for c in (req.get(5) or []) if isinstance(c, dict) and isinstance(c.get("id"), bytes)}
        if excl and any(cred_id_bytes(c["cred"].get("credentialId") or "") in excl for c in self.store.creds(rp["id"])):
            self.ask(cid, "exists", info)
            raise CtapError(E_CREDENTIAL_EXCLUDED)
        if self.ask(cid, "create", info) is None:
            raise CtapError(E_OPERATION_DENIED)
        cred, key = new_credential(rp, user, rk)
        self.store.save(rp, user, cred)
        cid_bytes = cred_id_bytes(cred["credentialId"])
        ad = auth_data(rp["id"], FLAG_UP | FLAG_UV | FLAG_AT, cid_bytes, key.public_key())
        return cbor2.dumps({1: "none", 2: ad, 3: {}}, canonical=True)

    def get_assertion(self, cid, req):
        rp_id, cdh = req.get(1), req.get(2)
        if not isinstance(rp_id, str) or not isinstance(cdh, bytes):
            raise CtapError(E_MISSING_PARAMETER)
        if 6 in req:
            if req[6] == b"":
                self.selection(cid, rp_id)
            raise CtapError(E_PIN_AUTH_INVALID)
        allow = [bytes(c["id"]) for c in (req.get(3) or []) if isinstance(c, dict) and isinstance(c.get("id"), bytes)]
        opts = req.get(5) or {}
        up = opts.get("up", True) is not False
        found = self.store.creds(rp_id)
        if allow:
            found = [c for c in found if cred_id_bytes(c["cred"].get("credentialId") or "") in allow]
        else:
            found = [c for c in found if (c["cred"].get("discoverable") or "true") != "false"]
        if not up and allow:
            if not found:
                raise CtapError(E_NO_CREDENTIALS)
            return self.assertion(found[0], rp_id, cdh, 0, False)          # "is this key one of yours?" probe
        if not found:
            self.ask(cid, "none", {"rpId": rp_id})
            raise CtapError(E_NO_CREDENTIALS)
        choice = self.ask(cid, "get", {"rpId": rp_id, "accounts": [
            {"name": c["name"], "userName": c["cred"].get("userName") or "",
             "userDisplayName": c["cred"].get("userDisplayName") or ""} for c in found]})
        if choice is None:
            raise CtapError(E_OPERATION_DENIED)
        if not isinstance(choice, int) or not 0 <= choice < len(found):
            choice = 0
        return self.assertion(found[choice], rp_id, cdh, FLAG_UP | FLAG_UV, not allow)

    @staticmethod
    def assertion(c, rp_id, cdh, flags, whole_user):
        cred = c["cred"]
        ad = auth_data(rp_id, flags)
        sig = private_key(cred).sign(ad + cdh, ec.ECDSA(hashes.SHA256()))
        rep = {1: {"id": cred_id_bytes(cred.get("credentialId") or ""), "type": "public-key"}, 2: ad, 3: sig}
        if cred.get("userHandle"):
            user = {"id": unb64u(cred["userHandle"])}
            if whole_user:
                user.update({"name": cred.get("userName") or "", "displayName": cred.get("userDisplayName") or ""})
            rep[4] = user
        return cbor2.dumps(rep, canonical=True)


class Device:
    """The virtual key: one connection to the root relay while the vault is unlocked, reconnecting if the
    relay goes away (seat switched back, relay restarted). Missing relay = passkeys simply aren't offered."""

    def __init__(self, store, path=RELAY):
        self.store, self.path = store, path
        self.sock = None
        self.stopped = threading.Event()
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while not self.stopped.is_set():
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(self.path)
            except OSError:
                if self.stopped.wait(30):
                    return
                continue
            self.sock = s
            if self.stopped.is_set():
                s.close()
                return
            auth = Authenticator(self.store, s.sendall)
            try:
                buf = b""
                while True:
                    chunk = s.recv(REPORT * 16)
                    if not chunk:
                        break
                    buf += chunk
                    while len(buf) >= REPORT:
                        auth.feed(buf[:REPORT])
                        buf = buf[REPORT:]
            except OSError:
                pass
            finally:
                auth.cancelled.set()
                s.close()
                self.sock = None
            if self.stopped.wait(5):
                return

    def stop(self):
        self.stopped.set()
        s = self.sock
        if s is not None:
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
