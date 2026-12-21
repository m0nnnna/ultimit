# AI: Claude + Codex accounts working together in one chat

Date: 2026-12-21 · Status: awaiting the user's approval

## Intent

CLAUDE (shell/apps/claude) becomes **AI**. It signs in to Codex as well as Claude, and a chat can hold
more than one account at once, e.g. 2 Claude accounts, or 2 Claude + 1 Codex, working on the same
project. One account **leads** the chat; the others are **helpers** the lead hands work to.

Why (the user's words, summarized): each model does the part it's best at, so the work comes out
complete. Example: Claude is working on Ultimit, the user wants the desktop redesigned, and the lead
calls Codex for the actual design/art portion. It is **not** about spreading usage limits.

## Goals

- Codex accounts: add, sign in (ChatGPT login), sign out, show status, same as Claude accounts today.
- A chat has one lead and zero or more helpers, any mix of Claude and Codex accounts.
- The lead hands a helper a task; the helper works in the project folder (it may edit files) and its
  answer goes back to the lead. The user sees every helper's work in the chat.
- Only one helper works at a time, and the lead waits while it does. No two agents edit at once.
- Every helper's file edits and commands go through the same Allow/Deny prompt as the lead's.
- The app, its command, its tray button and its windows say "AI". Existing accounts, projects and chats
  carry over untouched.

## Non-goals

- Agents talking freely to each other (round-robin / group discussion).
- Helpers running in parallel, or in their own copies (worktrees) of the project.
- Moving a chat's history between Claude and Codex (chat-account stays Claude-to-Claude only).
- Providers other than Claude Code and Codex. Talking to any API directly.

## Anti-goals (failure even if it "works")

- The app stores or handles a credential itself. Logins stay where each CLI puts them.
- A helper edits files without the user's usual approval, or two agents edit at the same time.
- An existing user loses a chat, an account login or a project in the rename.
- A helper's long output floods the lead's context (and its tokens).

## Constraints / known limitations

1. **No shared memory.** Each account is its own CLI process with its own history. A helper sees only
   the task the lead wrote, plus the project folder. The lead sees only the helper's final answer.
   Every hand-off costs both accounts' tokens.
2. **One at a time.** The lead blocks on the helper tool call. If the lead's CLI issues two helper calls
   in parallel, the app runs them in order (queue), never at once.
3. **Codex differs from Claude Code.** Different event stream, approvals only through `codex app-server`
   (not `codex exec`), no scout/worker/expert subagents, different usage-limit reports, different
   compaction. Codex's app-server protocol has changed between versions: target the version installed,
   and fail with a clear message on an unknown one.
4. **Codex is not installed** on this PC. The app offers to install it, like it does for Claude Code.
   *(Builder's call)*: install OpenAI's standalone Codex binary from its GitHub releases into
   `~/.local/bin` (no Node needed); pin the adapter to the version current when this is built, and the
   app updates Codex through the same route.
5. **Rename touches** `ultimit-claude`, the IPC target `claude`, `claude-shell.qml`, the data dir
   `~/.local/share/ultimit/claude`, the tray button, Icons, AboutPage, setup-autologin.sh, tests.
6. **What Codex can make depends on Codex.** It edits files (CSS, QML, SVG, theme files) and can look
   at screenshots it's given. Whether it can generate bitmap images depends on the Codex version and
   the ChatGPT plan; the app passes through whatever Codex can do and adds no image tool of its own.
7. **Terms.** Pooling several personal subscriptions may conflict with Anthropic's or OpenAI's terms;
   the user checks this, the app does not enforce anything.

## Approaches considered

How the lead hands work to a helper:

- **A. Helpers as tools (MCP) — picked.** The app serves an MCP tool server per chat. The lead gets one
  tool per helper. Works the same whether the lead is Claude Code (`--mcp-config`) or Codex (its
  `mcp_servers` config). The lead waits on the call, which gives one-at-a-time for free.
- B. The app scans the lead's reply for "@helper: …" lines. Fragile (depends on wording), dropped.
- C. Claude Code's own subagents. Same account only; can't reach other accounts or Codex. Dropped.

How Codex runs: **`codex app-server`** (JSON-RPC over stdio, streams items, asks for approval of
commands and patches) — picked over `codex exec --json`, which can't route approvals to the window.

How turns work (user's choice): **lead + helpers**, over "user @mentions who answers" and round-robin.
Helpers **may edit, one at a time** (user's choice), over read-only helpers.

## Design

### Accounts

- accounts.json entries gain `"provider": "claude" | "codex"` (missing = `claude`, so old files work).
- Codex account = its own `CODEX_HOME` dir under `<data>/accounts/<id>`; "My Codex" uses `~/.codex`
  (dir ""), mirroring "My Claude Code". Every run drops `OPENAI_*` / `CODEX_*` from the environment, as
  today's code drops `ANTHROPIC_*` / `CLAUDE_*`.
- Login: `codex login` (browser, local callback) with `codex login --device-auth` as the fallback when
  no browser hand-back works; status `codex login status`; logout `codex logout`. Same JSON-lines
  `{ev: url|code|line|done}` the Accounts panel already reads.
- Each account has a **Good at** text (user-editable in the Accounts panel), handed to the lead as the
  helper tool's description. Defaults: Codex "visual design, art, UI look and styling, images";
  Claude "architecture, systems code, debugging, long multi-file changes". This is what the lead
  delegates by.
- Usage meters: per account, from whatever each CLI reports; Codex's shape mapped onto the existing
  `{windows{...: {used, resets}}, status}`. Missing data shows "—", not zero.

### A chat's crew

- Project gains `helpers: [accountId…]` (default helpers for new chats); `account` stays the default lead.
- Chat meta gains `lead` (replaces `account`; read old `account` as `lead`) and
  `helpers: [{account, session}]` — each helper keeps its own CLI session id, so a helper resumes its
  own history across hand-offs within the chat.
- The user can add/remove helpers on a chat at any time; changing the lead of an existing chat is only
  allowed Claude→Claude (existing chat-account copy), otherwise "start a new chat".

### Hand-off (the MCP tool)

- `claude.py session` (the process that owns the window's stdio) opens a local Unix socket, mode 0600,
  in `$XDG_RUNTIME_DIR`. It starts the lead with an MCP server `claude.py mcp <socket>` (stdio MCP).
- The MCP server lists one tool per helper: `ask_<slug>` with description "<account name> (<Claude
  model | Codex>), good at: <Good at>. Give it a self-contained task; it can read and edit the project;
  returns its final answer". Input `{task: string}`.
- On a call, the MCP server forwards to the session over the socket; the session queues it, starts (or
  resumes) the helper's CLI in the project folder with the project's permission mode, sends the task,
  and streams the helper's events to the window tagged `helper: <account>`.
- Helper permission asks go to the window exactly like the lead's (`ask` with `helper` set; the
  window's `permit` carries it back).
- The tool result is the helper's final message, clipped (e.g. 8k chars) with a note when clipped.
- Interrupt in the window stops the running helper and returns "interrupted by the user" to the lead.
- The lead's system prompt gains a short paragraph: who the helpers are and what each is good at; hand
  a part of the work to a helper when that part is what the helper is better at (not to save the
  lead's own usage); helpers can't see this chat, so write self-contained tasks with the goal, the
  files involved and what "done" looks like; one at a time; check the helper's result before telling
  the user it's done. When the user names a helper ("have Codex do the design"), use it.
- New chats start with the project's default helpers *(builder's call)*.

### Codex session adapter

- A `CodexSession` alongside today's `Session`, same out-events (`delta, text, tool, tool_result, ask,
  asked, result, usage, exit`), so the window code doesn't care which provider it is.
- Maps app-server approval requests (command exec, patch apply) to `ask`; the user's answer back.
- Project `perm` mapped to Codex approval/sandbox settings (default → ask on edits & commands;
  acceptEdits → auto-apply patches, ask on commands; plan → read-only sandbox; auto → Codex's own
  on-request approvals in a workspace-write sandbox, its closest match; bypassPermissions → never ask).
  *(Builder's call)* "Always allow" works for helpers as it does for the lead: Claude helpers write it
  into that account's settings, Codex helpers get an approval that lasts the session. Project `model`/`effort` only apply to Claude accounts; Codex accounts pick their own model in
  the account settings (default: whatever Codex defaults to).
- A Codex account can be a lead too: the same MCP server goes in via `-c mcp_servers.…` config.

### Window

- Header shows the crew: lead chip + helper chips (+ "Add helper"). Each chip shows the account's usage.
- Helper turns render as a collapsible block in the lead's flow: "Codex (Work) — <task first line>",
  live while running, collapsed with the answer when done.
- Ask prompts name which account is asking.

### Rename to AI

- New names: `ultimit-ai`, `ai-shell.qml`, IPC target `ai`, data `~/.local/share/ultimit/ai`, apps dir
  `shell/apps/ai`, window title/tray "AI".
- Migration on first start: if the old data dir exists and the new one doesn't, move it (a rename on the
  same filesystem) and leave a symlink at the old path. Claude account dirs live inside it and move with
  it; each account's absolute `dir` in accounts.json is rewritten.
- `ultimit-claude` stays as a thin wrapper calling `ultimit-ai` for one release, and the shell also
  answers the old IPC target `claude` for that release *(builder's call)*, so keybinds and the
  user's own scripts keep working; callers inside the repo move to `ai`.

## Left to the builder

- Exact Codex app-server method names for the installed version; Codex usage-event mapping.
- MCP stdio protocol details (stdlib only, like the rest of claude.py).
- Socket framing, clip length, chip visuals within the existing Theme.
- Test fixtures: a `fake-codex` next to `fixtures/fake-claude`; tests for migration, hand-off queueing,
  helper permission routing, and Codex login relaying.

## Addendum (2026-12-21): Antigravity as an art helper

The user wants Google's Antigravity for its image generation, and for help with game and VTuber art.

- Provider `antigravity`, driven through the Antigravity CLI `agy` in headless mode:
  `agy -p --input-format stream-json --output-format stream-json`, resumed with `--conversation <id>`.
- **Helper only, never the lead**: its docs don't cover loading MCP servers, which the lead needs.
- **Sign-in happens in a terminal** (`agy`, once). The app shows status, and a button that opens a terminal
  running `agy`. Likely only one Antigravity account, since there's no documented way to point it at a
  separate config dir. If one turns up during the build, use it.
- **The art folder.** Headless `agy` can't pass approvals to the app: anything that needs approval is
  quietly refused. So each project has an art folder (`art`, default `<project>/art/`, changeable in the
  project panel). The app adds allow rules to Antigravity's settings (`~/.gemini/antigravity-cli/settings.json`,
  or a per-run settings option if one exists) so that only image generation and writing inside that
  folder are allowed. It adds them only for projects with an Antigravity helper, keeps every rule of the
  user's own, and says in the chat when it adds them. Commands and writes anywhere else stay refused.
  The lead moves art from there into the project, with the usual approvals.
- Default Good at: `image generation, concept art, character sheets, textures, sprites, VTuber art layers`.
- Refused tools (the stderr notices) show in the helper block as "Antigravity wasn't allowed to: …", so
  the lead and the user can see what it couldn't do.
- **Limits:** it makes 2D art (sprites, textures, concept art, a character split into layers for Live2D).
  It can't make a rigged Live2D model, a VRM avatar or a rigged 3D model; the lead can script Blender
  with approvals; Live2D rigging and VRoid stay manual. Where its image tool saves files in headless
  mode isn't documented: the build checks this first, and if images land outside the art folder, the
  app copies them in.

### As built (2026-12-21, checked against agy 1.6.1 on this PC)

Antigravity turned out to have an approval channel after all: `agy acp` speaks ACP (Agent Client Protocol),
where it asks before every file edit and command (`session/request_permission`). So the helper runs over ACP and
every edit or command it wants comes to the window's Allow/Deny prompt like the other accounts; no allow rules
are written into Antigravity's settings. Image generation (its built-in image-generator) runs without asking and
saves into `~/.gemini/antigravity-cli/brain/<conversation>/`; the app copies each turn's new images into the
project's art folder (default `art/`, set in the project panel, must stay inside the project). Sign-in happens in
the app (`agy login --no-browser`: a Google page, then a code pasted into the Accounts panel). Still true: one
Antigravity sign-in per PC (a separate folder doesn't separate it), and it only helps, never leads.
