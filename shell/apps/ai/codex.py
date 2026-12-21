"""codex.py - the Codex CLI's side of AI (stdlib only, no imports from ai.py): what its output means."""
import json
import re
import time

URL_RE = re.compile(r"https://\S+")
CODE_RE = re.compile(r"\b([A-Z0-9]{4}-[A-Z0-9]{4,5})\b")


def parse_login_line(line):
    """A line `codex login --device-auth` printed -> {ev: url, url} | {ev: code, code} | None."""
    m = URL_RE.search(line)
    if m:
        return {"ev": "url", "url": m.group(0)}
    m = CODE_RE.search(line)
    if m:
        return {"ev": "code", "code": m.group(1)}
    return None


# The project's permission mode -> (approvalPolicy, sandbox) for thread/start. "auto" has no Codex twin: on-request
# in a workspace-write sandbox (Codex decides when to ask) is the closest.
PERM = {"default": ("untrusted", "workspace-write"),
        "acceptEdits": ("untrusted", "workspace-write"),    # edits in the workspace; commands still ask
        "plan": ("on-request", "read-only"),
        "auto": ("on-request", "workspace-write"),
        "bypassPermissions": ("never", "danger-full-access")}

WINDOWS = {300: "five_hour", 10080: "seven_day"}


def app_server_args(b, mcp=None):
    """[codex, app-server] plus -c overrides that add one MCP server (mcp: {name, command, args, env})."""
    args = [b, "app-server"]
    if mcp:
        k = "mcp_servers." + mcp["name"]
        args += ["-c", '%s.command=%s' % (k, json.dumps(mcp["command"])),
                 "-c", '%s.args=%s' % (k, json.dumps(mcp.get("args") or []))]
        args += ["-c", "%s.tool_timeout_sec=3600" % k]       # a helper's task can take many minutes (default 60 s)
        for ek, ev in (mcp.get("env") or {}).items():
            args += ["-c", '%s.env.%s=%s' % (k, ek, json.dumps(ev))]
    return args


def usage_of(rate_limits):
    """account/rateLimits/updated's rateLimits -> the window's {windows{name: {used, resets}}, status, overage, t}."""
    windows = {}
    for w in ((rate_limits or {}).get(k) for k in ("primary", "secondary")):
        if not isinstance(w, dict) or not isinstance(w.get("usedPercent"), (int, float)):
            continue
        mins = w.get("windowDurationMins")
        if not isinstance(mins, int):
            continue
        windows[WINDOWS.get(mins, "w%dm" % mins)] = {"used": round(w["usedPercent"] / 100, 4), "resets": w.get("resetsAt")}
    return {"windows": windows, "status": "", "overage": None, "t": time.time()}


def reply_of(allow, always):
    return ("acceptForSession" if always else "accept") if allow else "decline"


def _paths(item):
    return ", ".join(c.get("path", "") for c in (item or {}).get("changes") or [] if isinstance(c, dict))


def ask_of(rid, req, items):
    """A server approval request -> the window's ask. items: the turn's items by id (a file change's paths
    come with its item, not with the request)."""
    p = req.get("params") or {}
    item = items.get(p.get("itemId", "")) or {}
    if req.get("method", "").startswith("item/fileChange"):
        tool, summary = "Edit", _paths(item) or p.get("grantRoot") or ""
        detail = "\n\n".join("%s\n%s" % (c.get("path", ""), c.get("diff", "")) for c in item.get("changes") or [])
    else:
        cmd = p.get("command") or item.get("command") or ""
        if isinstance(cmd, list):
            cmd = " ".join(cmd)
        tool, summary, detail = "Bash", cmd, cmd + ("\n(in %s)" % p["cwd"] if p.get("cwd") else "")
    return {"ev": "ask", "rid": rid, "tool": tool, "title": "", "summary": summary[:400],
            "detail": detail[:3000], "reason": p.get("reason") or "", "always": True, "questions": []}


def _tool(item):
    t = item.get("type")
    if t == "commandExecution":
        cmd = item.get("command") or ""
        return "Bash", " ".join(cmd) if isinstance(cmd, list) else cmd
    if t == "fileChange":
        return "Edit", _paths(item)
    if t == "mcpToolCall":
        return "%s.%s" % (item.get("server", ""), item.get("tool", "")), json.dumps(item.get("arguments") or {})[:200]
    if t == "webSearch":
        return "WebSearch", item.get("query", "")
    return None, None


def map_notification(msg):
    """An app-server notification -> the window's events (text, delta, thinking, tool, tool_result)."""
    meth, p = msg.get("method", ""), msg.get("params") or {}
    item = p.get("item") or {}
    if meth == "item/agentMessage/delta":
        return [{"ev": "delta", "text": p.get("delta", "")}]
    if meth in ("item/reasoning/summaryTextDelta", "item/reasoning/textDelta"):
        return [{"ev": "thinking"}]
    if meth == "item/started":
        if item.get("type") == "reasoning":
            return [{"ev": "thinking"}]
        name, summary = _tool(item)
        return [{"ev": "tool", "id": item.get("id", ""), "name": name, "summary": summary}] if name else []
    if meth == "item/completed":
        if item.get("type") == "agentMessage":
            return [{"ev": "text", "text": item.get("text", "")}] if (item.get("text") or "").strip() else []
        name, _ = _tool(item)
        if not name:
            return []
        code = item.get("exitCode")
        err = item.get("status") in ("failed", "declined") or (isinstance(code, int) and code != 0) or bool(item.get("error"))
        out = item.get("aggregatedOutput") or ""
        if item.get("type") == "mcpToolCall":
            r = item.get("result") or {}
            out = "\n".join(c.get("text", "") for c in r.get("content") or [] if isinstance(c, dict)) or \
                ((item.get("error") or {}).get("message", "") if isinstance(item.get("error"), dict) else "")
        if item.get("type") == "fileChange" and not out:
            out = item.get("status", "")
        return [{"ev": "tool_result", "id": item.get("id", ""), "error": err, "out": out[:4000]}]
    return []
