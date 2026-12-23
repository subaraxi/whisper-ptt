#!/usr/bin/python3
"""Hold to talk for whisper-ptt.sh.

KDE reports a key release only to a program that registered the key itself. So this
registers PgUp with KDE and runs whisper-ptt.sh on the press and
"whisper-ptt.sh --release" on the release. You can change the key in
System Settings > Keyboard > Shortcuts > Dictation; KDE remembers it.
$XDG_RUNTIME_DIR/whisper-ptt/key holds "ready", "pressed" or "released" for the script.
"""
import os
from gi.repository import Gio, GLib

ACTION = ["whisper-ptt", "hold", "Dictation", "Hold to talk"]
PGUP = 0x01000016               # Qt's number for Page Up
PRESENT, DEFAULT = 2, 8         # flags of KGlobalAccel.setShortcut
SCRIPT = os.path.join(os.path.dirname(os.path.realpath(__file__)), "whisper-ptt.sh")
DIR = os.path.join(os.environ["XDG_RUNTIME_DIR"], "whisper-ptt")
KEY = os.path.join(DIR, "key")


def write(state):
    with open(KEY + ".new", "w") as f:
        f.write(state)
    os.replace(KEY + ".new", KEY)


def run(*args):
    pid = GLib.spawn_async([SCRIPT, *args], flags=GLib.SpawnFlags.DO_NOT_REAP_CHILD)[0]
    GLib.child_watch_add(GLib.PRIORITY_DEFAULT, pid, lambda *_: None)


def on_signal(_bus, _sender, _path, _iface, signal, args):
    if args.unpack()[:2] != (ACTION[0], ACTION[1]):
        return
    if signal == "globalShortcutPressed":
        write("pressed")
        run()
    elif signal == "globalShortcutReleased":
        write("released")
        run("--release")


def register(bus, _name, _owner):   # also runs again when KDE's shortcut service restarts
    def call(method, args):
        return bus.call_sync("org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel",
                             method, args, None, Gio.DBusCallFlags.NONE, 5000, None)
    call("doRegister", GLib.Variant("(as)", (ACTION,)))
    call("setShortcut", GLib.Variant("(asaiu)", (ACTION, [PGUP], DEFAULT)))
    keys = call("setShortcut", GLib.Variant("(asaiu)", (ACTION, [PGUP], PRESENT))).unpack()[0]
    # KDE also answers with the key when another shortcut has it, so ask who really owns it.
    owner = call("action", GLib.Variant("(i)", (keys[0],))).unpack()[0] if any(keys) else []
    if owner[:2] != ACTION[:2]:
        print("The key is not ours. It belongs to:", " / ".join(owner[2:]) or "nobody", flush=True)
        os._exit(2)             # 2 = do not restart, see whisper-ptt-keys.service
    print("Our key:", hex(keys[0]), flush=True)


os.makedirs(DIR, mode=0o700, exist_ok=True)
write("ready")
session = Gio.bus_get_sync(Gio.BusType.SESSION)
session.signal_subscribe("org.kde.kglobalaccel", "org.kde.kglobalaccel.Component", None, None, None,
                         Gio.DBusSignalFlags.NONE, on_signal)
Gio.bus_watch_name_on_connection(session, "org.kde.kglobalaccel", Gio.BusNameWatcherFlags.NONE, register, None)
GLib.MainLoop().run()
