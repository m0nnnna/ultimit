# AI: Claude + Codex in one chat — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** CLAUDE becomes AI: Codex accounts beside Claude accounts, and a chat with one lead that hands
parts of the work to helper accounts (Claude or Codex), one at a time, each edit still approved by the user.

**Architecture:** `claude.py session` (the process that owns the window's stdio) stays the chat. It
starts the lead CLI with an MCP server (`crew.py`) that gives the lead `ask_helper`/`list_helpers`
tools; crew.py calls back into the session over a 0600 Unix socket. The session runs each helper as a
child `claude.py helper …` process (the same Session code in helper mode), relays its events to the
window tagged with the helper, and routes the window's permits back. Codex runs through
`codex app-server`, as a `CodexSession` that emits the same events as today's `Session`.

**Tech Stack:** Python 3 stdlib only (scripts run with `python3 -I`), QML/Quickshell, Claude Code CLI,
OpenAI Codex CLI (`codex app-server`), MCP over stdio (JSON-RPC 2.0, one message per line).

**Spec:** `docs/superpowers/specs/2026-12-21-ai-multi-account-design.md` (including its Antigravity addendum)

## Global Constraints

- Stdlib only. Every script runs as `python3 -I`, which (3.11+) does **not** put the script's folder on
  `sys.path`: a script that imports a sibling does `sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))` first.
- The app never stores or reads a credential. Logins stay in each CLI's own dir (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`).
- Every run drops `ANTHROPIC_*`, `CLAUDE_*`, `CLAUDECODE`, `OPENAI_*`, `CODEX_*` from the environment
  (then sets the account's own `CLAUDE_CONFIG_DIR` / `CODEX_HOME`).
- Only one helper works at a time per chat; the lead waits while it does.
- Every helper file edit and command goes through the window's Allow/Deny prompt unless the project's
  permission mode says otherwise, exactly as for the lead.
- Old data keeps working: an account without `provider` is `"claude"`; a chat meta's `account` is the lead.
- User-visible name is "AI" after Task 8; "CLAUDE" until then.
- Default "Good at": Codex `visual design, art, UI look and styling, images`; Claude
  `architecture, systems code, debugging, long multi-file changes`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **A helper that can't run** (not signed in, CLI missing, account deleted) → `ask_helper` returns a
   plain error to the lead within seconds and the chat shows a note; nothing hangs. (Task 5 test)
2. **The lead calls `ask_helper` twice in parallel** → the second waits for the first; never two
   helpers busy at once. (Task 5 test)
3. **The window closes while a helper runs** → the helper's process and its CLI are gone afterwards. (Task 5 test)
4. **Data from today's app** (accounts.json without `provider`, chat metas without `helpers`, the old
   data dir) → loads unchanged; the dir migration run twice is a no-op. (Tasks 1, 4, 8 tests)
5. **A Codex approval the window never answers before the turn ends / is cancelled** → the ask
   disappears from the window (`asked` with `cancelled`), as for Claude. (Task 3 test)

## Deliberate departures from the spec (call out to the user)

- **One `ask_helper(helper, task)` tool plus `list_helpers`**, not one `ask_<slug>` tool per helper:
  both CLIs fix their tool list when they start, so per-helper tools couldn't follow helpers added or
  removed mid-chat. `list_helpers` and the system prompt name each helper and what it's good at.
- **The chat meta keeps the key `account` for the lead** (no rename to `lead`), so no chat migration is needed.

## Files

- Modify `shell/apps/claude/claude.py` — providers, Codex accounts/login/install, `CodexSession`,
  crew (socket, helper processes, queue), helper mode, system prompt, data-dir migration (Task 8).
- Create `shell/apps/claude/codex.py` — Codex pure functions (no imports from claude.py): args,
  event mapping, approvals, usage mapping, login-line parsing.
- Create `shell/apps/claude/crew.py` — the MCP stdio server the lead talks to.
- Create `shell/apps/claude/fixtures/fake-codex` — stands in for `codex`, like fake-claude.
- Modify `shell/apps/claude/fixtures/fake-claude` — can call an MCP tool (for crew tests).
- Create `shell/apps/claude/test_codex.py`, `shell/apps/claude/test_crew.py` — reuse `ClaudeHelper` from test_claude.py.
- Modify QML: `Claude.qml`, `ChatSession.qml`, `ChatItem.qml`, `ClaudeWindow.qml`, `AccountsPanel.qml`, `UsageMeters.qml`.
- Task 8 renames: `shell/apps/claude` → `shell/apps/ai`, `claude.py` → `ai.py`, `claude-shell.qml` →
  `ai-shell.qml`, `bin/ultimit-claude` → `bin/ultimit-ai` (+ wrapper), and every caller.

Tests run from `shell/`: `python3 -I apps/claude/test_claude.py` (and the new files the same way).

---

### Task 1: Accounts know their provider; Codex accounts sign in

**Files:**
- Modify: `shell/apps/claude/claude.py`
- Create: `shell/apps/claude/codex.py`, `shell/apps/claude/fixtures/fake-codex`, `shell/apps/claude/test_codex.py`

**Interfaces:**
- Produces (claude.py):
  - `provider(a: dict|None) -> str` — `a.get("provider") or "claude"`.
  - `find_codex() -> str|None` — `$ULTIMIT_CODEX_BIN`, else `codex` on PATH, else `~/.local/bin/codex`.
  - `account_env(a)` — drops the prefixes in Global Constraints; sets `CODEX_HOME` for codex accounts with a dir.
  - `account_dir(a)` — `~/.codex` for a codex account with dir "".
  - `good_at(a) -> str` — the account's `goodAt` or its provider's default.
  - Commands: `account-add <name> [codex]`, `account-default [codex]` (adds "My Codex" = `~/.codex`),
    `account-goodat <id> <text>` → `{ok}`; `auth-status`, `login`, `logout` dispatch on provider.
    `state` accounts each carry `provider` and `goodAt`.
- Produces (codex.py): `parse_login_line(line: str) -> dict|None` — `{"ev":"url","url":…}` for an
  `https://` URL, `{"ev":"code","code":…}` for a device code (`[A-Z0-9]{4}-[A-Z0-9]{4,5}`), else None.
- fake-codex: `--version` → `codex-cli 9.9.9`; `login --device-auth` prints
  `https://auth.openai.com/codex/device` and `Enter this code: ABCD-1234`, reads one stdin line, succeeds
  on `approved` (writes `$CODEX_HOME/auth.json`); `login status` exit 0 + `Logged in using ChatGPT` when
  auth.json exists, else exit 1 + `Not logged in`; `logout` removes it.

- [ ] **Step 1: Write the failing tests** in `test_codex.py` (`sys.path.insert(0, HERE)`, `from test_claude import ClaudeHelper`; setUp adds `ULTIMIT_CODEX_BIN=fixtures/fake-codex`, `OPENAI_API_KEY="sk-leak"`, `CODEX_HOME="/leak"` to `self.env`):

```python
def test_codex_account_login_status_logout(self):
    acc = self.j("account-add", "Art", "codex")["account"]
    self.assertEqual(acc["provider"], "codex")
    self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])
    ev = self.events("login", acc["id"], stdin="approved\n")
    self.assertIn({"ev": "url", "url": "https://auth.openai.com/codex/device"}, ev)
    self.assertIn({"ev": "code", "code": "ABCD-1234"}, ev)
    self.assertTrue(ev[-1]["ok"])
    self.assertTrue(os.path.exists(os.path.join(acc["dir"], "auth.json")))   # its own CODEX_HOME, not /leak
    self.assertTrue(self.j("auth-status", acc["id"])["loggedIn"])
    self.assertTrue(self.j("logout", acc["id"])["ok"])
    self.assertFalse(self.j("auth-status", acc["id"])["loggedIn"])

def test_old_accounts_are_claude_and_goodat_defaults(self):
    c = self.add_logged_in("Work")
    x = self.j("account-add", "Art", "codex")["account"]
    st = {a["id"]: a for a in self.j("state")["accounts"]}
    self.assertEqual(st[c["id"]]["provider"], "claude")
    self.assertEqual(st[x["id"]]["goodAt"], "visual design, art, UI look and styling, images")
    self.j("account-goodat", x["id"], "pixel art")
    self.assertEqual({a["id"]: a for a in self.j("state")["accounts"]}[x["id"]]["goodAt"], "pixel art")

def test_my_codex_uses_home_codex(self):
    a = self.j("account-default", "codex")["account"]
    self.assertEqual((a["provider"], a["dir"], a["name"]), ("codex", "", "My Codex"))
```

Also add to the test class `add_codex(self, name) -> dict` (account-add codex + login with stdin `approved\n`, asserting ok), used by later tasks.

Plus a pure test class in the same file: `codex.parse_login_line("Open https://x.y/z now")` → url; `"Enter this code: ABCD-1234"` → code; `"hello"` → None.

- [ ] **Step 2: Run** `python3 -I apps/claude/test_codex.py` — Expected: FAIL (unknown provider arg / no `provider` key).
- [ ] **Step 3: Implement** the Interfaces above. Codex login runs `codex login --device-auth` (browser hand-back can't work from the app's process), relays lines through `parse_login_line`, forwards a stdin line to it, and ends with `{ev:"done", ok}` like `cmd_login`. Existing `account-default` with no arg is unchanged.
- [ ] **Step 4: Run** `test_codex.py` and `test_claude.py` — Expected: all PASS.
- [ ] **Step 5: Commit** `AI: Codex accounts (provider, login, Good at)`.

### Task 2: Find, install and update Codex

**Files:** Modify `claude.py`, `test_codex.py`

**Interfaces:**
- `cli` → existing fields plus `codex: {path, version}` (`path: ""` when missing).
- `install codex` → JSON lines like `install`, running `CODEX_INSTALL_CMD`: download
  `https://github.com/openai/codex/releases/latest/download/codex-<arch>-unknown-linux-musl.tar.gz`
  (`<arch>` = `x86_64` or `aarch64` from `uname -m`), unpack into a temp dir, move the binary to `~/.local/bin/codex` (0755).
- `CODEX_MIN = "<version installed at build time>"`: the version the Task 3 adapter was written against.

- [ ] **Step 1: Write the failing tests:** `test_cli_reports_codex` (`self.j("cli")["codex"]["version"] == "9.9.9"`), and with `ULTIMIT_CODEX_BIN` pointed at a missing path, `["codex"]["path"] == ""`. `test_install_codex_cmd` sets `ULTIMIT_CODEX_INSTALL_CMD="echo installed"` and checks the last event is `{ev:"done", ok:true}`.
- [ ] **Step 2: Run** — Expected: FAIL.
- [ ] **Step 3: Implement.** `ULTIMIT_CODEX_INSTALL_CMD` overrides the command (tests only). Updates: `maybe_update` gains a codex branch that re-runs the install command at most once a day when `codex --version` is older than the latest release tag (skip silently offline).
- [ ] **Step 4: Run** both test files — PASS.
- [ ] **Step 5: Install Codex on this PC** with `python3 -I apps/claude/claude.py install codex`; record `codex --version` into `CODEX_MIN`. Commit `AI: find, install and update Codex`.

### Task 3: A chat can run on a Codex account (`CodexSession`)

**Files:** Modify `claude.py`, `codex.py`, `fixtures/fake-codex`, `test_codex.py`

**Interfaces:**
- Produces: `class CodexSession(Session)` in claude.py, same constructor, same window ops
  (`send`, `permit`, `interrupt`, `close`) and the same out-events (`started, init, delta, text, tool,
  tool_result, ask, asked, result, usage, limit, note, exit`). `Session(...)` construction goes through
  `make_session(pid, cid, aid="", helper=False) -> Session` which returns a `CodexSession` when the
  chat's account is codex. `meta["session"]` holds the Codex thread id.
- Produces (codex.py):
  - `app_server_args(bin: str, perm: str, mcp: dict|None) -> list` — `[bin, "app-server"]` plus `-c` overrides for the MCP server (`mcp_servers.ai.command`, `.args`, `.env`).
  - `PERM = {"default": ("untrusted","workspace-write"), "acceptEdits": ("on-request","workspace-write"), "plan": ("on-request","read-only"), "auto": ("on-request","workspace-write"), "bypassPermissions": ("never","danger-full-access")}` → (approvalPolicy, sandbox) sent on thread start.
  - `map_notification(msg: dict) -> list[dict]` — app-server notification → our events.
  - `ask_of(req: dict) -> dict` — approval request → `{ev:"ask", rid, tool:"Bash"|"Edit", title, summary, detail, reason, always:true, questions:[]}`.
  - `reply_of(allow: bool, always: bool) -> str` — `"accept"`, `"acceptForSession"` or `"decline"`.
  - `usage_of(rate_limits: dict) -> dict` — `{windows, status, overage, t}`: each of `primary`/`secondary` → key `five_hour` if `windowDurationMins == 300`, `seven_day` if `10080`, else `"w%dm" % mins`; `used = usedPercent / 100`, `resets = resetsAt`.

- [ ] **Step 1: Record the protocol.** Run `codex app-server generate-json-schema --out /tmp/claude-…/scratchpad/codex-schema` (or the installed version's equivalent; `codex app-server --help`). Write the method names actually used into the fake-codex docstring. Expected names (v2): requests `initialize`, `thread/start`, `thread/resume`, `turn/start`, `turn/interrupt`; notifications `item/started`, `item/completed`, `item/agentMessage/delta`, `turn/completed`, `account/rateLimits/updated`; server requests `item/commandExecution/requestApproval`, `item/fileChange/requestApproval`. **If the schema differs, use the schema's names here and in Steps 2–3.**
- [ ] **Step 2: Extend fake-codex** with `app-server`: JSON-RPC over stdio speaking those names. A turn whose text contains `write` sends a fileChange approval request and reports the decision in its agent message; any other text answers `codex <CODEX_HOME> leak=<bool>` (leak = any OPENAI_/CODEX_ var other than CODEX_HOME is set). Every turn emits one `account/rateLimits/updated` with primary `{usedPercent: 40, windowDurationMins: 300, resetsAt: 1900000000}`. `thread/resume` of an unknown id errors.
- [ ] **Step 3: Write the failing tests:**

```python
def test_codex_chat_isolated_and_resumes(self):
    acc = self.add_codex("Art")                       # helper: account-add codex + login approved
    pid = self.j("project-save", stdin=json.dumps({"name": "G", "dir": self.proj_dir, "account": acc["id"]}))["project"]["id"]
    ev = self.session(pid, "new", {"op": "send", "text": "hi"})
    self.assertIn("codex " + acc["dir"] + " leak=False", [e["text"] for e in ev if e["ev"] == "text"][0])
    chat = [e for e in ev if e["ev"] == "started"][0]["chat"]
    self.assertEqual(self.j("usage")["accounts"][acc["id"]]["windows"]["five_hour"]["used"], 0.4)
    ev2 = self.session(pid, chat, {"op": "send", "text": "again"})
    self.assertEqual([e for e in ev2 if e["ev"] == "result"][0]["error"], False)

def test_codex_approval_allow_and_deny(self):
    # answer=lambda e: (True, False) → text contains "accept"; (False, False) → "decline"

def test_codex_cancelled_approval(self):
    # fake-codex variant: text "write-cancel" sends the approval then completes the turn without waiting
    # → events contain {"ev":"asked","rid":<that rid>,"cancelled":True}
```

Plus pure tests for `usage_of`, `reply_of`, `PERM`, `ask_of` (fileChange → tool "Edit", commandExecution → "Bash", summary = the command / the file paths).
- [ ] **Step 4: Run** — Expected: FAIL.
- [ ] **Step 5: Implement `CodexSession`.** Reader thread reads JSON-RPC lines; responses match outstanding request ids; notifications go through `map_notification`; server approval requests go through `ask_of` and are kept in `self.asks` until `permit`, which answers `{decision: reply_of(...)}`. A `turn/completed` with approvals still open emits `asked` `cancelled` for each. Project `model`/`effort` are not passed; the account's Codex config picks them. Claude-only paths (`--agents`, auto-compact) are skipped. `chat-account` refuses a move between providers with `{ok:false, err:"A chat can only move between accounts of the same kind"}` (add that test too).
- [ ] **Step 6: Run** all test files — PASS. **Step 7: Commit** `AI: chats on Codex accounts (app-server)`.

### Task 4: A chat's crew (helpers) is stored

**Files:** Modify `claude.py`, `test_crew.py` (create)

**Interfaces:**
- Project JSON gains `helpers: [accountId]` (saved by `project-save`, default `[]`).
- Chat meta gains `helpers: [{"account": id, "session": ""}]`; a new chat copies the project's helpers.
  Missing → `[]`. The lead (`account`) is never also a helper (dropped if present).
- Session window op `{op:"crew", helpers:[ids]}` → replaces the chat's helpers (keeps the `session` of
  ones that stay; drops unknown ids), saves meta if the chat exists, emits `{ev:"crew", helpers:[{account,name,provider,goodAt}]}`.
  `started` also carries `crew` in that shape.

- [ ] **Step 1: Failing tests** in `test_crew.py` (class `Crew(ClaudeHelper)`, `FAKE_CODEX` env as in test_codex; helper `project(self, lead, helpers=()) -> str` saves a project in `self.proj_dir` and returns its id): `test_new_chat_takes_project_helpers` (started.crew lists the project's helper, not the lead); `test_crew_op_changes_and_persists` (send crew with [x, "nope", lead] → crew == [x]; reopen chat → still [x]); `test_old_chat_meta_has_no_helpers` (write a meta file without `helpers` by hand, open it → crew == []).
- [ ] **Step 2: Run** — FAIL. **Step 3: Implement.** **Step 4: Run** all — PASS. **Step 5: Commit** `AI: chats keep a crew of helpers`.

### Task 5: The lead hands work to a helper

**Files:** Create `crew.py`; modify `claude.py`, `fixtures/fake-claude`, `fixtures/fake-codex`, `test_crew.py`

**Interfaces:**
- `crew.py <socket-path>`, env `AI_CREW_TOKEN`. MCP over stdio: `initialize` (echo the client's
  `protocolVersion`, `capabilities: {tools: {}}`, `serverInfo: {name: "ai", version: "1"}`), `ping`,
  `tools/list`, `tools/call`. Tools:
  - `list_helpers` `{}` → text: one line per helper `"<id>: <name> (<Claude|Codex>) — good at: <goodAt>"`, or `"No helpers in this chat."`.
  - `ask_helper` `{helper: string, task: string}` → the helper's final answer (`isError` on failure).
    Description: `"Hand one self-contained part of the work to a helper (see list_helpers). It can read and edit the project folder but cannot see this chat. Waits for it and returns its final answer."`
- Socket protocol (JSON lines, one request per connection): `{"token", "op": "list"|"ask", "helper", "task"}` →
  `{"ok": true, "text"}` or `{"ok": false, "err"}`. Socket path `$XDG_RUNTIME_DIR/ultimit-ai-<chat>-<hex8>.sock`
  (fallback `<data>/run/`), mode 0600, removed on close; wrong token → `{"ok":false,"err":"denied"}`.
- Session (lead mode) starts the lead with the crew MCP server: Claude via `--mcp-config <json>` +
  `--allowedTools mcp__ai`; Codex via `codex.app_server_args(..., mcp=…)`. Helper mode never gets it (no nesting).
- `claude.py helper <project> <chat> <account>`: a Session/CodexSession in helper mode — resumes
  `meta.helpers[account].session`, never writes the chat meta, records its items with `"by": account`,
  and its `result` event carries `session`. Same stdin ops as `session`.
- `Session.ask_helper(aid: str, task: str) -> (ok: bool, text: str)` — under `self.crew_lock`
  (one at a time): start or reuse that helper's child process, record `{k:"helper", by, name, task}`,
  emit `{ev:"helper_start", helper, name, task}`, send the task, relay every child event to the window
  as the same event plus `"helper": aid` (asks: remember `rid → aid`; window `permit` for that rid goes
  to the child), on the child's `result` store its `session` in meta, record and emit
  `{ev:"helper_done", helper, text, error}`; return the child's last `text` clipped to 8000 chars
  (`"\n[…clipped]"` appended). A child `exit` → `(False, "<name> stopped: <err>")`.
- Window `interrupt` while a helper runs → interrupt the child only; the call returns `(False, "Interrupted by the user.")`.
- Closing the chat closes every helper child (`close`, then terminate after 5 s).
- fake-claude: a prompt `delegate <helper-id> <task…>` (or `delegate-twice …`, two calls at once in two
  threads) reads `--mcp-config`, starts that server, does initialize/tools.call `ask_helper`, and answers
  `"helper said: <text>"`. fake-codex: same keyword when started with the `mcp_servers.ai` overrides.

- [ ] **Step 1: Failing tests** in `test_crew.py`:

```python
def test_claude_lead_asks_codex_helper(self):
    lead, art = self.add_logged_in("Work"), self.add_codex("Art")
    pid = self.project(lead, helpers=[art["id"]])
    ev = self.session(pid, "new", {"op": "send", "text": "delegate %s draw a button" % art["id"]})
    hs = [e for e in ev if e.get("helper") == art["id"]]
    self.assertEqual(hs[0]["ev"], "helper_start")
    self.assertTrue(any(e["ev"] == "text" for e in hs))
    self.assertTrue(any("helper said: codex " + art["dir"] in e["text"] for e in ev if e["ev"] == "text" and "helper" not in e))
    chat = self.j("chat", pid, [e for e in ev if e["ev"] == "started"][0]["chat"])
    self.assertTrue(chat["meta"]["helpers"][0]["session"])
    self.assertTrue(any(i.get("by") == art["id"] for i in chat["items"]))

def test_helper_permission_goes_to_window(self):
    # delegate <id> write x → an ask with helper==id; answer deny → helper's text says declined

def test_codex_lead_asks_claude_helper(self): ...

def test_two_calls_run_one_after_another(self):
    # delegate-twice: helper_start/helper_done strictly alternate (start, done, start, done)

def test_helper_not_signed_in(self):
    # Codex helper without login → helper_done error True, lead's text contains "helper said:" with the error, run ends < 30 s

def test_unknown_helper(self):
    # delegate nope … → lead gets "No helper 'nope' in this chat."

def test_close_mid_helper_leaves_no_process(self):
    # fake helper turn "slow" sleeps 30 s; close the chat after helper_start;
    # afterwards no process has the chat id in its command line (scan /proc/*/cmdline)

def test_crew_socket_is_private_and_needs_token(self):
    # while a chat runs: socket mode 0o600; connecting with a wrong token → {"ok": false, "err": "denied"}
```
- [ ] **Step 2: Run** — FAIL. **Step 3: Implement** crew.py, then the session side, then the fixtures. **Step 4: Run** all — PASS. **Step 5: Commit** `AI: the lead hands work to helpers`.

### Task 6: The lead is told who its helpers are

**Files:** Modify `claude.py`, `test_crew.py`

**Interfaces:** `system_prompt(proj, crew: list[dict]) -> str`. When `crew` is non-empty, append exactly:

```
You are the lead in this chat, with helpers you can hand work to (tools list_helpers and ask_helper):
{one line per helper: "- <id>: <name> (<Claude|Codex>), good at: <goodAt>"}
Hand a part of the work to a helper when that part is what the helper is better at, not to save your own usage. When the person names a helper ("have Codex do the design"), use that helper. Helpers cannot see this chat: give each task the goal, the files involved and what done looks like. One helper at a time. Check a helper's result before you tell the person the work is done.
```

For Codex leads the same text goes in as the thread's developer instructions. A crew change mid-chat
prefixes the next user message with `[Helpers now: <comma-separated "id (name)"> — see list_helpers]`.

- [ ] **Step 1: Failing tests:** fake-claude/fake-codex echo back whether their system prompt contains `"You are the lead in this chat"` (prompt `prompt?`); with helpers → True, without → False; after `{op:crew}` the next turn's text starts with `[Helpers now:`.
- [ ] **Step 2–4:** Run (FAIL), implement, run all (PASS). **Step 5: Commit** `AI: lead's prompt names its helpers`.

### Task 7: The window shows the crew and the helpers' work

**Files:** Modify `Claude.qml`, `ChatSession.qml`, `ChatItem.qml`, `ClaudeWindow.qml`, `AccountsPanel.qml`, `UsageMeters.qml`

**Interfaces:**
- `ChatSession`: `property var crew: []` from `started`/`crew`; `function setCrew(ids)` writes `{op:"crew", helpers: ids}`.
  `helper_start` adds item `{k:"helper", by, name, task, status:"run", open:true, items:[]}`; events with
  `helper` set go into that item's `items` (same handling as today's top level); `helper_done` sets
  `status` ("done"/"error"), `text`, `open:false`. Loading a chat folds items with `by` into the
  preceding `k:"helper"` item.
- `ask` items show `"<account name> asks"` (name from `Claude.accounts`, by `o.helper` or the lead).
- `UsageMeters` shows any window key it gets (`five_hour`, `seven_day`, `w<N>m`), and "—" for an account with no report yet.
- Accounts panel: "Add account" asks Claude or Codex; Codex login shows the URL and the code (no paste
  box); each account shows an editable "Good at" field (`account-goodat`); "Install Codex" when `cli.codex.path` is "".
- Header: lead chip + helper chips (each with its UsageMeters) + "Add helper" menu (logged-in accounts
  other than the lead); a chip's × removes it. Project panel gets the same picker for default helpers.
- Changing the lead of an existing chat only lists accounts of the lead's provider when it is Claude (the existing chat-account copy); for a Codex lead the menu says "Start a new chat to change the lead".

- [ ] **Step 1:** Build the shell (`qs -p shell/claude-shell.qml` starts with no QML errors in its log).
- [ ] **Step 2: Check in the running app** (use the run skill): add a Codex account and sign in; set its Good at; make a chat with a Claude lead and the Codex helper; ask "have Codex restyle the clock in shell/Theme.qml"; see the helper block live, its Allow/Deny prompt naming the Codex account, the block collapsing with the answer; reopen the chat and see the same. Screenshot each.
- [ ] **Step 3: Commit** `AI: window shows the crew and helper work`.

### Task 8: Rename to AI, with migration

**Files:** `git mv shell/apps/claude shell/apps/ai`, `claude.py` → `ai.py`, `test_claude.py` → `test_ai.py`
(update imports in test_codex/test_crew), `shell/claude-shell.qml` → `shell/ai-shell.qml`,
`shell/bin/ultimit-claude` → `shell/bin/ultimit-ai`; modify `Icons.qml`, `theme/icons/make-templates.py`,
`apps/settings/AboutPage.qml`, `apps/tasks/test_tasks.py`, `scripts/setup-autologin.sh`,
`session/claude-autostart.desktop` (→ `ai-autostart.desktop`), the app's `.desktop`, tray/mini button
callers (`grep -rn "ultimit-claude\|claude-shell\|ipc call claude\|apps/claude" shell scripts session distro`).

**Interfaces:**
- Data dir: `ULTIMIT_AI_HOME`, else `ULTIMIT_CLAUDE_HOME`, else `$XDG_DATA_HOME/ultimit/ai`.
- `migrate_data_dir(old: str, new: str) -> bool` in ai.py, run at the start of `main`: when `new` doesn't
  exist and `old` is a real dir, `os.rename(old, new)`, symlink `old → new`, and rewrite each account
  `dir` that starts with `old + "/"` to start with `new + "/"`. Returns whether it moved. Second call: False, nothing changes.
- IPC: `ai-shell.qml` has `IpcHandler { target: "ai" }` and a second handler `target: "claude"` with the same functions (one release).
- `bin/ultimit-claude` becomes: `exec "$(dirname "$(readlink -f "$0")")/ultimit-ai" "$@"`.
- Visible strings: window title "AI", `"<chat> — AI"`, tray tooltip "AI"; `Icons.qml` matches both "AI"/"— AI" and the old "CLAUDE" titles.

- [ ] **Step 1: Failing tests** in `test_ai.py`: `test_migrates_old_data_dir_once` (make `<tmp>/data-old/accounts.json` with a dir under it; call `migrate_data_dir` via a `migrate <old> <new>` test command or import; check moved, symlink, rewritten dir; call again → False, same contents); `test_tasks.py` expectations updated for `ai-shell.qml` and still recognising `claude-shell.qml`.
- [ ] **Step 2: Run** — FAIL. **Step 3: Implement** the moves and edits. **Step 4: Run** every test file under `shell/apps` — PASS; `grep -rn "CLAUDE\b" shell --include=*.qml` shows only the compatibility matches.
- [ ] **Step 5: Check in the running app:** with a copy of the real `~/.local/share/ultimit/claude` (use `ULTIMIT_CLAUDE_HOME` pointing at a copy in the scratchpad, never the real one), start `ultimit-ai`; existing accounts are still signed in, projects and chats open; `ultimit-claude` and `qs … ipc call claude open` still open the window.
- [ ] **Step 6: Commit** `AI: rename CLAUDE to AI, migrating its data`.

### Task 9: Antigravity as an art helper

**Files:** Create `shell/apps/ai/antigravity.py` (pure functions), `shell/apps/ai/fixtures/fake-agy`,
`shell/apps/ai/test_antigravity.py`; modify `ai.py`, `AccountsPanel.qml`, `ProjectPanel.qml`, `ChatItem.qml`.

**Interfaces:**
- Provider `"antigravity"`: `account-add <name> antigravity`; `find_agy()` (`$ULTIMIT_AGY_BIN`, PATH,
  `~/.local/bin/agy`); `auth-status` runs a 1-turn `agy -p "ok" --output-format json --print-timeout 30s`
  and reports `loggedIn: false` on "authentication required"; `login <id>` returns
  `{ev:"done", ok:false, terminal:true}` (the window opens a terminal running `agy`).
- Any attempt to make an antigravity account a lead (project `account`, `session … <account>`) →
  `{ok:false, err:"Antigravity can only be a helper"}`.
- Project JSON gains `art` (folder, default `"art"`, relative to the project dir).
- `AgySession(Session)` (helper mode only): `agy -p --input-format stream-json --output-format stream-json
  [--conversation <id>]`, cwd = project dir; input lines `{"event":"user","message":{"content":"<task>"}}`;
  maps its events to our `text/tool/tool_result/result/usage`; the `conversation_id` goes in the helper's `session`.
  stderr lines naming a refused tool → `{ev:"note", kind:"denied", text:"Antigravity wasn't allowed to: <tool>"}`.
- antigravity.py: `art_rules(art_dir: str) -> list[str]` — the allow rules for image generation and
  `write_file(<art_dir>)`; `merge_rules(settings: dict, rules: list) -> (dict, added: list)` — adds missing
  rules, never removes or reorders the user's; `map_event(msg) -> list[dict]`; `denied_tool(stderr_line) -> str|None`.
- Before an antigravity helper's first task in a chat, the session merges `art_rules` into Antigravity's
  settings, creates the art folder, and if anything was added emits/records
  `{ev:"note", kind:"perm", text:"Allowed Antigravity to make images and write in <art_dir> (Antigravity settings)"}`.
- Images the turn reports outside the art folder are copied into it (the reported path stays in the item).

- [ ] **Step 1: Find out the real behaviour.** Install `agy` (official install), sign in once in a terminal,
  run one headless turn asking for an image, and note: the stream-json event names, the image tool's name
  and where it saved the file, the exact allow-rule syntax that permits it, the stderr notice for a refused
  tool, and whether any flag or env var points `agy` at a separate config dir or settings file
  (if one exists, use it per account and per run instead of the user's global settings, and update this task).
  Write these into the fake-agy docstring.
- [ ] **Step 2: Write fake-agy** to those shapes (prompt `draw x` → image tool event + a PNG written to the
  reported path; prompt `run ls` → stderr refused notice; no `$HOME/.gemini/.../creds` → "authentication required").
- [ ] **Step 3: Failing tests:** `test_merge_rules_keeps_users_rules`, `test_art_rules_scoped_to_folder` (pure);
  `test_agy_helper_makes_art` (Claude lead, Antigravity helper: `delegate <id> draw a cat` → helper block,
  a PNG inside `<project>/art/`, a perm note once, not again on a second task); `test_agy_refused_tool_shown`;
  `test_agy_cannot_lead`; `test_agy_not_signed_in` (helper_done error, lead gets the error, < 30 s).
- [ ] **Step 4: Run** — FAIL. **Step 5: Implement.** **Step 6: Run** every test file — PASS.
- [ ] **Step 7: Window:** "Add account → Antigravity"; status with an "Open terminal to sign in" button
  (runs the user's terminal with `agy`); Antigravity never listed as a lead; project panel "Art folder" field;
  `denied` notes styled like perm notes inside the helper block. Check in the running app with a real image request.
- [ ] **Step 8: Commit** `AI: Antigravity as an art helper`.

