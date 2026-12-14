#!/usr/bin/env python3
"""Unit tests for vaultd.py. Run: python3 apps/vault/test_vault.py
Nothing talks to Bitwarden: the service drives the fake `bw` in fixtures/fake-bw (master password
"correct horse"; emails starting with "2fa" get asked for the code 123456)."""
import importlib.machinery, importlib.util, json, os, queue, shutil, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="vault-test-")
os.environ["VAULT_BW"] = os.path.join(HERE, "fixtures", "fake-bw")
os.environ["VAULT_DIR"] = TMP + "/data"
os.environ["VAULT_SOCK"] = TMP + "/sock/sock"
os.environ["VAULT_ENTE"] = os.path.join(HERE, "fixtures", "fake-ente")
os.environ["XDG_CONFIG_HOME"] = TMP + "/config"


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, path)
    spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec)
    loader.exec_module(m)
    return m


vd = load("vaultd", os.path.join(HERE, "vaultd.py"))
sys.path.insert(0, HERE)


class Totp(unittest.TestCase):
    # RFC 6238 appendix B, SHA-1 seed "12345678901234567890"
    SEED = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    def test_rfc_vectors(self):
        for t, want in ((59, "94287082"), (1111111109, "07081804"), (1234567890, "89005924"), (2000000000, "69279037")):
            spec = f"otpauth://totp/x?secret={self.SEED}&digits=8"
            self.assertEqual(vd.totp_now(spec, now=t)["code"], want)

    def test_plain_secret_and_left(self):
        r = vd.totp_now("JBSWY3DPEHPK3PXP", now=61)
        self.assertEqual(len(r["code"]), 6)
        self.assertEqual(r["left"], 29)

    def test_steam(self):
        r = vd.totp_now("steam://JBSWY3DPEHPK3PXP", now=61)
        self.assertEqual(len(r["code"]), 5)
        self.assertTrue(all(c in vd.STEAM_CHARS for c in r["code"]))

    def test_empty(self):
        self.assertIsNone(vd.totp_now(""))

    def test_null_and_junk_params(self):
        # Ente exports "period=null" / "digits=null" for codes that never set them: defaults apply, no crash.
        for q in ("period=null", "digits=null", "period=&digits=", "period=abc", "period=0", "digits=0"):
            r = vd.totp_now(f"otpauth://totp/x?secret={self.SEED}&{q}", now=61)
            self.assertEqual((len(r["code"]), r["period"]), (6, 30), q)


class Service(unittest.TestCase):
    def setUp(self):
        shutil.rmtree(TMP + "/data", ignore_errors=True)
        self.v = vd.Vault()

    def h(self, **req):
        try:
            return self.v.handle(req)
        except vd.BwError as e:
            return {"ok": False, "error": str(e)}

    def test_flow(self):
        self.assertEqual(self.h(cmd="status")["state"], "unauthenticated")
        self.assertFalse(self.h(cmd="server", url="http://evil.example")["ok"])
        self.assertTrue(self.h(cmd="server", url="eu")["ok"])
        self.assertEqual(self.h(cmd="status")["server"], "eu")
        self.assertFalse(self.h(cmd="login", email="a@b.c", password="nope")["ok"])
        r = self.h(cmd="login", email="a@b.c", password="correct horse")
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.h(cmd="status")["state"], "unlocked")
        items = self.h(cmd="list")["items"]
        self.assertEqual(len(items), 2)
        self.assertNotIn("hunter2", json.dumps(items))         # list never carries secrets
        self.assertEqual([i["name"] for i in self.h(cmd="list", query="git")["items"]], ["GitHub"])
        g = self.h(cmd="get", id="i1")["item"]
        self.assertEqual(g["password"], "hunter2")
        self.assertIn("code", g["totp"])
        self.assertEqual(self.h(cmd="get", id="i2")["item"]["passkeyList"][0]["rpId"], "steampowered.com")
        self.assertTrue(self.h(cmd="lock")["ok"])
        self.assertTrue(self.h(cmd="list")["locked"])
        self.assertEqual(self.h(cmd="status")["state"], "locked")
        self.assertEqual(self.h(cmd="unlock", password="wrong")["error"], "Wrong master password.")
        self.assertTrue(self.h(cmd="unlock", password="correct horse")["ok"])
        self.assertEqual(len(self.h(cmd="list")["items"]), 2)
        self.assertEqual(self.h(cmd="logout")["state"], "unauthenticated")
        self.assertEqual(self.v.items, [])

    def test_two_step(self):
        r = self.h(cmd="login", email="2fa@b.c", password="correct horse")
        self.assertEqual(r.get("need"), "code", r)
        bad = self.h(cmd="login-code", token=r["token"], code="000000")
        self.assertFalse(bad["ok"])
        r = self.h(cmd="login", email="2fa@b.c", password="correct horse")
        ok = self.h(cmd="login-code", token=r["token"], code="123456")
        self.assertTrue(ok["ok"], ok)
        self.assertEqual(self.h(cmd="status")["state"], "unlocked")

    def test_match_and_mappings(self):
        self.assertTrue(self.h(cmd="login", email="a@b.c", password="correct horse")["ok"])
        r = self.h(cmd="match", app="steam", title="Steam Login")
        self.assertEqual(r["mapped"], [])
        self.assertEqual([i["name"] for i in r["suggested"]], ["Steam"])
        self.assertNotIn("hunter2", json.dumps(r))
        # filling needs wtype and a focused window; remember the mapping directly
        self.v.remember("org.gnome.Terminal", "", "i1")
        r = self.h(cmd="match", app="ORG.GNOME.TERMINAL", title="anything")
        self.assertEqual([i["id"] for i in r["mapped"]], ["i1"])
        self.assertNotIn("i1", [i["id"] for i in r["suggested"]])
        self.assertTrue(self.h(cmd="lock")["ok"])
        m = self.h(cmd="mappings")                          # listing and forgetting work while locked
        self.assertEqual([(x["app"], x["id"]) for x in m["mappings"]], [("org.gnome.Terminal", "i1")])
        self.assertTrue(self.h(cmd="unmap", app="org.gnome.Terminal", title="", id="i1")["ok"])
        self.assertEqual(self.h(cmd="mappings")["mappings"], [])
        self.assertTrue(self.h(cmd="match", app="x")["locked"])

    def test_generate(self):
        self.assertTrue(self.h(cmd="generate")["password"])

    def test_passkey_save_and_prompt(self):
        self.assertTrue(self.h(cmd="login", email="a@b.c", password="correct horse")["ok"])
        self.assertEqual([c["name"] for c in self.v.creds("steampowered.com")], ["Steam"])
        # a new passkey for github.com goes on the GitHub login (same site, no passkey yet)
        self.v.save({"id": "github.com", "name": "GitHub"}, {"id": b"u1", "name": "mino"},
                    {"credentialId": "x", "rpId": "github.com", "userName": "mino"})
        self.assertEqual([c["item"] for c in self.v.creds("github.com")], ["i1"])
        # one for an unknown site makes a new login
        self.v.save({"id": "example.org", "name": "Example"}, {"id": b"u2", "name": "you"},
                    {"credentialId": "y", "rpId": "example.org", "userName": "you"})
        made = self.v.creds("example.org")
        self.assertEqual(len(made), 1)
        self.assertNotIn(made[0]["item"], ("i1", "i2"))
        # the on-screen question: pending -> answered
        os.environ["ULTIMIT_SHELL_DIR"] = TMP + "/noshell"     # qs fails harmlessly
        out = []
        t = threading.Thread(target=lambda: out.append(self.v.ask("get", {"rpId": "x", "accounts": [{}, {}]},
                                                                  threading.Event())))
        t.start()
        for _ in range(50):
            pr = self.h(cmd="key-pending")["prompt"]
            if pr:
                break
            time.sleep(0.02)
        self.assertEqual(pr["kind"], "get")
        self.h(cmd="key-answer", id="wrong", allow=True, choice=1)
        self.h(cmd="key-answer", id=pr["id"], allow=True, choice=1)
        t.join(5)
        self.assertEqual(out, [1])
        self.assertIsNone(self.h(cmd="key-pending")["prompt"])


try:
    import cbor2, passkey as pk
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec
except ImportError:
    pk = None


class Ente(unittest.TestCase):
    """Ente Auth through fixtures/fake-ente; its key goes in a Bitwarden note (fake-bw)."""
    def setUp(self):
        shutil.rmtree(TMP + "/data", ignore_errors=True)
        self.v = vd.Vault()
        self.h = Service.h.__get__(self)
        self.assertTrue(self.h(cmd="login", email="a@b.c", password="correct horse")["ok"])

    def wait_codes(self, n=2):
        for _ in range(100):
            if len(self.v.ente.codes) >= n and not self.v.ente.syncing:
                return
            time.sleep(0.05)
        self.fail("no codes: " + json.dumps(self.h(cmd="ente-status")))

    def test_sign_in_sync_lock(self):
        self.assertFalse(self.h(cmd="ente-status")["signedIn"])
        self.assertTrue(self.h(cmd="ente-login", email="me@ente.io", password="pw")["ok"])
        note = self.v.ente.note()
        self.assertTrue(note and self.v.ente.key())
        self.wait_codes()
        r = self.h(cmd="codes")
        self.assertEqual([c["name"] for c in r["codes"]], ["GitHub", "Steam"])     # no HOTP, nothing from Trash
        self.assertNotIn("GEZD", json.dumps(r))                                     # secrets stay in vaultd
        gh = r["codes"][0]
        self.assertEqual(gh["code"], vd.totp_now("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")["code"])
        self.assertEqual(len(r["codes"][1]["code"]), 5)
        self.assertEqual([c["name"] for c in self.h(cmd="codes", query="steam mino")["codes"]], ["Steam"])
        self.h(cmd="lock")
        self.assertEqual(self.v.ente.codes, [])
        self.assertTrue(self.h(cmd="codes")["locked"])
        self.assertTrue(self.h(cmd="unlock", password="correct horse")["ok"])
        self.wait_codes()                                    # reopened with the key from the note
        self.assertTrue(self.h(cmd="ente-status")["signedIn"])
        self.assertEqual(self.v.ente.key(), note["notes"])
        self.assertTrue(self.h(cmd="ente-logout")["ok"])
        self.assertFalse(self.h(cmd="ente-status")["signedIn"])
        self.assertEqual(self.h(cmd="codes")["codes"], [])

    def test_second_steps(self):
        r = self.h(cmd="ente-login", email="2fa@ente.io", password="pw")
        self.assertEqual(r.get("need"), ["totp"], r)
        self.assertFalse(self.h(cmd="ente-login-code", token="nope", totp="123456")["ok"])
        self.assertTrue(self.h(cmd="ente-login-code", token=r["token"], totp="123456")["ok"])
        self.h(cmd="ente-logout")
        r = self.h(cmd="ente-login", email="mail@ente.io", password="pw")
        self.assertEqual(r.get("need"), ["otp"], r)
        r = self.h(cmd="ente-login-code", token=r["token"], otp="111111")
        self.assertEqual(r.get("need"), ["otp", "totp"], r)     # the first email code was used up
        r = self.h(cmd="ente-login-code", token=r["token"], otp="111111", totp="123456")
        self.assertTrue(r["ok"], r)
        self.wait_codes()


class FakeStore:
    def __init__(self):
        self.saved, self.answer, self.asked = [], 0, []

    def creds(self, rp_id):
        return [{"item": "n", "name": "Site", "cred": c} for c in self.saved if c["rpId"] == rp_id]

    def save(self, rp, user, cred):
        self.saved.append(cred)

    def ask(self, kind, info, cancelled):
        self.asked.append(kind)
        return self.answer


@unittest.skipIf(pk is None, "python3-cbor2 / python3-cryptography not installed")
class Passkey(unittest.TestCase):
    def setUp(self):
        self.store = FakeStore()
        self.q = queue.Queue()
        self.a = pk.Authenticator(self.store, self.q.put)
        self.a.feed(self.pkt(pk.BROADCAST, pk.INIT, b"12345678"))
        r = self.q.get(timeout=2)
        self.assertEqual(r[7:15], b"12345678")
        self.cid = int.from_bytes(r[15:19], "big")

    @staticmethod
    def pkt(cid, cmd, data):
        out = [(cid.to_bytes(4, "big") + bytes([cmd]) + len(data).to_bytes(2, "big") + data[:57]).ljust(64, b"\0")]
        rest, seq = data[57:], 0
        while rest:
            out.append((cid.to_bytes(4, "big") + bytes([seq]) + rest[:59]).ljust(64, b"\0"))
            rest, seq = rest[59:], seq + 1
        return out[0] if len(out) == 1 else out

    def call(self, cmd, req=None):
        msg = bytes([cmd]) + (cbor2.dumps(req) if req is not None else b"")
        p = self.pkt(self.cid, pk.CBOR, msg)
        for r in (p if isinstance(p, list) else [p]):
            self.a.feed(r)
        while True:
            r = self.q.get(timeout=5)
            if r[4] == pk.KEEPALIVE:
                continue
            self.assertEqual(r[4], pk.CBOR)
            n = int.from_bytes(r[5:7], "big")
            data = r[7:7 + min(n, 57)]
            while len(data) < n:
                data += self.q.get(timeout=2)[5:5 + min(59, n - len(data))]
            return data[0], (cbor2.loads(data[1:]) if len(data) > 1 else None)

    def test_ping_multi_packet(self):
        blob = bytes(range(200))
        for r in self.pkt(self.cid, pk.PING, blob):
            self.a.feed(r)
        first = self.q.get(timeout=2)
        data = first[7:64]
        while len(data) < 200:
            data += self.q.get(timeout=2)[5:]
        self.assertEqual(data[:200], blob)

    def test_bad_channel(self):
        self.a.feed(self.pkt(0x1234, pk.PING, b"x"))
        self.assertEqual(self.q.get(timeout=2)[4], pk.ERROR)

    def test_register_then_sign_in(self):
        st, info = self.call(pk.GET_INFO)
        self.assertEqual((st, info[1]), (0, ["FIDO_2_0"]))
        cdh = os.urandom(32)
        st, att = self.call(pk.MAKE_CREDENTIAL, {1: cdh, 2: {"id": "example.org", "name": "Ex"},
                                                3: {"id": b"user-1", "name": "me"},
                                                4: [{"alg": -7, "type": "public-key"}], 7: {"rk": True}})
        self.assertEqual(st, 0, hex(st))
        ad = att[2]
        n = int.from_bytes(ad[53:55], "big")
        cred_id, cose = ad[55:55 + n], cbor2.loads(ad[55 + n:])
        pub = ec.EllipticCurvePublicNumbers(int.from_bytes(cose[-2], "big"), int.from_bytes(cose[-3], "big"),
                                            ec.SECP256R1()).public_key()
        self.assertEqual(len(self.store.saved), 1)
        # excluded: it already exists
        st, _ = self.call(pk.MAKE_CREDENTIAL, {1: cdh, 2: {"id": "example.org"}, 3: {"id": b"u"},
                                              4: [{"alg": -7, "type": "public-key"}], 5: [{"id": cred_id, "type": "public-key"}]})
        self.assertEqual(st, 0x19)
        # discoverable sign-in, signature checks out with the registered key
        cdh2 = os.urandom(32)
        st, a = self.call(pk.GET_ASSERTION, {1: "example.org", 2: cdh2})
        self.assertEqual(st, 0)
        self.assertEqual(a[1]["id"], cred_id)
        self.assertEqual(a[4]["id"], b"user-1")
        pub.verify(a[3], a[2] + cdh2, ec.ECDSA(hashes.SHA256()))
        # the user says no
        self.store.answer = None
        st, _ = self.call(pk.GET_ASSERTION, {1: "example.org", 2: cdh2})
        self.assertEqual(st, 0x27)
        # nothing for another site
        st, _ = self.call(pk.GET_ASSERTION, {1: "other.org", 2: cdh2})
        self.assertEqual(st, 0x2E)


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)
