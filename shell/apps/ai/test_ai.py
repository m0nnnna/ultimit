#!/usr/bin/python3 -I
"""Tests for ai.py (AI's helper) against fixtures/fake-claude: python3 -I apps/ai/test_ai.py"""
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = os.path.join(HERE, "fixtures", "fake-claude")


class ClaudeHelper(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        os.makedirs(self.home)
        self.proj_dir = os.path.join(self.tmp.name, "src", "game")
        os.makedirs(self.proj_dir)
        self.env = dict(os.environ, HOME=self.home, ULTIMIT_CLAUDE_HOME=os.path.join(self.tmp.name, "data"),
                        ULTIMIT_CLAUDE_BIN=FAKE, ULTIMIT_CLAUDE_FAKE_SYSINFO="## This PC\n- GPU: test",
                        ANTHROPIC_API_KEY="sk-leak", CLAUDE_CODE_OAUTH_TOKEN="leak", XDG_DATA_HOME="", XDG_STATE_HOME="")

    def tearDown(self):
        self.tmp.cleanup()

    def run_helper(self, *args, stdin=""):
        p = subprocess.run([sys.executable, "-I", os.path.join(HERE, "ai.py")] + list(args), input=stdin,
                           capture_output=True, text=True, env=self.env, timeout=60)
        self.assertEqual(p.stderr, "")
        return p.stdout

    def j(self, *args, stdin=""):
        return json.loads(self.run_helper(*args, stdin=stdin))

    def events(self, *args, stdin=""):
        return [json.loads(l) for l in self.run_helper(*args, stdin=stdin).splitlines() if l.strip()]

    def add_logged_in(self, name="Work"):
        acc = self.j("account-add", name)["account"]
        ev = self.events("login", acc["id"], stdin="good-code\n")
        self.assertTrue(ev[-1]["ok"], ev)
        return acc

    def session(self, pid, chat, *sends, answer=None, account=None):
        """Drive a chat like the window does: send each message once the previous turn has finished,
        answer permission asks with answer(ask) -> (allow, always), then close. Returns every event."""
        p = subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "ai.py"), "session", pid, chat] + ([account] if account else []),
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=self.env)
        ev, todo = [], list(sends)
        watchdog = threading.Timer(45, p.kill)       # a missing event fails the test instead of hanging it
        watchdog.start()

        def send(o):
            p.stdin.write(json.dumps(o) + "\n")
            p.stdin.flush()
        for line in p.stdout:
            e = json.loads(line)
            ev.append(e)
            if e["ev"] in ("started", "result", "crew") and "helper" not in e:   # a helper's own turn isn't the chat's
                if todo:
                    send(todo.pop(0))
                else:
                    send({"op": "close"})
            elif e["ev"] == "ask" and answer(e) is not None:     # None: leave it unanswered
                send(dict({"op": "permit", "rid": e["rid"]}, **answer(e)) if e.get("questions") else
                     dict(zip(("op", "rid", "allow", "always"), ("permit", e["rid"]) + tuple(answer(e)))))
        p.wait(timeout=30)
        watchdog.cancel()
        p.stdin.close()
        p.stdout.close()
        return ev

    # ---- accounts
    def test_recent_lists_chats_across_projects(self):
        os.makedirs(os.path.join(self.env["ULTIMIT_CLAUDE_HOME"], "chats", "system"))
        with open(os.path.join(self.env["ULTIMIT_CLAUDE_HOME"], "chats", "system", "a.json"), "w") as f:
            json.dump({"id": "a", "title": "Hi", "updated": 1}, f)
        chats = self.j("recent")["chats"]
        self.assertEqual([(c["project"], c["meta"]["id"]) for c in chats], [("system", "a")])

    def test_accounts_get_their_own_private_dirs(self):
        a = self.j("account-add", "Work stuff")["account"]
        b = self.j("account-add", "Work stuff")["account"]
        self.assertEqual((a["id"], b["id"]), ("work-stuff", "work-stuff-2"))
        self.assertNotEqual(a["dir"], b["dir"])
        self.assertEqual(os.stat(a["dir"]).st_mode & 0o777, 0o700)
        d = self.j("account-default")["account"]
        self.assertEqual(d["dir"], "")
        self.assertEqual(self.j("account-default")["account"]["id"], d["id"])   # only once
        self.assertEqual(len(self.j("state")["accounts"]), 3)

    def test_login_status_logout(self):
        acc = self.j("account-add", "Personal")["account"]
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])
        ev = self.events("login", acc["id"], stdin="wrong\n")
        self.assertIn({"ev": "url", "url": "https://claude.com/cai/oauth/authorize?code=true&state=x"}, ev)
        self.assertIn({"ev": "code"}, ev)
        self.assertFalse(ev[-1]["ok"])
        self.assertIn("invalid code", ev[-1]["err"])
        ev = self.events("login", acc["id"], stdin="good-code\n")
        self.assertTrue(ev[-1]["ok"])
        st = self.j("auth-status", acc["id"])
        self.assertTrue(st["loggedIn"])
        self.assertEqual(st["email"], "noc@example.com")
        # the login landed in the account's own directory, nowhere else
        self.assertTrue(os.path.exists(os.path.join(acc["dir"], ".credentials.json")))
        self.assertFalse(os.path.exists(os.path.join(self.home, ".claude", ".credentials.json")))
        self.assertTrue(self.j("logout", acc["id"])["ok"])
        self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])

    def test_remove_purges_only_own_dirs(self):
        acc = self.j("account-add", "Temp")["account"]
        d = self.j("account-default")["account"]
        os.makedirs(os.path.join(self.home, ".claude"))
        self.j("account-remove", d["id"], "purge")
        self.assertTrue(os.path.isdir(os.path.join(self.home, ".claude")))
        self.j("account-remove", acc["id"], "purge")
        self.assertFalse(os.path.exists(acc["dir"]))
        self.assertEqual(self.j("state")["accounts"], [])

    # ---- projects
    def test_projects(self):
        st = self.j("state")
        self.assertEqual([p["id"] for p in st["projects"]], ["system"])
        self.assertEqual(st["projects"][0]["dir"], self.home)
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "perm": "acceptEdits",
                                                      "notes": "Godot 4, C#"}))["project"]
        self.assertTrue(p["id"].startswith("game-"))
        self.assertFalse(self.j("project-save", stdin=json.dumps({"name": "X", "dir": "/nope/nowhere"}))["ok"])
        self.assertFalse(self.j("project-save", stdin=json.dumps({"name": "X", "dir": self.proj_dir, "perm": "yolo"}))["ok"])
        self.j("project-save", stdin=json.dumps({"id": "system", "notes": "three screens", "dir": "/etc"}))
        ps = self.j("state")["projects"]
        self.assertEqual(ps[0]["notes"], "three screens")
        self.assertEqual(ps[0]["dir"], self.home)     # the built-in one always works from home
        self.assertEqual(ps[1]["notes"], "Godot 4, C#")
        self.assertFalse(self.j("project-remove", "system")["ok"])
        self.assertTrue(self.j("project-remove", p["id"])["ok"])
        self.assertEqual(len(self.j("state")["projects"]), 1)

    # ---- chats
    def test_chat_isolated_account_and_history(self):
        acc = self.add_logged_in()
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        ev = self.session(p["id"], "new", {"op": "send", "text": "hello there", "sysinfo": True})
        kinds = [e["ev"] for e in ev]
        self.assertEqual(kinds[0], "started")
        self.assertIn("init", kinds)
        self.assertIn("status", kinds)
        self.assertIn("delta", kinds)
        text = [e for e in ev if e["ev"] == "text"][0]["text"]
        # the account's own config dir, no credential from the desktop's environment, the system summary
        # attached, and the project folder as the working directory
        self.assertEqual(text, "config=%s leaked=none sysinfo=True cwd=%s" % (acc["dir"], self.proj_dir))
        self.assertEqual("".join(e["text"] for e in ev if e["ev"] == "delta"), text)
        res = [e for e in ev if e["ev"] == "result"][0]
        self.assertFalse(res["error"])
        self.assertEqual(ev[-1]["ev"], "exit")
        chat = ev[0]["chat"]

        chats = self.j("chats", p["id"])["chats"]
        self.assertEqual(len(chats), 1)
        self.assertEqual(chats[0]["title"], "hello there")
        self.assertEqual(chats[0]["account"], acc["id"])
        sid = chats[0]["session"]
        self.assertTrue(sid)
        c = self.j("chat", p["id"], chat)
        self.assertEqual([i["k"] for i in c["items"]], ["user", "claude"])
        self.assertTrue(c["items"][0]["sysinfo"])
        self.assertEqual(c["items"][0]["text"], "hello there")    # the summary is not repeated in the history

        # carrying on resumes the same Claude Code session
        ev = self.session(p["id"], chat, {"op": "send", "text": "again"})
        self.assertEqual([e for e in ev if e["ev"] == "init"][0]["session"], sid)
        self.assertEqual(len(self.j("chat", p["id"], chat)["items"]), 4)
        self.assertTrue(self.j("chat-rename", p["id"], chat, "Renamed")["ok"])
        self.assertEqual(self.j("chats", p["id"])["chats"][0]["title"], "Renamed")
        self.assertTrue(self.j("chat-remove", p["id"], chat)["ok"])
        self.assertEqual(self.j("chats", p["id"])["chats"], [])

    def test_chat_with_images(self):
        acc = self.add_logged_in()
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        png = os.path.join(self.tmp.name, "shot.png")
        with open(png, "wb") as f:          # a 1x1 PNG
            f.write(bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000"
                                  "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"))
        img = self.j("add-image", png)
        self.assertTrue(img["ok"], img)
        self.assertEqual((img["w"], img["h"]), (1, 1))
        self.assertFalse(self.j("add-image", os.path.join(self.tmp.name, "notes.txt"))["ok"])
        # an image alone, then one with text; paths that aren't ours are left out
        ev = self.session(p["id"], "new", {"op": "send", "text": "", "images": [img["path"]]},
                          {"op": "send", "text": "what is this", "images": [img["path"], "/etc/passwd"]})
        texts = [e["text"] for e in ev if e["ev"] == "text"]
        self.assertTrue(texts[0].endswith("images=1"), texts)
        self.assertTrue(texts[1].endswith("images=1"), texts)
        chat = ev[0]["chat"]
        self.assertEqual(self.j("chats", p["id"])["chats"][0]["title"], "Image")
        users = [i for i in self.j("chat", p["id"], chat)["items"] if i["k"] == "user"]
        self.assertEqual([u.get("images") for u in users], [[os.path.realpath(img["path"])]] * 2)
        # removing the chat removes its images; files that aren't ours are never touched
        self.assertTrue(self.j("chat-remove", p["id"], chat)["ok"])
        self.assertFalse(os.path.exists(img["path"]))
        self.assertTrue(self.j("drop-image", png)["ok"])
        self.assertTrue(os.path.exists(png))

    def test_chat_moves_to_another_account(self):
        work, home = self.add_logged_in("Work"), self.add_logged_in("Home")
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": work["id"]}))["project"]
        ev = self.session(p["id"], "new", {"op": "send", "text": "hello"})
        chat = ev[0]["chat"]
        m = self.j("chat-account", p["id"], chat, home["id"])
        self.assertTrue(m["ok"], m)
        self.assertEqual(m["meta"]["account"], home["id"])
        # the same Claude Code session carries on, now in Home's config dir
        ev = self.session(p["id"], chat, {"op": "send", "text": "again"})
        self.assertEqual([e for e in ev if e["ev"] == "init"][0]["session"], m["meta"]["session"])
        self.assertEqual([e for e in ev if e["ev"] == "text"][0]["text"].split()[0], "config=" + home["dir"])
        self.assertFalse(self.j("chat-account", p["id"], chat, "nobody")["ok"])
        # a new chat can start on another account than the project's
        ev = self.session(p["id"], "new", {"op": "send", "text": "hi"}, account=home["id"])
        self.assertEqual(ev[0]["meta"]["account"], home["id"])

    def test_chat_moves_to_another_project(self):
        acc = self.add_logged_in()
        other = os.path.join(self.tmp.name, "other")
        os.makedirs(other)
        a = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        b = self.j("project-save", stdin=json.dumps({"name": "Site", "dir": other, "account": acc["id"]}))["project"]
        ev = self.session(a["id"], "new", {"op": "send", "text": "hello"})
        chat = ev[0]["chat"]
        m = self.j("chat-move", a["id"], chat, b["id"])
        self.assertTrue(m["ok"], m)
        self.assertEqual(self.j("chats", a["id"])["chats"], [])
        self.assertEqual([c["id"] for c in self.j("chats", b["id"])["chats"]], [chat])
        self.assertEqual(len(self.j("chat", b["id"], chat)["items"]), 2)
        # the same Claude Code session carries on, now from the other project's folder
        ev = self.session(b["id"], chat, {"op": "send", "text": "again"})
        self.assertEqual([e for e in ev if e["ev"] == "init"][0]["session"], m["meta"]["session"])
        self.assertTrue([e for e in ev if e["ev"] == "text"][0]["text"].endswith("cwd=" + other))
        self.assertFalse(self.j("chat-move", b["id"], chat, "nowhere")["ok"])
        self.assertFalse(self.j("chat-move", b["id"], "nochat", a["id"])["ok"])

    def test_auto_compact(self):
        acc = self.add_logged_in()
        with open(os.path.join(acc["dir"], ".claude.json"), "w") as f:
            json.dump({"autoCompactEnabled": False, "theme": "dark"}, f)
        self.env["DISABLE_AUTO_COMPACT"] = "1"
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        ev = self.session(p["id"], "new", {"op": "send", "text": "fill the context until it has to compact"})
        with open(os.path.join(acc["dir"], ".claude.json")) as f:
            self.assertEqual(json.load(f), {"autoCompactEnabled": True, "theme": "dark"})
        self.assertTrue([e for e in ev if e["ev"] == "text"][0]["text"].endswith("window=120000 autocompact=on"))
        self.assertIn("Compacting the conversation", [e.get("text") for e in ev if e["ev"] == "status"])
        done = [e for e in ev if e["ev"] == "compacted"]
        self.assertEqual(done[0]["pre"], 167000)
        notes = [i for i in self.j("chat", p["id"], ev[0]["chat"])["items"] if i["k"] == "note"]
        self.assertIn("167K tokens", notes[0]["text"])
        meta = self.j("chat", p["id"], ev[0]["chat"])["meta"]
        self.assertEqual(meta["compactions"], 1)          # the window warns that it's time for a new chat
        self.assertEqual(done[0]["compactions"], 1)
        self.assertEqual(meta["context"]["compactAt"], 120000)

    def test_scaling_subagents_and_effort(self):
        acc = self.add_logged_in()
        for model, effort, want in (("", "", "medium"), ("opus", "low", "low"), ("sonnet", "high", "high"), ("haiku", "", "medium")):
            p = self.j("project-save", stdin=json.dumps({"name": "M" + model, "dir": self.proj_dir, "account": acc["id"],
                                                          "model": model, "effort": effort}))["project"]
            ev = self.session(p["id"], "new", {"op": "send", "text": "may you use a subagent?"})
            self.assertTrue([e for e in ev if e["ev"] == "text"][0]["text"].endswith(
                "agents=expert,scout,worker effort=%s scaling=True model=%s" % (want, model or "sonnet")), model)
        self.assertFalse(self.j("project-save", stdin=json.dumps({"name": "X", "dir": self.proj_dir, "effort": "huge"}))["ok"])

    def test_usage(self):
        acc = self.add_logged_in()
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        self.assertEqual(self.j("usage")["accounts"], {})
        ev = self.session(p["id"], "new", {"op": "send", "text": "one"}, {"op": "send", "text": "two"})
        # the plan's limits as Claude Code reported them, for the account, after every turn
        us = [e for e in ev if e["ev"] == "usage"]
        self.assertEqual(len(us), 2)
        self.assertEqual(us[-1]["account"], acc["id"])
        self.assertAlmostEqual(us[-1]["windows"]["five_hour"]["used"], 0.2)
        self.assertEqual(us[-1]["windows"]["seven_day"]["resets"], 1792263600)
        saved = self.j("usage")["accounts"][acc["id"]]
        self.assertAlmostEqual(saved["windows"]["five_hour"]["used"], 0.2)
        # the chat's totals: running cost counted once, tokens per turn, context of the last turn
        res = [e for e in ev if e["ev"] == "result"]
        self.assertAlmostEqual(res[-1]["usage"]["cost"], 0.004)
        self.assertEqual(res[-1]["usage"]["output"], 60)
        self.assertEqual(res[-1]["usage"]["turns"], 2)
        self.assertEqual(res[-1]["context"], {"used": 2 + 2000 + 500 + 30, "window": 200000, "compactAt": 120000})
        meta = self.j("chat", p["id"], ev[0]["chat"])["meta"]
        self.assertEqual(meta["usage"]["turns"], 2)
        # a new Claude Code process (resuming the chat) starts its running total again
        ev = self.session(p["id"], ev[0]["chat"], {"op": "send", "text": "three"})
        self.assertAlmostEqual([e for e in ev if e["ev"] == "result"][-1]["usage"]["cost"], 0.006)
        self.assertTrue(self.j("account-remove", acc["id"])["ok"])
        self.assertEqual(self.j("usage")["accounts"], {})

    def test_permission_ask_allow_and_deny(self):
        acc = self.add_logged_in()
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        for allow, want in ((True, "Wrote it."), (False, "Not written.")):
            ev = self.session(p["id"], "new", {"op": "send", "text": "please write a file"},
                              answer=lambda a, allow=allow: (allow, True))
            ask = [e for e in ev if e["ev"] == "ask"][0]
            self.assertEqual((ask["tool"], ask["summary"], ask["always"]), ("Write", "/tmp/x/hello.txt", True))
            tool = [e for e in ev if e["ev"] == "tool"][0]
            self.assertEqual(tool["name"], "Write")
            tr = [e for e in ev if e["ev"] == "tool_result"][0]
            self.assertEqual(tr["error"], not allow)
            self.assertEqual([e for e in ev if e["ev"] == "text"][0]["text"], want)
            items = self.j("chat", p["id"], ev[0]["chat"])["items"]
            t = [i for i in items if i["k"] == "tool"][0]
            self.assertEqual(t["status"], "ok" if allow else "error")
            self.assertTrue(any(i["k"] == "note" and i["kind"] == "perm" for i in items))

    def test_ask_user_question(self):
        acc = self.add_logged_in()
        p = self.j("project-save", stdin=json.dumps({"name": "Game", "dir": self.proj_dir, "account": acc["id"]}))["project"]
        picks = {"Which colour?": "Blue", "Which sides?": "Left, Right"}
        ev = self.session(p["id"], "new", {"op": "send", "text": "ask me a question"},
                          answer=lambda a: {"allow": True, "always": False, "answers": picks})
        ask = [e for e in ev if e["ev"] == "ask"][0]
        self.assertEqual([q["question"] for q in ask["questions"]], ["Which colour?", "Which sides?"])
        self.assertEqual(([o["label"] for o in ask["questions"][0]["options"]], ask["questions"][1]["multi"]),
                         (["Red", "Blue"], True))
        self.assertEqual([e for e in ev if e["ev"] == "text"][0]["text"], "answers=" + json.dumps(picks, sort_keys=True))
        items = self.j("chat", p["id"], ev[0]["chat"])["items"]
        self.assertTrue(any(i["k"] == "note" and i["text"] == "Answered: Blue; Left, Right" for i in items))

    def test_not_logged_in_and_no_cli(self):
        acc = self.j("account-add", "Empty")["account"]
        self.j("project-save", stdin=json.dumps({"id": "system", "account": acc["id"]}))
        ev = self.session("system", "new", {"op": "send", "text": "hi"})
        res = [e for e in ev if e["ev"] == "result"][0]
        self.assertTrue(res["error"])
        self.assertIn("Not logged in", res["text"])
        self.env["ULTIMIT_CLAUDE_BIN"] = os.path.join(self.tmp.name, "missing")
        self.assertEqual(self.j("cli")["path"], "")
        ev = self.session("system", "new", {"op": "send", "text": "hi"})
        self.assertEqual(ev, [{"ev": "exit", "code": -1, "err": "Claude Code is not installed"}])

    def test_bad_ids_rejected(self):
        self.assertFalse(self.j("chat", "../../etc", "passwd")["ok"])
        self.assertEqual(self.events("session", "nope", "new"), [{"ev": "exit", "code": -1, "err": "No such project"}])

    def test_cli_version(self):
        c = self.j("cli")
        self.assertEqual((c["ok"], c["path"], c["version"]), (True, FAKE, "9.9.9"))

    def test_migrates_old_data_dir_once(self):
        sys.path.insert(0, HERE)
        import ai
        old, new = os.path.join(self.tmp.name, "xdg", "ultimit", "claude"), os.path.join(self.tmp.name, "xdg", "ultimit", "ai")
        os.makedirs(os.path.join(old, "accounts", "work"))
        with open(os.path.join(old, "accounts.json"), "w") as f:
            json.dump({"accounts": [{"id": "work", "name": "Work", "dir": os.path.join(old, "accounts", "work")},
                                    {"id": "default", "name": "Mine", "dir": ""}]}, f)
        self.assertTrue(ai.migrate_data_dir(old, new))
        self.assertTrue(os.path.islink(old))
        self.assertEqual(os.path.realpath(old), os.path.realpath(new))
        with open(os.path.join(new, "accounts.json")) as f:
            acc = json.load(f)["accounts"]
        self.assertEqual([a["dir"] for a in acc], [os.path.join(new, "accounts", "work"), ""])
        self.assertTrue(os.path.isdir(os.path.join(new, "accounts", "work")))
        self.assertFalse(ai.migrate_data_dir(old, new))          # again: nothing to do
        with open(os.path.join(new, "accounts.json")) as f:
            self.assertEqual(json.load(f)["accounts"], acc)

    def test_default_data_dir_moves_to_ai(self):
        env = dict(self.env, XDG_DATA_HOME=os.path.join(self.tmp.name, "xdg"))
        del env["ULTIMIT_CLAUDE_HOME"]
        old = os.path.join(self.tmp.name, "xdg", "ultimit", "claude")
        os.makedirs(old)
        with open(os.path.join(old, "accounts.json"), "w") as f:
            json.dump({"accounts": [{"id": "work", "name": "Work", "dir": os.path.join(old, "accounts", "work")}]}, f)
        p = subprocess.run([sys.executable, "-I", os.path.join(HERE, "ai.py"), "state"], capture_output=True, text=True, env=env)
        st = json.loads(p.stdout)
        self.assertEqual(st["dataDir"], os.path.join(self.tmp.name, "xdg", "ultimit", "ai"))
        self.assertEqual(st["accounts"][0]["dir"], os.path.join(st["dataDir"], "accounts", "work"))

    def test_dirs(self):
        os.makedirs(os.path.join(self.home, "src", "b"))
        os.makedirs(os.path.join(self.home, ".config"))
        os.makedirs(os.path.join(self.home, "Apps"))
        open(os.path.join(self.home, "notes.txt"), "w").close()
        os.symlink(os.path.join(self.home, "src"), os.path.join(self.home, "code"))
        o = self.j("dirs", "~")
        self.assertEqual(o["dir"], os.path.realpath(self.home))
        self.assertEqual([d["n"] for d in o["dirs"]], ["Apps", "code", ".config", "src"])
        self.assertTrue(o["dirs"][2]["h"])
        self.assertEqual(self.j("dirs", "/")["parent"], "")
        self.assertFalse(self.j("dirs", os.path.join(self.home, "nope"))["ok"])

    def test_local_model_account(self):
        acc = self.j("account-add", "Local", "local")["account"]
        self.assertFalse(acc["tools"])
        self.assertTrue(self.j("account-local", acc["id"], "http://127.0.0.1:1", "tiny", "1")["ok"])
        st = self.j("auth-status", acc["id"])            # nothing listens there
        self.assertFalse(st["ok"] and st.get("loggedIn"), st)
        ev = self.session("system", "new", {"op": "send", "text": "hi"}, account=acc["id"])
        r = [e for e in ev if e["ev"] == "result"][0]
        self.assertFalse(r["error"], r)
        self.assertIsNone(r["cost"])                     # free, whatever the CLI guesses
        self.assertEqual(r["context"]["window"], 32768)


if __name__ == "__main__":
    unittest.main()
