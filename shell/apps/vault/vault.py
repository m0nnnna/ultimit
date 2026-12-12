#!/usr/bin/python3 -I
"""vault.py - talk to vaultd (starting it if needed). Prints one JSON reply on stdout.

  vault.py <cmd> [key=value ...]      e.g.  vault.py status   vault.py list query=git   vault.py lock
  echo '{"password": "..."}' | vault.py unlock -      secrets go in on stdin as JSON, never argv

The VAULT app, the fill popup and LockScreen use this; see vaultd.py for the commands.
"""
import json
import os
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
_dev = os.getuid() != 0
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
SOCK = (_dev and os.environ.get("VAULT_SOCK")) or os.path.join(RUNTIME, "ultimit-vault", "sock")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "ultimit")


def ask(req, timeout=300):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect(SOCK)
    with s:
        s.sendall(json.dumps(req).encode() + b"\n")
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    return json.loads(buf)


def start():
    os.makedirs(STATE, exist_ok=True)
    log = open(os.path.join(STATE, "vault.log"), "ab")
    subprocess.Popen([sys.executable, "-I", os.path.join(HERE, "vaultd.py")], stdin=subprocess.DEVNULL,
                     stdout=log, stderr=log, start_new_session=True, close_fds=True)
    for _ in range(50):
        time.sleep(0.1)
        try:
            return ask({"cmd": "ping"}, timeout=2)
        except OSError:
            pass
    raise OSError("the vault service didn't start (see ~/.local/state/ultimit/vault.log)")


def main(argv):
    if not argv:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    req = {"cmd": argv[0]}
    for a in argv[1:]:
        if a == "-":
            try:
                extra = json.loads(sys.stdin.read() or "{}")
            except ValueError:
                extra = {}
            if isinstance(extra, dict):
                req.update(extra)
        elif "=" in a:
            k, v = a.split("=", 1)
            req[k] = v
    req["cmd"] = argv[0]
    if req["cmd"] == "lock":
        # Locking never needs to start the service: no service means nothing is unlocked.
        try:
            rep = ask(req, timeout=30)
        except OSError:
            rep = {"ok": True, "state": "locked"}
        print(json.dumps(rep))
        return 0
    try:
        try:
            rep = ask(req)
        except (FileNotFoundError, ConnectionRefusedError):
            start()
            rep = ask(req)
    except (OSError, ValueError) as e:
        rep = {"ok": False, "error": f"Vault service: {e}"}
    print(json.dumps(rep))
    return 0 if rep.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
