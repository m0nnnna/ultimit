#!/usr/bin/python3 -I
"""Tests for chats with helpers (the crew), against fixtures/fake-claude and fake-codex:
python3 -I apps/ai/test_crew.py"""
import json
import os
import socket
import subprocess
import sys
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from test_codex import CodexHelper  # noqa: E402  (setUp and helpers only; it carries no tests)


class CrewBase(CodexHelper):
    def project(self, lead, helpers=()):
        return self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": lead["id"],
                                                        "helpers": [h["id"] for h in helpers]}))["project"]["id"]

    def started(self, ev):
        return [e for e in ev if e["ev"] == "started"][0]


class Crew(CrewBase):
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

    def test_saving_a_project_without_helpers_keeps_them(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        self.j("project-save", stdin=json.dumps({"id": pid, "name": "G2", "dir": self.proj_dir, "account": lead["id"]}))
        p = [x for x in self.j("state")["projects"] if x["id"] == pid][0]
        self.assertEqual((p["name"], p["helpers"]), ("G2", [art["id"]]))

    def test_chat_helpers_cmd(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead)
        chat = self.started(self.session(pid, "new", {"op": "send", "text": "hi"}))["chat"]
        r = self.j("chat-helpers", pid, chat, ",".join([art["id"], "nope", lead["id"]]))
        self.assertTrue(r["ok"])
        self.assertEqual([h["account"] for h in r["crew"]], [art["id"]])
        self.assertEqual(self.j("chat", pid, chat)["meta"]["helpers"], [{"account": art["id"], "session": ""}])
        self.assertEqual(self.j("chat-helpers", pid, chat, "")["crew"], [])
        self.assertFalse(self.j("chat-helpers", pid, "nochat", "")["ok"])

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



class HandOff(CrewBase):
    def lead_texts(self, ev):
        return [e["text"] for e in ev if e["ev"] == "text" and "helper" not in e]

    def test_claude_lead_asks_codex_helper(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a button" % art["id"]})
        hs = [e for e in ev if e.get("helper") == art["id"]]
        self.assertEqual(hs[0], {"ev": "helper_start", "helper": art["id"], "name": "Art", "task": "draw a button"})
        self.assertIn("codex %s leak=False" % art["dir"], [e["text"] for e in hs if e["ev"] == "text"])
        self.assertEqual(hs[-1]["ev"], "helper_done")
        self.assertFalse(hs[-1]["error"])
        self.assertIn("helper said: codex %s leak=False" % art["dir"], self.lead_texts(ev))
        chat = self.j("chat", pid, self.started(ev)["chat"])
        self.assertTrue(chat["meta"]["helpers"][0]["session"])
        self.assertEqual([i["k"] for i in chat["items"] if i.get("by") == art["id"]], ["helper", "claude", "helper_done"])
        # the next hand-off resumes the helper's own thread
        ev = self.session(pid, chat["meta"]["id"], {"op": "send", "text": "delegate %s again" % art["id"]})
        self.assertEqual(self.j("chat", pid, chat["meta"]["id"])["meta"]["helpers"][0]["session"],
                         chat["meta"]["helpers"][0]["session"])

    def test_helpers_work_together(self):
        lead, art, two = self.add_logged_in("Work"), self.add_codex("Art"), self.add_logged_in("Two")
        pid = self.project(lead, [art, two])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate-all %s,%s look around" % (art["id"], two["id"])})
        order = [e["ev"] for e in ev if e["ev"] in ("helper_start", "helper_done")]
        self.assertEqual(order, ["helper_start", "helper_start", "helper_done", "helper_done"])
        said = self.lead_texts(ev)[-1]
        self.assertIn("## " + art["id"], said)
        self.assertIn("## " + two["id"], said)

    def test_helper_permission_goes_to_window(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s write notes" % art["id"]},
                          answer=lambda e: (False, False))
        ask = [e for e in ev if e["ev"] == "ask"][0]
        self.assertEqual((ask["helper"], ask["tool"]), (art["id"], "Edit"))
        self.assertIn("helper said: decision: decline", self.lead_texts(ev))

    def test_codex_lead_asks_claude_helper(self):
        lead, two = self.add_codex("Art"), self.add_logged_in("Work")
        pid = self.project(lead, [two])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s check the build" % two["id"]})
        self.assertTrue(any(t.startswith("helper said: config=" + two["dir"]) for t in self.lead_texts(ev)), ev)

    def test_two_calls_run_one_after_another(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate-twice %s draw" % art["id"]})
        order = [e["ev"] for e in ev if e["ev"] in ("helper_start", "helper_done")]
        self.assertEqual(order, ["helper_start", "helper_done", "helper_start", "helper_done"])

    def test_helper_not_signed_in(self):
        lead = self.add_logged_in("Work")
        art = self.j("account-add", "Art", "codex")["account"]
        pid = self.project(lead, [art])
        t0 = time.time()
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw" % art["id"]})
        self.assertLess(time.time() - t0, 30)
        self.assertTrue([e for e in ev if e["ev"] == "helper_done"][0]["error"])
        self.assertTrue(any("helper said:" in t and "codex login" in t for t in self.lead_texts(ev)), ev)

    def test_unknown_helper(self):
        lead = self.add_logged_in("Work")
        pid = self.project(lead)
        ev = self.session(pid, "new", {"op": "send", "text": "delegate nope draw"})
        self.assertIn("helper said: No helper 'nope' in this chat.", self.lead_texts(ev))

    def test_list_helpers(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        ev = self.session(pid, "new", {"op": "send", "text": "helpers?"})
        self.assertIn("helpers: %s: Art (Codex) — good at: visual design, art, UI look and styling, images" % art["id"],
                      self.lead_texts(ev))

    def drive(self, pid, text, until, then):
        """Run a chat by hand: send text, and when an event matches until(e), do then(proc). Returns the events."""
        p = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "ai.py"), "session", pid, "new"],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=self.env)
        ev = []
        watchdog = threading.Timer(45, p.kill)
        watchdog.start()
        for line in p.stdout:
            e = json.loads(line)
            ev.append(e)
            if e["ev"] == "started":
                p.stdin.write(json.dumps({"op": "send", "text": text}) + "\n")
                p.stdin.flush()
            elif until(e):
                then(p, e)
        p.wait(timeout=30)
        watchdog.cancel()
        return ev

    def procs_with(self, needle):
        found = []
        for d in os.listdir("/proc"):
            if d.isdigit():
                try:
                    with open("/proc/%s/cmdline" % d, "rb") as f:
                        cmd = f.read()
                    with open("/proc/%s/environ" % d, "rb") as f:
                        env = f.read()
                except OSError:
                    continue
                if needle.encode() in cmd or needle.encode() in env:
                    found.append(d)
        return found

    def test_close_mid_helper_leaves_no_process(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])

        def close(p, e):
            p.stdin.write(json.dumps({"op": "close"}) + "\n")
            p.stdin.flush()
        t0 = time.time()
        ev = self.drive(pid, "delegate %s slow" % art["id"], lambda e: e["ev"] == "helper_start", close)
        self.assertLess(time.time() - t0, 20)
        time.sleep(1)
        self.assertEqual(self.procs_with(art["dir"]), [])
        self.assertEqual(self.procs_with(self.started(ev)["chat"]), [])

    def test_interrupt_stops_the_helper_only(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])

        def stop(p, e):
            if e["ev"] == "helper_start":
                p.stdin.write(json.dumps({"op": "interrupt"}) + "\n")
            else:
                p.stdin.write(json.dumps({"op": "close"}) + "\n")
            p.stdin.flush()
        ev = self.drive(pid, "delegate %s slow" % art["id"], lambda e: e["ev"] == "helper_start" or (e["ev"] == "result" and "helper" not in e), stop)
        self.assertIn("helper said: Interrupted by the user.", self.lead_texts(ev))

    def test_crew_socket_is_private_and_needs_token(self):
        lead, art = self.add_logged_in("Work"), self.add_codex("Art")
        pid = self.project(lead, [art])
        seen = {}

        def probe(p, e):
            run = os.path.join(self.tmp.name, "data", "run")
            socks = [os.path.join(run, n) for n in os.listdir(run)]
            seen["mode"] = os.stat(socks[0]).st_mode & 0o777
            c = socket.socket(socket.AF_UNIX)
            c.connect(socks[0])
            c.sendall(b'{"token": "wrong", "op": "list"}\n')
            seen["reply"] = json.loads(c.makefile().readline())
            c.close()
            p.stdin.write(json.dumps({"op": "close"}) + "\n")
            p.stdin.flush()
        self.env["XDG_RUNTIME_DIR"] = ""
        self.drive(pid, "delegate %s slow" % art["id"], lambda e: e["ev"] == "helper_start", probe)
        self.assertEqual(seen["mode"], 0o600)
        self.assertEqual(seen["reply"], {"ok": False, "err": "denied"})



class MoveAndLabels(CrewBase):
    def test_codex_chat_moves_and_claude_helper_starts_fresh(self):
        lead, two = self.add_codex("Art"), self.add_logged_in("Work")
        pid = self.project(lead, [two])
        other = os.path.join(self.tmp.name, "src", "other")
        os.makedirs(other)
        to = self.j("project-save", stdin=json.dumps({"name": "O", "dir": other, "account": lead["id"]}))["project"]["id"]
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s check the build" % two["id"]})
        chat = self.started(ev)["chat"]
        meta = self.j("chat", pid, chat)["meta"]
        self.assertTrue(meta["session"] and meta["helpers"][0]["session"])
        m = self.j("chat-move", pid, chat, to)
        self.assertTrue(m["ok"], m)
        self.assertEqual(m["meta"]["session"], meta["session"])            # a Codex thread resumes by id anywhere
        self.assertEqual(m["meta"]["helpers"][0]["session"], "")           # a Claude helper's session stays with the old folder

    def test_antigravity_helper_is_named_so(self):
        sys.path.insert(0, HERE)
        import ai
        line = ai.helper_line({"account": "pics", "name": "Pics", "provider": "antigravity", "goodAt": "art"})
        self.assertIn("(Antigravity)", line)


class LeadPrompt(CrewBase):
    def reply(self, ev):
        return [e["text"] for e in ev if e["ev"] == "text" and "helper" not in e and e["text"].startswith("lead=")]

    def check(self, lead_acc):
        art = self.add_codex("Paint") if lead_acc["provider"] == "claude" else self.add_logged_in("Two")
        pid = self.project(lead_acc, [art])
        ev = self.session(pid, "new", {"op": "send", "text": "prompt?"})
        self.assertTrue(self.reply(ev)[0].startswith("lead=True"), ev)
        chat = self.started(ev)["chat"]
        ev = self.session(pid, chat, {"op": "crew", "helpers": []}, {"op": "send", "text": "prompt?"})
        self.assertIn("text=[Helpers now: none — see list_helpers]", self.reply(ev)[0])
        pid2 = self.project(lead_acc)
        self.assertTrue(self.reply(self.session(pid2, "new", {"op": "send", "text": "prompt?"}))[0].startswith("lead=False"))

    def test_claude_lead_prompt(self):
        self.check(self.add_logged_in("Work"))

    def test_codex_lead_prompt(self):
        self.check(self.add_codex("Art"))

    def test_prompt_text(self):
        import ai as claude
        p = claude.system_prompt({"id": "x", "name": "G", "dir": "/g", "notes": ""}, crew=[
            {"account": "art", "name": "Art", "provider": "codex", "goodAt": "pixel art"}])
        self.assertIn("You are the lead in this chat, with helpers you can hand work to (tools list_helpers, ask_helper and ask_helpers):\n"
                      "- art: Art (Codex), good at: pixel art\n"
                      "Hand a part of the work to a helper when that part is what the helper is better at, not to save "
                      "your own usage.", p)
        self.assertNotIn("You are the lead", claude.system_prompt({"id": "x", "name": "G", "dir": "/g", "notes": ""}))


if __name__ == "__main__":
    unittest.main()
