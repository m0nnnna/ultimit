"""codex.py - the Codex CLI's side of AI (stdlib only, no imports from claude.py): what its output means."""
import re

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
