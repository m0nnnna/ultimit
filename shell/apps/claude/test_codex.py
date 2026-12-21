#!/usr/bin/python3 -I
"""Tests for Codex support in claude.py, against fixtures/fake-codex: python3 -I apps/claude/test_codex.py"""
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_claude  # noqa: E402
import codex  # noqa: E402

# test_claude's setUp and helpers, without its tests (so they don't run again here)
ClaudeHelper = type("ClaudeHelper", (unittest.TestCase,),
                    {k: v for k, v in vars(test_claude.ClaudeHelper).items() if not k.startswith("test_")})

FAKE_CODEX = os.path.join(HERE, "fixtures", "fake-codex")


class CodexHelper(ClaudeHelper):
    def setUp(self):
        super().setUp()
        self.env.update(ULTIMIT_CODEX_BIN=FAKE_CODEX, OPENAI_API_KEY="sk-leak", CODEX_HOME="/leak")

    def add_codex(self, name="Art"):
        acc = self.j("account-add", name, "codex")["account"]
        ev = self.events("login", acc["id"], stdin="approved\n")
        self.assertTrue(ev[-1]["ok"], ev)
        return acc


class CodexAccounts(CodexHelper):
    def test_codex_account_login_status_logout(self):
        acc = self.j("account-add", "Art", "codex")["account"]
        self.assertEqual(acc["provider"], "codex")
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])
        ev = self.events("login", acc["id"], stdin="approved\n")
        self.assertIn({"ev": "url", "url": "https://auth.openai.com/codex/device"}, ev)
        self.assertIn({"ev": "code", "code": "ABCD-1234"}, ev)
        self.assertTrue(ev[-1]["ok"], ev)
        self.assertTrue(os.path.exists(os.path.join(acc["dir"], "auth.json")))   # its own CODEX_HOME, not /leak
        self.assertTrue(self.j("auth-status", acc["id"])["loggedIn"])
        self.assertTrue(self.j("logout", acc["id"])["ok"])
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])

    def test_old_accounts_are_claude_and_goodat_defaults(self):
        c = self.add_logged_in("Work")
        x = self.j("account-add", "Art", "codex")["account"]
        st = {a["id"]: a for a in self.j("state")["accounts"]}
        self.assertEqual(st[c["id"]]["provider"], "claude")
        self.assertEqual(st[c["id"]]["goodAt"], "architecture, systems code, debugging, long multi-file changes")
        self.assertEqual(st[x["id"]]["goodAt"], "visual design, art, UI look and styling, images")
        self.assertTrue(self.j("account-goodat", x["id"], "pixel art")["ok"])
        self.assertEqual({a["id"]: a for a in self.j("state")["accounts"]}[x["id"]]["goodAt"], "pixel art")

    def test_accounts_json_without_provider_still_loads(self):
        os.makedirs(os.path.join(self.tmp.name, "data"), exist_ok=True)
        with open(os.path.join(self.tmp.name, "data", "accounts.json"), "w") as f:
            json.dump({"accounts": [{"id": "old", "name": "Old", "dir": ""}]}, f)
        a = self.j("state")["accounts"][0]
        self.assertEqual((a["id"], a["provider"]), ("old", "claude"))

    def test_my_codex_uses_home_codex(self):
        a = self.j("account-default", "codex")["account"]
        self.assertEqual((a["provider"], a["dir"], a["name"]), ("codex", "", "My Codex"))
        self.assertEqual(self.j("account-default")["account"]["name"], "My Claude Code")   # both can exist
        self.events("login", a["id"], stdin="approved\n")
        self.assertTrue(os.path.exists(os.path.join(self.home, ".codex", "auth.json")))


class CodexCli(CodexHelper):
    def test_cli_reports_codex(self):
        self.assertEqual(self.j("cli")["codex"], {"path": FAKE_CODEX, "version": "9.9.9"})
        self.env["ULTIMIT_CODEX_BIN"] = os.path.join(self.tmp.name, "nope")
        self.assertEqual(self.j("cli")["codex"]["path"], "")

    def test_install_codex_cmd(self):
        self.env["ULTIMIT_CODEX_INSTALL_CMD"] = "echo installed"
        ev = self.events("install", "codex")
        self.assertIn({"ev": "line", "text": "installed"}, ev)
        self.assertTrue(ev[-1]["ok"], ev)
        self.assertEqual(ev[-1]["cli"]["codex"]["version"], "9.9.9")

    def test_install_codex_failure(self):
        self.env["ULTIMIT_CODEX_INSTALL_CMD"] = "echo 'no network'; exit 3"
        ev = self.events("install", "codex")
        self.assertFalse(ev[-1]["ok"])
        self.assertIn("no network", ev[-1]["err"])


class LoginLines(unittest.TestCase):
    def test_parse_login_line(self):
        self.assertEqual(codex.parse_login_line("Open https://x.y/z now"), {"ev": "url", "url": "https://x.y/z"})
        self.assertEqual(codex.parse_login_line("2. Enter this code: ABCD-1234"), {"ev": "code", "code": "ABCD-1234"})
        self.assertIsNone(codex.parse_login_line("hello"))


if __name__ == "__main__":
    unittest.main()
