#!/usr/bin/env python3
"""recent.py - the files opened last, for the idle launcher (Search.qml runs it as the launcher opens).

  recent.py [--limit N] [--file XBEL]

Reads the desktop's own list (~/.local/share/recently-used.xbel, which GTK and most other apps keep)
and prints {"files": [{"p": path, "n": name, "d": is-folder}, ...]}, newest first, on one line.
Left out: entries marked private, hidden files, files that are gone, and anything on a network or
FUSE mount (looking there could hang).
"""
import argparse
import json
import os
import sys
import xml.etree.ElementTree as ET
from urllib.parse import unquote, urlsplit

MAX_BYTES = 8 * 1024 * 1024


def slow_mounts(path="/proc/self/mountinfo"):
    out = set()
    try:
        with open(path, encoding="utf-8", errors="surrogateescape") as f:
            for line in f:
                left, _, right = line.partition(" - ")
                kind = right.split(" ", 1)[0]
                if kind.startswith(("nfs", "cifs", "smb", "fuse", "autofs", "9p", "ceph")) and kind != "fuseblk":
                    out.add(left.split(" ")[4].replace("\\040", " "))
    except (OSError, IndexError):
        pass
    return out


def recent(xbel, limit=3, skip_mounts=()):
    try:
        if os.path.getsize(xbel) > MAX_BYTES:
            return []
        root = ET.parse(xbel).getroot()
    except (OSError, ET.ParseError):
        return []
    found = {}
    for b in root.iter("bookmark"):
        url = urlsplit(b.get("href") or "")
        if url.scheme != "file" or url.netloc not in ("", "localhost"):
            continue
        if any(e.tag.rsplit("}", 1)[-1] == "private" for e in b.iter()):
            continue
        path = unquote(url.path).rstrip("/")
        when = max(b.get("modified") or "", b.get("visited") or "", b.get("added") or "")   # ISO, all UTC
        if path and when > found.get(path, ""):
            found[path] = when
    out = []
    for path in sorted(found, key=found.get, reverse=True):
        name = os.path.basename(path)
        if name.startswith(".") or any(path == m or path.startswith(m.rstrip("/") + "/") for m in skip_mounts):
            continue
        try:
            path.encode("utf-8")
            if not os.path.exists(path):
                continue
        except (UnicodeEncodeError, ValueError):
            continue
        out.append({"p": path, "n": name, "d": os.path.isdir(path)})
        if len(out) >= limit:
            break
    return out


def main():
    data = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=3)
    ap.add_argument("--file", default=os.path.join(data, "recently-used.xbel"))
    a = ap.parse_args()
    json.dump({"files": recent(a.file, a.limit, slow_mounts())}, sys.stdout)
    print()


if __name__ == "__main__":
    main()
