#!/usr/bin/env python3
"""Unit tests for vaultd.py. Run: python3 apps/vault/test_vault.py
Nothing talks to Bitwarden: the service drives the fake `bw` in fixtures/fake-bw (master password
"correct horse"; emails starting with "2fa" get asked for the code 123456)."""
import importlib.machinery, importlib.util, json, os, shutil, tempfile, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="vault-test-")
os.environ["VAULT_BW"] = os.path.join(HERE, "fixtures", "fake-bw")
os.environ["VAULT_DIR"] = TMP + "/data"
os.environ["VAULT_SOCK"] = TMP + "/sock/sock"
os.environ["XDG_CONFIG_HOME"] = TMP + "/config"


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, path)
    spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec)
    loader.exec_module(m)
    return m


vd = load("vaultd", os.path.join(HERE, "vaultd.py"))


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


if __name__ == "__main__":
    try:
        unittest.main(verbosity=1)
    finally:
        shutil.rmtree(TMP, ignore_errors=True)
