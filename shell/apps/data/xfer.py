#!/usr/bin/env python3
"""xfer.py - hand dragged files to sandboxed apps through the xdg file-transfer portal.

  xfer.py <path>...   prints one line: the transfer key (empty line on failure), then stays alive
                      until stdin closes or it is killed, since the portal ends a transfer when
                      the sending process leaves the bus. Gives up on its own after LIFETIME s.

DATA offers the key as application/vnd.portal.filetransfer next to text/uri-list. A Flatpak/Snap
receiver (Discord, a browser) calls RetrieveFiles(key) and gets a path inside its sandbox that
exposes only those files, read-only; unsandboxed receivers just use the uri-list.
"""
import os, sys, threading
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

BUS = "org.freedesktop.portal.Documents"
OBJ = "/org/freedesktop/portal/documents"
IFACE = "org.freedesktop.portal.FileTransfer"
LIFETIME = 600


def start(paths):
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    key = bus.call_sync(BUS, OBJ, IFACE, "StartTransfer",
                        GLib.Variant("(a{sv})", ({"writable": GLib.Variant("b", False),
                                                  "autostop": GLib.Variant("b", False)},)),
                        GLib.VariantType("(s)"), Gio.DBusCallFlags.NONE, 5000, None).unpack()[0]
    fds = Gio.UnixFDList()
    handles = []
    for p in paths:
        fd = os.open(p, os.O_PATH | os.O_CLOEXEC)
        handles.append(fds.append(fd))
        os.close(fd)
    bus.call_with_unix_fd_list_sync(BUS, OBJ, IFACE, "AddFiles",
                                    GLib.Variant("(saha{sv})", (key, handles, {})),
                                    None, Gio.DBusCallFlags.NONE, 5000, fds, None)
    return bus, key


def main():
    paths = [p for p in sys.argv[1:] if os.path.exists(p)]
    if not paths:
        print("", flush=True); return
    try:
        bus, key = start(paths)
    except Exception as e:  # no portal, a file we can't open: DATA falls back to the uri-list
        print("", flush=True)
        print(f"xfer: {e}", file=sys.stderr)
        return
    print(key, flush=True)
    loop = GLib.MainLoop()
    bus.signal_subscribe(BUS, IFACE, "TransferClosed", OBJ, key, Gio.DBusSignalFlags.NONE,
                         lambda *a: loop.quit())

    def wait_stdin():
        try:
            sys.stdin.read()
        except Exception:
            pass
        GLib.idle_add(loop.quit)
    threading.Thread(target=wait_stdin, daemon=True).start()
    GLib.timeout_add_seconds(LIFETIME, loop.quit)
    loop.run()
    try:
        bus.call_sync(BUS, OBJ, IFACE, "StopTransfer", GLib.Variant("(s)", (key,)),
                      None, Gio.DBusCallFlags.NONE, 2000, None)
    except Exception:
        pass


if __name__ == "__main__":
    main()
