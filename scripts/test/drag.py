#!/usr/bin/env python3
"""Drag with the left button held, which wlrctl cannot do (scripts/test).

  drag.py X Y DX DY    press at X,Y, move by DX,DY in steps, release

Speaks just enough of the Wayland wire protocol for zwlr_virtual_pointer_v1. Only ever connects to
$WAYLAND_DISPLAY, which scripts/test.sh points at the devbox.
"""
import os
import socket
import struct
import sys
import time

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))


def req(obj, op, body=b""):
    s.sendall(struct.pack("=IHH", obj, op, 8 + len(body)) + body)


def text(v):
    b = v.encode() + b"\0"
    return struct.pack("=I", len(b)) + b + b"\0" * (-len(b) % 4)


def until_done(cb):
    """Read events until the wl_callback `cb` fires; returns the globals seen."""
    seen, buf = {}, b""
    while True:
        while len(buf) >= 8:
            obj, op, size = struct.unpack("=IHH", buf[:8])
            if len(buf) < size:
                break
            body, buf = buf[8:size], buf[size:]
            if obj == 1 and op == 0:
                sys.exit("protocol error: %r" % body)
            if obj == cb:
                return seen
            if obj == 2 and op == 0:
                name, n = struct.unpack("=II", body[:8])
                seen[body[8:8 + n - 1].decode()] = name
        got = s.recv(65536)
        if not got:
            sys.exit("the compositor hung up")
        buf += got


fixed = lambda v: int(v * 256)
x, y, dx, dy = map(float, sys.argv[1:5])
req(1, 1, struct.pack("=I", 2))      # get_registry
req(1, 0, struct.pack("=I", 3))      # sync
glob = until_done(3)
manager = "zwlr_virtual_pointer_manager_v1"
req(2, 0, struct.pack("=I", glob[manager]) + text(manager) + struct.pack("=II", 1, 4))
req(4, 0, struct.pack("=II", 0, 5))  # create_virtual_pointer(no seat)
now = lambda: int(time.monotonic() * 1000) & 0xffffffff


def move(mx, my):
    req(5, 0, struct.pack("=Iii", now(), fixed(mx), fixed(my)))
    req(5, 4)                        # frame
    time.sleep(0.02)


def button(state):
    req(5, 2, struct.pack("=III", now(), 0x110, state))
    req(5, 4)
    time.sleep(0.1)


move(-6000, -6000)
move(x, y)
button(1)
for _ in range(20):
    move(dx / 20, dy / 20)
time.sleep(float(os.environ.get("HOLD", "0.2")))
button(0)
req(1, 0, struct.pack("=I", 6))
until_done(6)
