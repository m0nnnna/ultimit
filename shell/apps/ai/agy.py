"""agy.py - Google Antigravity's side of AI (stdlib only, no imports from ai.py): what `agy acp` (ACP,
the Agent Client Protocol) says and how to answer it. Named agy.py because "antigravity" is a stdlib module."""
import os

GOOD_AT = "image generation, game art, sprites, textures, and art for VTuber models"
DEFAULT_NAME = "My Antigravity"
# the project's permission mode -> Antigravity's session mode (it has no "ask nothing": auto still asks
# before risky commands)
MODES = {"default": "default", "acceptEdits": "accept-edits", "plan": "plan", "auto": "auto", "bypassPermissions": "auto"}
IMAGE_EXT = (".png", ".jpg", ".jpeg", ".webp", ".gif")


def brain_dir(home, sid):
    """Where Antigravity keeps a conversation's files, the images it generates among them."""
    return os.path.join(home, ".gemini", "antigravity-cli", "brain", sid)


def is_crew(u):
    """A tool call to the app's own MCP server ("ai": the helpers)."""
    args = u.get("args") or u.get("rawInput") or {}
    return u.get("name") == "call_mcp_tool" and args.get("ServerName") == "ai"


def _tool(u):
    args = u.get("args") or u.get("rawInput") or {}
    if is_crew(u):
        return "mcp__ai__" + str(args.get("ToolName") or ""), ""
    if (args.get("TypeName") or "") == "image-generator":
        return "Image", args.get("Prompt") or ""
    kind = u.get("kind") or ""
    if kind == "execute" or u.get("name") == "run_command":
        return "Bash", args.get("CommandLine") or u.get("title") or ""
    if kind in ("edit", "delete", "move"):
        p = args.get("TargetFile") or args.get("AbsolutePath") or args.get("path") or u.get("title") or ""
        return "Edit", p
    if kind in ("read", "search", "fetch"):
        return {"read": "Read", "search": "Grep", "fetch": "WebFetch"}[kind], u.get("title") or ""
    return u.get("name") or u.get("title") or "Tool", u.get("title") or ""


def map_update(u):
    """A session/update's update -> the window's events (delta, thinking, tool, tool_result)."""
    k = u.get("sessionUpdate")
    if k == "agent_message_chunk":
        c = u.get("content") or {}
        return [{"ev": "delta", "text": c.get("text", "")}] if c.get("type") == "text" and c.get("text") else []
    if k == "agent_thought_chunk":
        return [{"ev": "thinking"}]
    if k == "tool_call":
        name, summary = _tool(u)
        return [{"ev": "tool", "id": u.get("toolCallId", ""), "name": name, "summary": summary[:400]}]
    if k == "tool_call_update" and u.get("status") in ("completed", "failed"):
        raw = u.get("rawOutput") or {}
        out = raw.get("output") if isinstance(raw, dict) else ""
        if not out:
            out = "\n".join((c.get("content") or {}).get("text", "") for c in u.get("content") or [] if isinstance(c, dict))
        code = raw.get("exit_code") if isinstance(raw, dict) else None
        err = u.get("status") == "failed" or (isinstance(code, int) and code != 0)
        return [{"ev": "tool_result", "id": u.get("toolCallId", ""), "error": err, "out": (out or "")[:4000]}]
    return []


def ask_of(rid, params):
    """session/request_permission -> the window's ask."""
    tc = params.get("toolCall") or {}
    tool, summary = _tool(tc)
    args = tc.get("args") or tc.get("rawInput") or {}
    detail = summary if tool == "Bash" else "\n".join("%s: %s" % (k, v) for k, v in args.items() if isinstance(v, (str, int)))
    always = any(o.get("kind") == "allow_always" for o in params.get("options") or [])
    return {"ev": "ask", "rid": rid, "tool": tool, "title": "", "summary": summary[:400], "detail": detail[:3000],
            "reason": "", "always": always, "questions": []}


def reply_of(options, allow, always):
    """The optionId that says allow (always, when offered and asked for) or deny."""
    want = (["allow_always", "allow_once"] if always else ["allow_once", "allow_always"]) if allow else ["reject_once", "reject_always"]
    for k in want:
        for o in options or []:
            if o.get("kind") == k:
                return o.get("optionId")
    return None


def new_images(d, since):
    """Images in directory d changed at or after since (time.time()), oldest first."""
    try:
        names = os.listdir(d)
    except OSError:
        return []
    found = []
    for n in names:
        p = os.path.join(d, n)
        try:
            st = os.stat(p)
        except OSError:
            continue
        if n.lower().endswith(IMAGE_EXT) and st.st_mtime >= since and os.path.isfile(p):
            found.append((st.st_mtime, p))
    return [p for _, p in sorted(found)]


def safe_art(rel):
    """The project's art folder (relative to the project dir), or None when it would leave the project."""
    rel = (rel or "art").strip().strip("/") or "art"
    norm = os.path.normpath(rel)
    if os.path.isabs(rel) or norm == ".." or norm.startswith("../") or norm == ".":
        return None
    return norm
