#!/usr/bin/env python3
"""crew.py - the MCP server (stdio, stdlib only) a chat's lead uses to hand work to its helpers.

  python3 -I crew.py <socket>        env AI_CREW_TOKEN

The lead's CLI (Claude Code or Codex) starts this; it serves two tools, list_helpers and ask_helper, and
asks the chat's own process (claude.py session) for each over a private Unix socket: one JSON line out,
{"token", "op": "list"|"ask", "helper", "task"}, one JSON line back, {"ok", "text"} or {"ok": false, "err"}.
Calls run in threads, so a CLI calling two tools at once gets both answered; the chat itself runs the
helpers one at a time."""
import json
import os
import socket
import sys
import threading

TOOLS = [
    {"name": "list_helpers",
     "description": "List this chat's helpers: who they are and what each is good at.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "ask_helper",
     "description": "Hand one self-contained part of the work to a helper (see list_helpers). It can read and "
                    "edit the project folder but cannot see this chat. Waits for it and returns its final answer.",
     "inputSchema": {"type": "object", "required": ["helper", "task"], "properties": {
         "helper": {"type": "string", "description": "The helper's id, from list_helpers"},
         "task": {"type": "string", "description": "The whole task: the goal, the files involved and what done looks like"}}}},
]

lock = threading.Lock()


def send(o):
    with lock:
        sys.stdout.write(json.dumps(dict(o, jsonrpc="2.0")) + "\n")
        sys.stdout.flush()


def ask_chat(sock, req):
    """One request to the chat; its answer, or {ok: false, err} when the chat can't be reached."""
    try:
        c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        c.connect(sock)
        with c, c.makefile("rw", encoding="utf-8") as f:
            f.write(json.dumps(dict(req, token=os.environ.get("AI_CREW_TOKEN", ""))) + "\n")
            f.flush()
            line = f.readline()
        return json.loads(line) if line else {"ok": False, "err": "The chat closed"}
    except (OSError, ValueError) as ex:
        return {"ok": False, "err": "Could not reach the chat: %s" % ex}


def call_tool(sock, mid, name, args):
    if name == "list_helpers":
        r = ask_chat(sock, {"op": "list"})
    elif name == "ask_helper":
        r = ask_chat(sock, {"op": "ask", "helper": str(args.get("helper", "")), "task": str(args.get("task", ""))})
    else:
        r = {"ok": False, "err": "No tool called " + str(name)}
    text = r.get("text", "") if r.get("ok") else r.get("err", "") or r.get("text", "") or "It didn't work"
    send({"id": mid, "result": {"content": [{"type": "text", "text": text}], "isError": not r.get("ok")}})


def main(argv):
    if not argv:
        print(__doc__.strip())
        return 2
    sock = argv[0]
    for line in sys.stdin:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        meth, mid = m.get("method"), m.get("id")
        if mid is None:              # notifications (initialized, cancelled): nothing to answer
            continue
        if meth == "initialize":
            v = (m.get("params") or {}).get("protocolVersion") or "2025-06-18"
            send({"id": mid, "result": {"protocolVersion": v, "capabilities": {"tools": {}},
                                        "serverInfo": {"name": "ai", "version": "1"}}})
        elif meth == "ping":
            send({"id": mid, "result": {}})
        elif meth == "tools/list":
            send({"id": mid, "result": {"tools": TOOLS}})
        elif meth == "tools/call":
            p = m.get("params") or {}
            threading.Thread(target=call_tool, args=(sock, mid, p.get("name"), p.get("arguments") or {}),
                             daemon=False).start()
        else:
            send({"id": mid, "error": {"code": -32601, "message": "Method not found: " + str(meth)}})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
