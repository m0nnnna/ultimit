#!/usr/bin/env python3
"""filesearch.py - one file-name search for the launcher (Search.qml starts it while you type).

  filesearch.py [--root DIR] [--limit N] [--budget SECONDS] -- QUERY

Looks through the home folder for files and folders whose name contains every word of QUERY and
prints {"q": QUERY, "files": [{"p": path, "n": name, "d": is-folder}, ...]}, best first, on one line.
There is no index and nothing stays running: the walk goes level by level (what you keep near the
top is found first) and stops at --budget, so a slow disk gives fewer results, never a long wait.
Skipped: hidden files, build and package folders, symlinked folders, network and FUSE mounts.
"""
import argparse
import json
import os
import sys
import time

SKIP = {"node_modules", "__pycache__", "site-packages", "drive_c", "dosdevices"}
MAX_DEPTH = 10
MAX_HITS = 3000


def slow_mounts(path="/proc/self/mountinfo"):
    """Mount points that can hang or crawl: network shares, FUSE, automounts."""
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


def tier(name, query, words):
    """0 = starts with the query, 1 = a word starts with it, 2 = contains it, 3 = only the words, None = no."""
    if not all(w in name for w in words):
        return None
    i = name.find(query)
    if i < 0:
        return 3
    if i == 0:
        return 0
    while i >= 0:
        if not name[i - 1].isalnum():
            return 1
        i = name.find(query, i + 1)
    return 2


def search(root, query, limit=8, budget=1.5, skip_mounts=()):
    query = " ".join(query.lower().split())
    words = query.split()
    if not words:
        return []
    end = time.monotonic() + budget
    hits, level = [], [root]
    for depth in range(MAX_DEPTH):
        below = []
        for folder in level:
            if time.monotonic() > end or len(hits) >= MAX_HITS:
                below = []
                break
            try:
                with os.scandir(folder) as it:
                    for e in it:
                        if e.name.startswith("."):
                            continue
                        try:
                            is_dir = e.is_dir(follow_symlinks=False)
                        except OSError:
                            continue
                        t = tier(e.name.lower(), query, words)
                        if t is not None:
                            hits.append((t, depth, e.path, e.name, is_dir))
                        if is_dir and e.name not in SKIP and e.path not in skip_mounts:
                            below.append(e.path)
            except OSError:
                continue
        if not below:
            break
        level = below
    hits.sort(key=lambda h: h[:2])

    def newest(h):   # among equals, the file changed last
        try:
            return -os.lstat(h[2]).st_mtime
        except OSError:
            return 0
    best = sorted(((h[0], h[1], newest(h), h) for h in hits[:200]), key=lambda x: x[:3])
    out = []
    for *_, h in best:
        try:
            h[2].encode("utf-8")   # a name that isn't valid UTF-8 can't be handed to the shell
        except UnicodeEncodeError:
            continue
        out.append({"p": h[2], "n": h[3], "d": h[4] or os.path.isdir(h[2])})
        if len(out) >= limit:
            break
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.expanduser("~"))
    ap.add_argument("--limit", type=int, default=8)
    ap.add_argument("--budget", type=float, default=1.5)
    ap.add_argument("query")
    a = ap.parse_args()
    try:
        os.nice(10)   # never in the way of what is on screen
    except OSError:
        pass
    json.dump({"q": a.query, "files": search(a.root, a.query, a.limit, a.budget, slow_mounts())}, sys.stdout)
    print()


if __name__ == "__main__":
    main()
