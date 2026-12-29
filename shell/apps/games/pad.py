#!/usr/bin/env python3
"""pad.py - gamepads for the Games window (stdlib only). GamesWindow runs it only while it has focus.

Prints one line per event:
  pads N      gamepads connected (at start and when that changes)
  key NAME    up down left right (D-pad or left stick, repeating while held), a b lb rb start

Reads /dev/input/js* and sleeps in poll() between events; inotify reports pads coming and going.
Exits when stdin closes (the shell is gone).
"""
import ctypes
import fcntl
import glob
import os
import select
import struct
import sys
import time

EVENT = struct.Struct("=IhBB")                      # struct js_event: time, value, type, number
JS_BUTTON, JS_AXIS, JS_INIT = 0x01, 0x02, 0x80
JSIOCGAXES, JSIOCGBUTTONS = 0x80016A11, 0x80016A12
JSIOCGAXMAP, JSIOCGBTNMAP = 0x80406A32, 0x84006A34
BTN_SOUTH = 0x130                                   # every gamepad has it, flight sticks and wheels do not
BUTTONS = {BTN_SOUTH: "a", 0x131: "b", 0x136: "lb", 0x137: "rb", 0x13B: "start",
           0x220: "up", 0x221: "down", 0x222: "left", 0x223: "right"}
AXES = {0x00: ("left", "right"), 0x01: ("up", "down"), 0x10: ("left", "right"), 0x11: ("up", "down")}
DIRECTIONS = ("up", "down", "left", "right")
PRESS, RELEASE = 20000, 12000                       # stick thresholds of 32767
DELAY, REPEAT = 0.40, 0.11
TWIN = 0.08     # Steam Input adds a virtual copy of a pad: the same key from another device this soon is it


def say(line):
    print(line, flush=True)


class Pad:
    def __init__(self, path):
        self.path = path
        self.fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
        try:
            n = bytearray(1)
            fcntl.ioctl(self.fd, JSIOCGBUTTONS, n)
            codes = bytearray(1024)
            fcntl.ioctl(self.fd, JSIOCGBTNMAP, codes)
            self.buttons = list(struct.unpack("=512H", codes)[:n[0]])
            fcntl.ioctl(self.fd, JSIOCGAXES, n)
            codes = bytearray(64)
            fcntl.ioctl(self.fd, JSIOCGAXMAP, codes)
            self.axes = list(codes[:n[0]])
            if BTN_SOUTH not in self.buttons:
                raise OSError("not a gamepad")
        except OSError:
            os.close(self.fd)
            raise
        self.pushed = {}                            # axis number -> direction it is held in

    def read(self):
        """[(source, key or "")]: key pressed, "" = that source was released. OSError once unplugged."""
        out = []
        try:
            data = os.read(self.fd, EVENT.size * 64)
        except BlockingIOError:
            return out
        for _, value, kind, num in EVENT.iter_unpack(data[:len(data) - len(data) % EVENT.size]):
            # INIT = the state at open, or again after the kernel dropped events. It never presses a key
            # (a stick already pushed is not a new push), but it can release one.
            init = kind & JS_INIT
            kind &= ~JS_INIT
            if kind == JS_BUTTON and num < len(self.buttons):
                key = BUTTONS.get(self.buttons[num])
                if key and not (init and value):
                    out.append((("b", num), key if value else ""))
            elif kind == JS_AXIS and num < len(self.axes) and self.axes[num] in AXES:
                low, high = AXES[self.axes[num]]
                was = self.pushed.get(num, "")
                now = low if value <= -PRESS else high if value >= PRESS else was if abs(value) > RELEASE else ""
                if now != was:
                    self.pushed[num] = now
                    out.append((("a", num), "" if init else now))
        return out


def watch_devices():
    """inotify descriptor on /dev/input, or -1 (then pads are only looked for at start)."""
    try:
        libc = ctypes.CDLL(None, use_errno=True)
        fd = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        if fd >= 0 and libc.inotify_add_watch(fd, b"/dev/input", 0x4 | 0x100 | 0x200) < 0:   # ATTRIB CREATE DELETE
            os.close(fd)
            fd = -1
        return fd
    except (OSError, AttributeError):
        return -1


def main():
    pads, shown = {}, -1                            # fd -> Pad
    held = None                                     # (fd, source, key, time of the next repeat)
    last = ("", 0.0, -1)                            # key, time, fd
    notify = watch_devices()
    look = True
    while True:
        if look:
            look = False
            have = {p.path for p in pads.values()}
            for path in sorted(glob.glob("/dev/input/js*")):
                if path not in have:
                    try:
                        pad = Pad(path)
                    except OSError:                 # not a gamepad, or udev has not set access yet (ATTRIB follows)
                        continue
                    pads[pad.fd] = pad
        if len(pads) != shown:
            shown = len(pads)
            say("pads %d" % shown)

        poller = select.poll()
        for fd in [0] + list(pads) + ([notify] if notify >= 0 else []):
            poller.register(fd, select.POLLIN)
        wait = None if held is None else max(0, int((held[3] - time.monotonic()) * 1000) + 1)
        for fd, _ in poller.poll(wait):
            if fd == 0:
                if not os.read(0, 4096):
                    return 0
            elif fd == notify:
                os.read(notify, 65536)
                look = True
            else:
                try:
                    events = pads[fd].read()
                except OSError:                     # unplugged
                    os.close(fd)
                    del pads[fd]
                    if held and held[0] == fd:
                        held = None
                    continue
                for source, key in events:
                    now = time.monotonic()
                    if held and held[:2] == (fd, source):
                        held = None
                    if not key or (key == last[0] and fd != last[2] and now - last[1] < TWIN):
                        continue
                    last = (key, now, fd)
                    say("key " + key)
                    if key in DIRECTIONS:
                        held = (fd, source, key, now + DELAY)
        if held and time.monotonic() >= held[3]:
            say("key " + held[2])
            held = held[:3] + (time.monotonic() + REPEAT,)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (BrokenPipeError, KeyboardInterrupt):
        sys.exit(0)
