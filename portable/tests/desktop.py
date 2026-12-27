"""A stand-in Linux desktop. Reads the real tray menu over D-Bus and answers the real approval question."""
import json, os, shutil, subprocess, sys, threading, time
import dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib

G = os.path.abspath(sys.argv[1]); dbus.mainloop.glib.DBusGMainLoop(set_as_default=True); bus = dbus.SessionBus(); found, notes, say = [], [], ["yes"]

class Watcher(dbus.service.Object):
    I = "org.kde.StatusNotifierWatcher"
    @dbus.service.method(I, in_signature="s", sender_keyword="s")
    def RegisterStatusNotifierItem(self, name, s=None): found.append((s, name if name.startswith("/") else "/StatusNotifierItem"))
    @dbus.service.method(I, in_signature="s")
    def RegisterStatusNotifierHost(self, _): pass
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, _, p): return {"IsStatusNotifierHostRegistered": True, "ProtocolVersion": 0}.get(p, dbus.Array([], "s"))
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, _): return {"IsStatusNotifierHostRegistered": True, "ProtocolVersion": 0}

class Notes(dbus.service.Object):
    I = "org.freedesktop.Notifications"
    @dbus.service.method(I, in_signature="susssasa{sv}i", out_signature="u")
    def Notify(self, app, rid, icon, title, body, actions, hints, timeout):
        n = len(notes) + 1; notes.append((str(title), str(body), [str(a) for a in actions]))
        if actions: GLib.timeout_add(500, lambda: (self.ActionInvoked(n, say[0]), self.NotificationClosed(n, 2)) and False)
        return n
    @dbus.service.method(I, out_signature="as")
    def GetCapabilities(self): return ["actions", "body"]
    @dbus.service.method(I, out_signature="ssss")
    def GetServerInformation(self): return ("test", "test", "1", "1.2")
    @dbus.service.method(I, in_signature="u")
    def CloseNotification(self, n): self.NotificationClosed(n, 3)
    @dbus.service.signal(I, signature="us")
    def ActionInvoked(self, n, a): pass
    @dbus.service.signal(I, signature="uu")
    def NotificationClosed(self, n, why): pass

keep = [dbus.service.BusName(Watcher.I, bus), dbus.service.BusName(Notes.I, bus)]; Watcher(bus, "/StatusNotifierWatcher"); Notes(bus, "/org/freedesktop/Notifications")
loop = GLib.MainLoop(); result = [1]

def labels(node):
    _, p, kids = node; yield (str(p.get("label", "")), bool(p.get("enabled", True)))
    for k in kids: yield from labels(k)
def agent(tool, reason):
    m = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": {"app": "tgdummy", "reason": reason}}})
    o = subprocess.run([G, "--mcp"], input=m + "\n", capture_output=True, text=True, timeout=70).stdout; return json.loads(json.loads(o)["result"]["content"][0]["text"])

def test():
    d = "/tmp/tgdummy"; shutil.copy(os.path.realpath(sys.executable), d); p = subprocess.Popen([d, "-c", "import time; time.sleep(120)"]); time.sleep(1)
    state = lambda: open(f"/proc/{p.pid}/stat").read().rsplit(")", 1)[1].split()[0]
    guard = subprocess.Popen([G, "--guard", "--for", "14"], stdout=subprocess.PIPE, text=True)
    try:
        for _ in range(60):
            if found: break
            time.sleep(0.2)
        assert found, "no tray icon appeared"; time.sleep(3); name, path = found[0]
        other = dbus.SessionBus(private=True); get = lambda k: dbus.Interface(other.get_object(name, path), "org.freedesktop.DBus.Properties").Get("org.kde.StatusNotifierItem", k)
        _, root = dbus.Interface(other.get_object(name, get("Menu")), "com.canonical.dbusmenu").GetLayout(0, -1, dbus.Array([], "s")); l = [x for x in labels(root) if x[0]]
        print("THE MENU"); [print("   ", t, "" if on else "(information)") for t, on in l]; text = "\n".join(t for t, _ in l)
        for want in ["Your computer is", "Memory ", "Camera: not used today", "Microphone: ", "Look for New Versions", "Pause", "Quit TheGuard"]: assert want in text, want
        print("THE ANSWERS"); r = agent("pause_app", "A build needs\nthe room"); print("   ", notes[-1], r); assert r["status"] == "paused" and state() == "T"
        assert "wants to pause tgdummy" in notes[-1][0] and "needs the room" in notes[-1][1] and notes[-1][2] == ["yes", "Pause", "no", "Don't Allow"]
        say[0] = "no"; r = agent("resume_app", "x"); print("   ", r); assert not r["ok"] and state() == "T"
        say[0] = "yes"; r = agent("resume_app", "x"); print("   ", r); assert r["status"] == "resumed" and state() != "T"
        say[0] = "no"; r = agent("pause_app", "x"); seen = len(notes); again = agent("pause_app", "please"); print("   ", again); assert not again["ok"] and len(notes) == seen and state() != "T", "no should be respected for a while"
        o = subprocess.run([G, "--pause", "tgdummy", "--json"], capture_output=True, text=True).stdout; assert json.loads(o)["status"] == "refused", "the command line must ask too"
        assert guard.wait(40) == 0 and "tray: True".lower() in guard.stdout.read().lower(); result[0] = 0; print("PASSED")
    finally: p.kill(); guard.kill(); os.unlink(d); GLib.idle_add(loop.quit)
threading.Thread(target=test, daemon=True).start(); GLib.timeout_add_seconds(100, loop.quit); loop.run(); sys.exit(result[0])
