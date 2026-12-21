#!/usr/bin/python3 -I
"""Tests for Codex support in ai.py, against fixtures/fake-codex: python3 -I apps/ai/test_codex.py"""
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_ai as test_claude  # noqa: E402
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


class CodexChats(CodexHelper):
    def project(self, acc):
        return self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": acc["id"]}))["project"]["id"]

    def test_codex_chat_isolated_and_resumes(self):
        acc = self.add_codex("Art")
        pid = self.project(acc)
        ev = self.session(pid, "new", {"op": "send", "text": "hi"})
        texts = [e["text"] for e in ev if e["ev"] == "text"]
        self.assertEqual(texts, ["codex %s leak=False" % acc["dir"]])
        self.assertTrue(any(e["ev"] == "delta" for e in ev))
        res = [e for e in ev if e["ev"] == "result"][0]
        self.assertFalse(res["error"])
        self.assertEqual(res["context"]["window"], 272000)
        self.assertEqual(self.j("usage")["accounts"][acc["id"]]["windows"]["five_hour"]["used"], 0.4)
        chat = [e for e in ev if e["ev"] == "started"][0]["chat"]
        meta = self.j("chat", pid, chat)
        self.assertTrue(meta["meta"]["session"])
        self.assertEqual([i["k"] for i in meta["items"]], ["user", "claude"])
        ev2 = self.session(pid, chat, {"op": "send", "text": "again"})
        self.assertFalse([e for e in ev2 if e["ev"] == "result"][0]["error"])
        self.assertEqual(self.j("chat", pid, chat)["meta"]["session"], meta["meta"]["session"])   # same thread

    def test_codex_approval_allow_and_deny(self):
        acc = self.add_codex("Art")
        pid = self.project(acc)
        ev = self.session(pid, "new", {"op": "send", "text": "write it"}, answer=lambda e: (True, False))
        ask = [e for e in ev if e["ev"] == "ask"][0]
        self.assertEqual((ask["tool"], ask["summary"]), ("Edit", "notes.txt"))
        self.assertIn("decision: accept", [e["text"] for e in ev if e["ev"] == "text"])
        ev = self.session(pid, "new", {"op": "send", "text": "write it"}, answer=lambda e: (True, True))
        self.assertIn("decision: acceptForSession", [e["text"] for e in ev if e["ev"] == "text"])
        ev = self.session(pid, "new", {"op": "send", "text": "write it"}, answer=lambda e: (False, False))
        self.assertIn("decision: decline", [e["text"] for e in ev if e["ev"] == "text"])
        self.assertTrue([e for e in ev if e["ev"] == "tool_result"][0]["error"])

    def test_codex_cancelled_approval(self):
        acc = self.add_codex("Art")
        pid = self.project(acc)
        ev = self.session(pid, "new", {"op": "send", "text": "write-cancel"}, answer=lambda e: None)
        rid = [e for e in ev if e["ev"] == "ask"][0]["rid"]
        self.assertIn({"ev": "asked", "rid": rid, "allow": False, "cancelled": True}, ev)

    def test_codex_not_signed_in(self):
        acc = self.j("account-add", "Art", "codex")["account"]
        pid = self.project(acc)
        ev = self.session(pid, "new", {"op": "send", "text": "hi"})
        res = [e for e in ev if e["ev"] == "result"][0]
        self.assertTrue(res["error"])
        self.assertIn("codex login", res["text"])

    def test_chat_cannot_move_between_providers(self):
        acc, cl = self.add_codex("Art"), self.add_logged_in("Work")
        pid = self.project(acc)
        chat = [e for e in self.session(pid, "new", {"op": "send", "text": "hi"}) if e["ev"] == "started"][0]["chat"]
        r = self.j("chat-account", pid, chat, cl["id"])
        self.assertEqual(r, {"ok": False, "err": "A chat can only move between accounts of the same kind"})


class ReviewFixes(unittest.TestCase):
    def test_lead_waits_long_for_helpers(self):
        a = codex.app_server_args("codex", {"name": "ai", "command": "py", "args": [], "env": {}})
        self.assertIn("mcp_servers.ai.tool_timeout_sec=3600", a)     # a helper task can take many minutes

    def test_accept_edits_still_asks_before_commands(self):
        self.assertEqual(codex.PERM["acceptEdits"][0], "untrusted")

    def test_mcp_tool_result_text(self):
        e = codex.map_notification({"method": "item/completed", "params": {"item": {
            "type": "mcpToolCall", "id": "m1", "server": "ai", "tool": "ask_helper", "status": "completed",
            "result": {"content": [{"type": "text", "text": "done"}]}, "error": None}}})
        self.assertEqual(e, [{"ev": "tool_result", "id": "m1", "error": False, "out": "done"}])


class CodexPure(unittest.TestCase):
    def test_usage_of(self):
        u = codex.usage_of({"primary": {"usedPercent": 40, "windowDurationMins": 300, "resetsAt": 5},
                            "secondary": {"usedPercent": 7, "windowDurationMins": 10080, "resetsAt": 9},
                            "other": {"usedPercent": 1, "windowDurationMins": 60}})
        self.assertEqual(u["windows"], {"five_hour": {"used": 0.4, "resets": 5}, "seven_day": {"used": 0.07, "resets": 9}})
        self.assertEqual(codex.usage_of({"primary": {"usedPercent": 1, "windowDurationMins": 60}})["windows"],
                         {"w60m": {"used": 0.01, "resets": None}})

    def test_reply_of(self):
        self.assertEqual([codex.reply_of(True, False), codex.reply_of(True, True), codex.reply_of(False, True)],
                         ["accept", "acceptForSession", "decline"])

    def test_perm(self):
        self.assertEqual(codex.PERM["default"], ("untrusted", "workspace-write"))
        self.assertEqual(codex.PERM["plan"], ("on-request", "read-only"))
        self.assertEqual(codex.PERM["bypassPermissions"], ("never", "danger-full-access"))
        self.assertEqual(set(codex.PERM), {"default", "acceptEdits", "plan", "auto", "bypassPermissions"})

    def test_ask_of(self):
        a = codex.ask_of("r1", {"method": "item/commandExecution/requestApproval",
                                "params": {"itemId": "c", "command": "rm -rf build", "reason": "clean"}}, {})
        self.assertEqual((a["ev"], a["rid"], a["tool"], a["summary"], a["reason"], a["always"]),
                         ("ask", "r1", "Bash", "rm -rf build", "clean", True))
        items = {"f": {"type": "fileChange", "changes": [{"path": "a.css"}, {"path": "b.qml"}]}}
        a = codex.ask_of("r2", {"method": "item/fileChange/requestApproval", "params": {"itemId": "f"}}, items)
        self.assertEqual((a["tool"], a["summary"]), ("Edit", "a.css, b.qml"))

    def test_map_notification(self):
        m = codex.map_notification
        self.assertEqual(m({"method": "item/agentMessage/delta", "params": {"delta": "hi"}}), [{"ev": "delta", "text": "hi"}])
        self.assertEqual(m({"method": "item/completed", "params": {"item": {"type": "agentMessage", "id": "x", "text": "hi"}}}),
                         [{"ev": "text", "text": "hi"}])
        self.assertEqual(m({"method": "item/started", "params": {"item": {"type": "commandExecution", "id": "c", "command": "ls"}}}),
                         [{"ev": "tool", "id": "c", "name": "Bash", "summary": "ls"}])
        self.assertEqual(m({"method": "item/completed", "params": {"item": {"type": "commandExecution", "id": "c",
                                                                             "exitCode": 1, "aggregatedOutput": "no"}}}),
                         [{"ev": "tool_result", "id": "c", "error": True, "out": "no"}])
        self.assertEqual(m({"method": "item/started", "params": {"item": {"type": "reasoning", "id": "r"}}}), [{"ev": "thinking"}])
        self.assertEqual(m({"method": "something/new", "params": {}}), [])


class LoginLines(unittest.TestCase):
    def test_parse_login_line(self):
        self.assertEqual(codex.parse_login_line("Open https://x.y/z now"), {"ev": "url", "url": "https://x.y/z"})
        self.assertEqual(codex.parse_login_line("2. Enter this code: ABCD-1234"), {"ev": "code", "code": "ABCD-1234"})
        self.assertIsNone(codex.parse_login_line("hello"))


if __name__ == "__main__":
    unittest.main()
