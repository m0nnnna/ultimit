#!/usr/bin/python3 -I
"""Tests for Antigravity (agy) as an art helper in ai.py, against fixtures/fake-agy: python3 -I apps/ai/test_antigravity.py"""
import json
import os
import sys
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_crew  # noqa: E402
import agy  # noqa: E402  (not "antigravity": that name is a stdlib module)

FAKE_AGY = os.path.join(HERE, "fixtures", "fake-agy")


class AgyHelper(test_crew.CrewBase):
    def setUp(self):
        super().setUp()
        self.env.update(ULTIMIT_AGY_BIN=FAKE_AGY, GEMINI_API_KEY="leak")

    def add_agy(self, signed_in=True):
        acc = self.j("account-add", "Pics", "antigravity")["account"]
        if signed_in:
            ev = self.events("login", acc["id"], stdin="good-code\n")
            self.assertTrue(ev[-1]["ok"], ev)
        return acc

    def lead_texts(self, ev):
        return [e["text"] for e in ev if e["ev"] == "text" and not e.get("helper")]


class AgyAccounts(AgyHelper):
    def test_one_sign_in_login_status_logout(self):
        acc = self.j("account-add", "Pics", "antigravity")["account"]
        self.assertEqual((acc["provider"], acc["dir"]), ("antigravity", ""))
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])
        ev = self.events("login", acc["id"], stdin="good-code\n")
        self.assertIn({"ev": "url", "url": "https://accounts.google.com/o/oauth2/auth?fake=1"}, ev)
        self.assertIn({"ev": "code"}, ev)
        self.assertTrue(ev[-1]["ok"], ev)
        st = self.j("auth-status", acc["id"])
        self.assertEqual((st["loggedIn"], st["email"]), (True, "art@example.com"))
        self.assertTrue(self.j("logout", acc["id"])["ok"])
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])
        # Antigravity has one sign-in per PC: a second account is refused
        r = self.j("account-add", "More", "antigravity")
        self.assertFalse(r["ok"])
        self.assertIn("one sign-in", r["err"])

    def test_bad_code_fails(self):
        acc = self.j("account-add", "Pics", "antigravity")["account"]
        ev = self.events("login", acc["id"], stdin="nope\n")
        self.assertFalse(ev[-1]["ok"])
        self.assertIn("invalid authorization code", ev[-1]["err"])

    def test_goodat_default_and_cli(self):
        acc = self.add_agy(False)
        st = {a["id"]: a for a in self.j("state")["accounts"]}
        self.assertEqual(st[acc["id"]]["goodAt"], agy.GOOD_AT)
        self.assertEqual(self.j("cli")["agy"], {"path": FAKE_AGY, "version": "1.6.1"})

    def test_agy_can_lead(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(pics, [lead])
        ev = self.session(pid, "new", {"op": "send", "text": "prompt?"})
        st = self.started(ev)
        self.assertEqual([h["account"] for h in st["crew"]], [lead["id"]])
        self.assertIn("lead=True", self.lead_texts(ev))
        ev = self.session(pid, st["chat"], {"op": "send", "text": "delegate %s check the build" % lead["id"]})
        self.assertFalse([e for e in ev if e["ev"] == "ask"], ev)     # its own crew tools are allowed
        self.assertIn("mcp__ai__ask_helper", [e["name"] for e in ev if e["ev"] == "tool"])
        self.assertTrue(any(t.startswith("helper said: config=") for t in self.lead_texts(ev)), ev)
        self.assertEqual(self.j("chat", pid, st["chat"])["meta"]["context"]["window"], 1048576)


class AgyHandOff(AgyHelper):
    def test_agy_helper_makes_art(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a cat" % pics["id"]})
        hs = [e for e in ev if e.get("helper") == pics["id"]]
        self.assertEqual(hs[0]["ev"], "helper_start")
        tool = [e for e in hs if e["ev"] == "tool"][0]
        self.assertEqual((tool["name"], tool["summary"]), ("Image", "a cat"))
        self.assertTrue([e for e in hs if e["ev"] == "tool_result" and not e["error"]])
        art = os.path.join(self.proj_dir, "art")
        pics_made = os.listdir(art)
        self.assertEqual(len(pics_made), 1)
        self.assertTrue(pics_made[0].startswith("cat_") and pics_made[0].endswith(".jpg"))
        notes = [e["text"] for e in hs if e["ev"] == "note"]
        self.assertIn("Saved 1 image in art/: " + pics_made[0], notes)
        self.assertFalse(hs[-1]["error"])
        self.assertIn("helper said: I drew a cat.\n\nSaved 1 image in art/: " + pics_made[0], self.lead_texts(ev))
        chat = self.j("chat", pid, self.started(ev)["chat"])
        self.assertTrue(chat["meta"]["helpers"][0]["session"])
        self.assertIn("note", [i["k"] for i in chat["items"] if i.get("by") == pics["id"]])
        # the next task carries on in the same Antigravity conversation; only the new image is copied
        ev = self.session(pid, chat["meta"]["id"], {"op": "send", "text": "delegate %s draw a dog" % pics["id"]})
        self.assertEqual(sorted(os.listdir(art))[0][:4], "cat_")
        self.assertEqual(len(os.listdir(art)), 2)
        self.assertEqual(self.j("chat", pid, chat["meta"]["id"])["meta"]["helpers"][0]["session"],
                         chat["meta"]["helpers"][0]["session"])

    def test_art_folder_from_project(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": lead["id"],
                                                         "helpers": [pics["id"]], "art": "assets/sprites"}))["project"]["id"]
        self.assertEqual(self.j("state")["projects"][-1]["art"], "assets/sprites")
        self.session(pid, "new", {"op": "send", "text": "delegate %s draw a slime" % pics["id"]})
        self.assertEqual(len(os.listdir(os.path.join(self.proj_dir, "assets", "sprites"))), 1)
        r = self.j("project-save", stdin=json.dumps({"id": pid, "name": "G", "dir": self.proj_dir, "art": "../out"}))
        self.assertFalse(r["ok"])

    def test_agy_command_asks_the_window(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s run ls" % pics["id"]},
                          answer=lambda e: (False, False))
        ask = [e for e in ev if e["ev"] == "ask"][0]
        self.assertEqual((ask["helper"], ask["tool"], ask["summary"]), (pics["id"], "Bash", "ls"))
        self.assertIn("helper said: not allowed: ls", self.lead_texts(ev))
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s run ls" % pics["id"]},
                          answer=lambda e: (True, False))
        self.assertIn("helper said: done: ls", self.lead_texts(ev))

    def test_agy_mode_follows_project(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": lead["id"],
                                                         "helpers": [pics["id"]], "perm": "acceptEdits"}))["project"]["id"]
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s hello" % pics["id"]})
        self.assertIn("helper said: agy %s leak=False mode=accept-edits resumed=False" % self.proj_dir, self.lead_texts(ev))

    def test_agy_not_signed_in(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy(signed_in=False)
        pid = self.project(lead, [pics])
        t0 = time.time()
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a cat" % pics["id"]})
        self.assertLess(time.time() - t0, 30)
        done = [e for e in ev if e["ev"] == "helper_done"][0]
        self.assertTrue(done["error"])
        self.assertIn("Authentication required", done["text"])
        self.assertTrue(any("Authentication required" in t for t in self.lead_texts(ev)))

    def test_lost_conversation_starts_new(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        chat = self.started(self.session(pid, "new", {"op": "send", "text": "delegate %s hello" % pics["id"]}))["chat"]
        mp = os.path.join(self.tmp.name, "data", "chats", pid, chat + ".json")
        with open(mp) as f:
            m = json.load(f)
        m["helpers"][0]["session"] = "gone-1"
        with open(mp, "w") as f:
            json.dump(m, f)
        ev = self.session(pid, chat, {"op": "send", "text": "delegate %s hello" % pics["id"]})
        self.assertIn("helper said: agy %s leak=False mode=default resumed=False" % self.proj_dir, self.lead_texts(ev))
        self.assertTrue(any(e["ev"] == "note" and "earlier" in e["text"] for e in ev if e.get("helper")))


class AgyStop(AgyHelper):
    drive = test_crew.HandOff.drive
    procs_with = test_crew.HandOff.procs_with

    def test_stop_and_close_while_agy_works(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])

        def stop(p, e):
            p.stdin.write(json.dumps({"op": "interrupt"}) + "\n")
            p.stdin.flush()

        def close(p, e):
            p.stdin.write(json.dumps({"op": "close"}) + "\n")
            p.stdin.flush()
        ev = self.drive(pid, "delegate %s slow" % pics["id"], lambda e: e["ev"] == "helper_start" or (e["ev"] == "result" and not e.get("helper")),
                        lambda p, e: stop(p, e) if e["ev"] == "helper_start" else close(p, e))
        done = [e for e in ev if e["ev"] == "helper_done"][0]
        self.assertEqual((done["error"], done["text"]), (True, "Interrupted by the user."))
        items = self.j("chat", pid, self.started(ev)["chat"])["items"]   # Antigravity's turn really stopped
        self.assertIn({"k": "note", "text": "Interrupted", "kind": "error", "by": pics["id"]}, items)
        time.sleep(0.5)
        self.assertEqual(self.procs_with(FAKE_AGY), [])


class AgyReviewFixes(AgyHelper):
    drive = test_crew.HandOff.drive
    procs_with = test_crew.HandOff.procs_with

    def stop_on(self, pid, text, when):
        def act(p, e):
            p.stdin.write(json.dumps({"op": "interrupt" if when(e) else "close"}) + "\n")
            p.stdin.flush()
        return self.drive(pid, text, lambda e: when(e) or (e["ev"] == "result" and not e.get("helper")), act)

    def test_stop_while_agy_asks(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        ev = self.stop_on(pid, "delegate %s run ls" % pics["id"], lambda e: e["ev"] == "ask")
        rid = [e for e in ev if e["ev"] == "ask"][0]["rid"]
        self.assertIn({"ev": "asked", "rid": rid, "allow": False, "cancelled": True, "helper": pics["id"]}, ev)
        self.assertEqual([e for e in ev if e["ev"] == "helper_done"][0]["text"], "Interrupted by the user.")

    def test_stop_ends_a_helper_that_wont_stop(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        t0 = time.time()
        ev = self.stop_on(pid, "delegate %s freeze" % pics["id"], lambda e: e["ev"] == "helper_start")
        self.assertEqual([e for e in ev if e["ev"] == "helper_done"][0]["text"], "Interrupted by the user.")
        self.assertLess(time.time() - t0, 30)
        time.sleep(0.5)
        self.assertEqual(self.procs_with(FAKE_AGY), [])

    def test_art_never_lands_outside_the_project(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        outside = os.path.join(self.tmp.name, "outside")
        os.makedirs(outside)
        os.symlink(outside, os.path.join(self.proj_dir, "art"))
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a cat" % pics["id"]})
        self.assertEqual(os.listdir(outside), [])
        self.assertTrue(any(e["ev"] == "note" and "outside the project" in e["text"] for e in ev if e.get("helper")))

    def test_plan_mode_saves_no_art(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": lead["id"],
                                                         "helpers": [pics["id"]], "perm": "plan"}))["project"]["id"]
        self.session(pid, "new", {"op": "send", "text": "delegate %s draw a cat" % pics["id"]})
        self.assertFalse(os.path.exists(os.path.join(self.proj_dir, "art")))

    def test_saved_note_is_info_and_lead_hears_where(self):
        lead, pics = self.add_logged_in("Work"), self.add_agy()
        pid = self.project(lead, [pics])
        ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a cat" % pics["id"]})
        note = [e for e in ev if e["ev"] == "note" and e.get("helper")][0]
        self.assertEqual(note["kind"], "info")
        said = [t for t in self.lead_texts(ev) if t.startswith("helper said:")][0]
        self.assertIn("Saved 1 image in art/", said)


class AgyPure(unittest.TestCase):
    def test_tool_names(self):
        img = {"sessionUpdate": "tool_call", "toolCallId": "c1", "name": "invoke_subagent", "kind": "other",
               "args": {"TypeName": "image-generator", "Prompt": "a red slime sprite"}, "status": "in_progress"}
        self.assertEqual(agy.map_update(img), [{"ev": "tool", "id": "c1", "name": "Image", "summary": "a red slime sprite"}])
        cmd = {"sessionUpdate": "tool_call", "toolCallId": "c2", "name": "run_command", "kind": "execute",
               "args": {"CommandLine": "ls -la"}, "status": "pending"}
        self.assertEqual(agy.map_update(cmd)[0]["name"], "Bash")
        done = dict(cmd, sessionUpdate="tool_call_update", status="completed", rawOutput={"output": "x", "exit_code": 0})
        self.assertEqual(agy.map_update(done), [{"ev": "tool_result", "id": "c2", "error": False, "out": "x"}])
        self.assertEqual(agy.map_update(dict(cmd, sessionUpdate="tool_call_update", status="in_progress")), [])
        self.assertEqual(agy.map_update({"sessionUpdate": "agent_message_chunk",
                                                 "content": {"type": "text", "text": "hi"}}), [{"ev": "delta", "text": "hi"}])

    def test_reply_picks_option(self):
        opts = [{"optionId": "allow", "kind": "allow_once"}, {"optionId": "always", "kind": "allow_always"},
                {"optionId": "deny", "kind": "reject_once"}]
        self.assertEqual(agy.reply_of(opts, True, False), "allow")
        self.assertEqual(agy.reply_of(opts, True, True), "always")
        self.assertEqual(agy.reply_of(opts[:1] + opts[2:], True, True), "allow")
        self.assertEqual(agy.reply_of(opts, False, True), "deny")

    def test_modes(self):
        self.assertEqual(agy.MODES["default"], "default")
        self.assertEqual(agy.MODES["acceptEdits"], "accept-edits")
        self.assertEqual(agy.MODES["plan"], "plan")
        self.assertEqual(agy.MODES["bypassPermissions"], "auto")

    def test_new_images(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            for n in ("a.jpg", "b.png", "c.txt"):
                open(os.path.join(d, n), "w").close()
            os.utime(os.path.join(d, "a.jpg"), (1, 1))
            self.assertEqual(agy.new_images(d, 10), [os.path.join(d, "b.png")])
            self.assertEqual(agy.new_images(os.path.join(d, "nope"), 0), [])


if __name__ == "__main__":
    unittest.main()
