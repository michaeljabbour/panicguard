"""A stand-in Linux desktop. Reads the real tray menu over D-Bus and answers the real approval question."""
import json, os, shutil, subprocess, sys, tempfile, threading, time
import dbus, dbus.service, dbus.mainloop, dbus.mainloop.glib
from gi.repository import GLib

# No window can open here, so what TheGuard says goes to the desktop's own notifications.
for v in ("DISPLAY", "WAYLAND_DISPLAY"): os.environ.pop(v, None)
# Asking is done on a thread of its own, on connections that the loop never touches. Sharing one corrupts memory, and loses clicks.
G = os.path.abspath(sys.argv[1]); dbus.mainloop.glib.threads_init(); dbus.mainloop.glib.DBusGMainLoop(set_as_default=True); bus = dbus.SessionBus(); found, notes, say = [], [], ["yes"]; sys.stdout.reconfigure(line_buffering=True)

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
def agent(tool, reason, app="tgdummy"):
    m = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": {"app": app, "reason": reason}}})
    o = subprocess.run([G, "--mcp"], input=m + "\n", capture_output=True, text=True, timeout=150).stdout; return json.loads(json.loads(o)["result"]["content"][0]["text"])

class Apart:
    """A program that isn't this one's child and inherited nothing from it. An agent's own work can be held without asking, and this is the agent."""
    def __init__(self, path):
        subprocess.run(["env", "-i", "setsid", "-f", path, "-c", "import time; time.sleep(150)"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(0.5)
        self.pid = int(subprocess.run(["pgrep", "-n", "-x", os.path.basename(path)], capture_output=True, text=True, check=True).stdout)
    def kill(self):
        try: os.kill(self.pid, 9)
        except ProcessLookupError: pass

def test():
    d = "/tmp/tgdummy"; shutil.copy(os.path.realpath(sys.executable), d); p = Apart(d); time.sleep(1)
    state = lambda: open(f"/proc/{p.pid}/stat").read().rsplit(")", 1)[1].split()[0]
    guard = subprocess.Popen([G, "--guard", "--for", "25"], stdout=subprocess.PIPE, text=True)
    try:
        for _ in range(60):
            if found: break
            time.sleep(0.2)
        assert found, "no tray icon appeared"; time.sleep(3); name, path = found[0]
        other = dbus.SessionBus(private=True, mainloop=dbus.mainloop.NULL_MAIN_LOOP); get = lambda k: dbus.Interface(other.get_object(name, path), "org.freedesktop.DBus.Properties").Get("org.kde.StatusNotifierItem", k)
        _, root = dbus.Interface(other.get_object(name, get("Menu")), "com.canonical.dbusmenu").GetLayout(0, -1, dbus.Array([], "s")); l = [x for x in labels(root) if x[0]]
        print("THE MENU"); [print("   ", t, "" if on else "(information)") for t, on in l]; text = "\n".join(t for t, _ in l)
        for want in ["Your computer is", "Memory ", "Camera: not used today", "Microphone: ", "Look for New Versions", "Pause", "Earlier Today", "Quit TheGuard"]: assert want in text, want
        print("THE ANSWERS"); r = agent("pause_app", "A build needs\nthe room"); print("   ", notes[-1], r); assert r["status"] == "paused" and state() == "T"
        assert "wants to pause tgdummy" in notes[-1][0] and "needs the room" in notes[-1][1] and notes[-1][2] == ["yes", "Pause", "no", "Don\u2019t allow"]
        say[0] = "no"; r = agent("resume_app", "x"); print("   ", r); assert not r["ok"] and state() == "T"
        say[0] = "yes"; r = agent("resume_app", "x"); print("   ", r); assert r["status"] == "resumed" and state() != "T"
        say[0] = "no"; r = agent("pause_app", "x"); seen = len(notes); again = agent("pause_app", "please"); print("   ", again); assert not again["ok"] and len(notes) == seen and state() != "T", "no should be respected for a while"
        o = subprocess.run([G, "--pause", "tgdummy", "--json"], capture_output=True, text=True).stdout; assert json.loads(o)["status"] == "refused", "the command line must ask too"
        assert guard.wait(50) == 0 and "tray: True".lower() in guard.stdout.read().lower(); p.kill(); time.sleep(1); told(d); result[0] = 0; print("PASSED")
    finally: p.kill(); guard.kill(); os.unlink(d); GLib.idle_add(loop.quit)
def click(name, path, label):
    """Chooses a line of the real menu, as a person would."""
    other = dbus.SessionBus(private=True, mainloop=dbus.mainloop.NULL_MAIN_LOOP); props = dbus.Interface(other.get_object(name, path), "org.freedesktop.DBus.Properties"); menu = dbus.Interface(other.get_object(name, props.Get("org.kde.StatusNotifierItem", "Menu")), "com.canonical.dbusmenu")
    def find(n): return int(n[0]) if str(n[1].get("label", "")) == label else next((i for i in map(find, n[2]) if i is not None), None)
    i = find(menu.GetLayout(0, -1, dbus.Array([], "s"))[1]); assert i is not None, label; menu.Event(i, "clicked", dbus.Int32(0, variant_level=1), dbus.UInt32(0))
def until(what, f, secs=12):
    for _ in range(secs * 10):
        if f(): return
        time.sleep(0.1)
    print("WHAT WAS SAID"); [print("   ", n) for n in notes]; raise AssertionError(what)
def told(d):
    """The other way: agents may act, and the person is told, with one button that undoes it. Then quitting while something is held."""
    home = tempfile.mkdtemp(); os.environ["THEGUARD_FOLDER"] = home; e = "/tmp/tgother"; shutil.copy(d, e); found.clear(); notes.clear(); say[0] = "keep"
    p, q = Apart(d), Apart(e); state = lambda x: open(f"/proc/{x.pid}/stat").read().rsplit(")", 1)[1].split()[0]
    guard = subprocess.Popen([G, "--guard"], stdout=subprocess.PIPE, text=True)
    try:
        until("no tray icon", lambda: found); f = home + "/settings.json"; until("no settings", lambda: os.path.exists(f)); time.sleep(1); s = json.load(open(f)); s["agentsPause"] = "tell"; json.dump(s, open(f, "w"))
        until("an outside change should be noticed", lambda: any("changed from outside" in n[0] for n in notes)); print("CHANGED FROM OUTSIDE"); print("   ", notes[-1]); assert "Keep the change" in notes[-1][2]; until("the person kept it", lambda: json.load(open(f))["agentsPause"] == "tell"); time.sleep(2)
        say[0] = "resume"; r = agent("pause_app", "The tests need its memory"); print("TOLD"); print("   ", r); until("nobody was told", lambda: any("paused tgdummy" in n[0] for n in notes)); n = next(n for n in notes if "paused tgdummy" in n[0]); print("   ", n)
        assert r["status"] == "paused" and "tests need its memory" in n[1] and "Resume" in n[2]; until("one click should undo it", lambda: state(p) != "T"); r = agent("pause_app", "Again"); print("   ", r); assert r["status"] == "refused" and "Leave it alone" in r["message"] and state(p) != "T"
        say[0] = "no"; r = agent("pause_app", "This one then", "tgother"); print("   ", r); assert r["status"] == "paused" and state(q) == "T"; time.sleep(1.5); say[0] = "quit"; click(*found[0], "Quit TheGuard"); print("CLICKED, and TheGuard", "is running" if guard.poll() is None else "has gone"); until("it should ask before quitting", lambda: any(n[0] == "Quit TheGuard?" for n in notes)); print("QUITTING"); print("   ", notes[-1]); assert "tgother" in notes[-1][1]
        assert guard.wait(20) == 0 and state(q) != "T"
    finally: p.kill(); q.kill(); guard.kill(); os.unlink(e); shutil.rmtree(home, ignore_errors=True)
threading.Thread(target=test, daemon=True).start(); GLib.timeout_add_seconds(170, loop.quit); loop.run(); sys.stdout.flush(); os._exit(result[0])      # nothing is left to tidy
