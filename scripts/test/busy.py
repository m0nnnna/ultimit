#!/usr/bin/env python3
"""A busy bar for scripts/test: fake tray icons and a fake player on the session bus.

  busy.py N    N tray icons and one playing track, until killed

The first icon has a menu. SIGUSR1: the last icon asks for attention. SIGUSR2: the first icon goes away.
Prints "ready" when the icons are registered, then what is called on them. Exits 3 without touching
anything when the tray on this bus does not belong to the shell on $WAYLAND_DISPLAY (the devbox):
then this is the live session's bus.
"""
import os
import signal
import sys

import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

count = int(sys.argv[1])
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
WATCHER = "org.kde.StatusNotifierWatcher"


def display(pid):
    with open("/proc/%d/environ" % pid, "rb") as f:
        return next((v[16:].decode() for v in f.read().split(b"\0") if v.startswith(b"WAYLAND_DISPLAY=")), "")


try:
    owner = bus.call_sync("org.freedesktop.DBus", "/", "org.freedesktop.DBus", "GetConnectionUnixProcessID",
                          GLib.Variant("(s)", (WATCHER,)), None, 0, 3000, None).unpack()[0]
    ours = display(owner) == os.environ["WAYLAND_DISPLAY"]
except (GLib.Error, OSError):
    ours = False
if not ours:
    print("the tray on this bus is not the devbox's")
    sys.exit(3)

ITEM = """<node><interface name="org.kde.StatusNotifierItem">
<method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
<property name="Category" type="s" access="read"/><property name="Id" type="s" access="read"/>
<property name="Title" type="s" access="read"/><property name="Status" type="s" access="read"/>
<property name="IconName" type="s" access="read"/><property name="ItemIsMenu" type="b" access="read"/>
%s<signal name="NewStatus"><arg type="s"/></signal>
</interface></node>"""
MENU = """<node><interface name="com.canonical.dbusmenu">
<method name="GetLayout"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="as" direction="in"/>
<arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/></method>
<method name="GetGroupProperties"><arg type="ai" direction="in"/><arg type="as" direction="in"/><arg type="a(ia{sv})" direction="out"/></method>
<method name="Event"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/><arg type="u" direction="in"/></method>
<method name="AboutToShow"><arg type="i" direction="in"/><arg type="b" direction="out"/></method>
<property name="Version" type="u" access="read"/><property name="Status" type="s" access="read"/>
<property name="TextDirection" type="s" access="read"/><property name="IconThemePath" type="as" access="read"/>
</interface></node>"""
PLAYER = """<node><interface name="org.mpris.MediaPlayer2">
<property name="Identity" type="s" access="read"/><property name="CanQuit" type="b" access="read"/>
<property name="CanRaise" type="b" access="read"/><property name="HasTrackList" type="b" access="read"/>
<property name="SupportedUriSchemes" type="as" access="read"/><property name="SupportedMimeTypes" type="as" access="read"/>
</interface><interface name="org.mpris.MediaPlayer2.Player">
<method name="PlayPause"/><method name="Play"/><method name="Pause"/><method name="Next"/><method name="Previous"/><method name="Stop"/>
<property name="PlaybackStatus" type="s" access="read"/><property name="Metadata" type="a{sv}" access="read"/>
<property name="Position" type="x" access="read"/><property name="Rate" type="d" access="read"/>
<property name="MinimumRate" type="d" access="read"/><property name="MaximumRate" type="d" access="read"/>
<property name="Volume" type="d" access="read"/><property name="CanGoNext" type="b" access="read"/>
<property name="CanGoPrevious" type="b" access="read"/><property name="CanPlay" type="b" access="read"/>
<property name="CanPause" type="b" access="read"/><property name="CanSeek" type="b" access="read"/>
<property name="CanControl" type="b" access="read"/></interface></node>"""
V = GLib.Variant
yes, no, one = V("b", True), V("b", False), V("d", 1.0)
meta = {"mpris:trackid": V("o", "/t/1"), "mpris:length": V("x", 200000000),
        "xesam:title": V("s", "A long song title that wants room"), "xesam:artist": V("as", ["Some Artist"])}
player = {"Identity": V("s", "Test player"), "CanQuit": no, "CanRaise": no, "HasTrackList": no,
          "SupportedUriSchemes": V("as", []), "SupportedMimeTypes": V("as", []),
          "PlaybackStatus": V("s", "Playing"), "Metadata": V("a{sv}", meta), "Position": V("x", 60000000),
          "Rate": one, "MinimumRate": one, "MaximumRate": one, "Volume": one, "CanGoNext": yes, "CanGoPrevious": yes,
          "CanPlay": yes, "CanPause": yes, "CanSeek": no, "CanControl": yes}


def export(conn, path, xml, props, call=lambda method, args: None):
    def on_call(c, sender, p, iface, method, args, inv):
        inv.return_value(call(method, args))
    for iface in Gio.DBusNodeInfo.new_for_xml(xml).interfaces:
        conn.register_object(path, iface, on_call, lambda c, s, p, i, name: props[name], None)


def menu_call(method, args):
    label = {"label": V("s", "First entry")}
    if method == "GetLayout":
        entry = V("(ia{sv}av)", (1, label, []))
        return V("(u(ia{sv}av))", (1, (0, {"children-display": V("s", "submenu")}, [entry])))
    if method == "GetGroupProperties":
        return V("(a(ia{sv}))", ([(1, label)],))
    return V("(b)", (False,)) if method == "AboutToShow" else None


# Every icon has its own connection, so that one can go away without the others.
address = Gio.dbus_address_get_for_bus_sync(Gio.BusType.SESSION)
flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
icons = []
for n in range(count):
    conn = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)
    conn.set_exit_on_close(False)
    props = {"Category": V("s", "ApplicationStatus"), "Id": V("s", "busy%d" % n), "Title": V("s", "Tray %d" % n),
             "Status": V("s", "Active"), "IconName": V("s", "utilities-terminal"), "ItemIsMenu": no,
             "Menu": V("o", "/menu")}
    export(conn, "/StatusNotifierItem", ITEM % ('<property name="Menu" type="o" access="read"/>' if n == 0 else ""), props,
           lambda method, args, n=n: print(method, n, flush=True))
    if n == 0:
        export(conn, "/menu", MENU, {"Version": V("u", 3), "Status": V("s", "normal"),
                                     "TextDirection": V("s", "ltr"), "IconThemePath": V("as", [])}, menu_call)
    icons.append((conn, props))
export(bus, "/org/mpris/MediaPlayer2", PLAYER, player)
Gio.bus_own_name_on_connection(bus, "org.mpris.MediaPlayer2.ultimittest", 0, None, None)
for conn, _ in icons:   # not waited for: the watcher may ask the icon back before it answers
    conn.call(WATCHER, "/StatusNotifierWatcher", WATCHER, "RegisterStatusNotifierItem",
              V("(s)", ("/StatusNotifierItem",)), None, 0, 3000, None, None)


def attention():
    conn, props = icons[-1]
    props["Status"] = V("s", "NeedsAttention")
    conn.emit_signal(None, "/StatusNotifierItem", "org.kde.StatusNotifierItem", "NewStatus", V("(s)", ("NeedsAttention",)))
    return True


def leave():
    icons.pop(0)[0].close_sync(None)
    return True


GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, attention)
GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR2, leave)
GLib.timeout_add(300, lambda: print("ready", flush=True))
GLib.MainLoop().run()
