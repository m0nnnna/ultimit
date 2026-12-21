#!/usr/bin/python3 -I
"""Tests for chats with helpers (the crew), against fixtures/fake-claude and fake-codex:
python3 -I apps/claude/test_crew.py"""
import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from test_codex import CodexHelper  # noqa: E402  (setUp and helpers only; it carries no tests)


class Crew(CodexHelper):
    def project(self, lead, helpers=()):
        return self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": lead["id"],
                                                        "helpers": [h["id"] for h in helpers]}))["project"]["id"]

    def started(self, ev):
        return [e for e in ev if e["ev"] == "started"][0]

    def test_new_chat_takes_project_helpers(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art, lead])
        self.assertEqual(self.j("state")["projects"][-1]["helpers"], [art["id"], lead["id"]])
        st = self.started(self.session(pid, "new"))
        self.assertEqual(st["crew"], [{"account": art["id"], "name": "Art", "provider": "codex",
                                       "goodAt": "visual design, art, UI look and styling, images"}])

    def test_crew_op_changes_and_persists(self):
        lead, art, two = self.add_logged_in("Work"), self.add_codex("Art"), self.add_logged_in("Two")
        pid = self.project(lead)
        ev = self.session(pid, "new", {"op": "crew", "helpers": [art["id"], "nope", lead["id"], two["id"]]},
                          {"op": "send", "text": "hi"})
        crews = [e["crew"] for e in ev if e["ev"] == "crew"]
        self.assertEqual([h["account"] for h in crews[0]], [art["id"], two["id"]])
        chat = self.started(ev)["chat"]
        self.assertEqual(self.j("chat", pid, chat)["meta"]["helpers"],
                         [{"account": art["id"], "session": ""}, {"account": two["id"], "session": ""}])
        st = self.started(self.session(pid, chat))
        self.assertEqual([h["account"] for h in st["crew"]], [art["id"], two["id"]])

    def test_crew_change_keeps_helper_sessions(self):
        lead, art, two = self.add_logged_in("Work"), self.add_codex("Art"), self.add_logged_in("Two")
        pid = self.project(lead, [art, two])
        chat = self.started(self.session(pid, "new", {"op": "send", "text": "hi"}))["chat"]
        mp = os.path.join(self.tmp.name, "data", "chats", pid, chat + ".json")
        with open(mp) as f:
            m = json.load(f)
        m["helpers"][0]["session"] = "thread-1"
        with open(mp, "w") as f:
            json.dump(m, f)
        self.session(pid, chat, {"op": "crew", "helpers": [art["id"]]})
        self.assertEqual(self.j("chat", pid, chat)["meta"]["helpers"], [{"account": art["id"], "session": "thread-1"}])

    def test_old_chat_meta_has_no_helpers(self):
        lead = self.add_logged_in("Work")
        pid = self.project(lead)
        chat = self.started(self.session(pid, "new", {"op": "send", "text": "hi"}))["chat"]
        mp = os.path.join(self.tmp.name, "data", "chats", pid, chat + ".json")
        with open(mp) as f:
            m = json.load(f)
        m.pop("helpers", None)
        with open(mp, "w") as f:
            json.dump(m, f)
        self.assertEqual(self.started(self.session(pid, chat))["crew"], [])


if __name__ == "__main__":
    unittest.main()
