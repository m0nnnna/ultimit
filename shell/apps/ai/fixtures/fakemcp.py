"""fakemcp.py - the MCP client side of fake-claude and fake-codex: start one stdio MCP server and call its tools."""
import json
import os
import subprocess


def call(server, calls):
    """server: {command, args, env}; calls: [(tool, arguments)], sent at once like a CLI calling tools in
    parallel. Returns each call's text, in order (an error result's text too)."""
    p = subprocess.Popen([server["command"]] + list(server.get("args") or []), stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True, env=dict(os.environ, **(server.get("env") or {})))

    def send(o):
        p.stdin.write(json.dumps(dict(o, jsonrpc="2.0")) + "\n")
        p.stdin.flush()

    def wait(ids):
        got = {}
        while len(got) < len(ids):
            line = p.stdout.readline()
            if not line:
                break
            m = json.loads(line)
            if m.get("id") in ids:
                got[m["id"]] = m
        return got
    send({"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                                                       "clientInfo": {"name": "fake", "version": "1"}}})
    wait([1])
    send({"method": "notifications/initialized"})
    ids = []
    for i, (tool, args) in enumerate(calls):
        ids.append(10 + i)
        send({"id": 10 + i, "method": "tools/call", "params": {"name": tool, "arguments": args}})
    got = wait(ids)
    p.stdin.close()
    p.wait(timeout=10)
    texts = []
    for i in ids:
        r = (got.get(i) or {}).get("result") or {}
        texts.append("".join(c.get("text", "") for c in r.get("content") or []) or json.dumps(got.get(i)))
    return texts


def lead_reply(server, text):
    """What a fake lead says for a prompt naming the crew tools, or None for any other prompt."""
    w = text.split(" ", 2)
    if w[0] in ("delegate", "delegate-twice") and len(w) > 1 and server:
        n = 2 if w[0] == "delegate-twice" else 1
        return ["helper said: " + t for t in call(server, [("ask_helper", {"helper": w[1], "task": w[2] if len(w) > 2 else ""})] * n)]
    if w[0] == "delegate-all" and len(w) > 1 and server:      # delegate-all <id>,<id> <task>
        tasks = [{"helper": h, "task": w[2] if len(w) > 2 else ""} for h in w[1].split(",")]
        return ["helpers said: " + call(server, [("ask_helpers", {"tasks": tasks})])[0]]
    if "prompt?" in text:      # what this lead was told: lead=<told it leads> text=<the message as it arrived>
        return None
    if text.strip() == "helpers?" and server:
        return ["helpers: " + call(server, [("list_helpers", {})])[0]]
    return None
