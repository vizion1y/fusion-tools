# Fusion Live Save for DaVinci Resolve Studio on Windows (by vizion1y - coded with Claude)
#
# Resolve's Live Save stores edits on the timeline at once, but does not notice changes on the Fusion page. This wakes it
# up shortly after you stop working there, and Live Save then stores the Fusion changes too, without showing anything.
# Needs Live Save to be on (Preferences, User, Project Save and Load), as it is from the start.
#
# Install: put this file and fusion-live-save.scriptlib into
#   %APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts
# In Resolve's preferences, set System > General > "External scripting using" to Local. Then restart Resolve.
# Turn off: remove both files. For now only: livesaveoff() in Resolve's Console (Lua), livesaveon() brings it back.
# What it did is in %TEMP%\fusion-live-save.log.
#
# How it works: it sleeps until Windows reports a click or a key press in Resolve (only that there was one, never which key),
# waits until you pause, and then asks Resolve once whether the comp has changed. If so, it writes a small label into the
# timeline's third-party metadata: always the same one, seen by scripts only, not in the undo list. That is what wakes up
# Live Save, about two seconds later. It never does this while a mouse button is down, during playback or a render, while a
# dialog is open or while a project is being changed. Afterwards it checks that Resolve really took the comp along; if not,
# it tries a repair, and keeps trying quietly. Only when that has failed several times and changes have been unsaved for
# some minutes, a line above Resolve says so.
# (Saving like Ctrl+S would do as well, but shows a "saving" window each time while Resolve is in front.)
import ctypes
import os
import sys
import threading
import time
from ctypes import wintypes

# ---------------- settings ----------------
PAUSE = 3.0             # seconds without mouse or keyboard before it saves
LONGEST = 60.0          # after this long without such a pause ...
SHORT_PAUSE = 1.0       # ... this one is enough
RETRY = 60.0            # after a failed save it tries again by itself after this long, then after twice as long, ...
SLOWEST = 600.0         # ... but at least this often
FAILS = 3               # it says that saving fails after this many failed saves in a row ...
UNSAVED = 300.0         # ... and when changes have been unsaved for this long
AGAIN = 900.0           # still failing: say so again after this long
SETTLE = 20.0           # leave Resolve alone this long after a project was opened
WAIT = 4.0              # Live Save gets this long before the check whether the change was saved

NOTE = "Fusion Live Save could not save your last Fusion changes. Please press Ctrl+S."
LABEL = {"FusionLiveSave": "1"}
CLASS = "FusionLiveSaveHelper"
MODULES = os.path.join(os.environ.get("PROGRAMDATA", r"C:\ProgramData"),
                       r"Blackmagic Design\DaVinci Resolve\Support\Developer\Scripting\Modules")
LOG = os.path.join(os.environ.get("TEMP", "."), "fusion-live-save.log")
now = time.monotonic


def log(text):
    try:
        if os.path.exists(LOG) and os.path.getsize(LOG) > 200000:
            os.replace(LOG, LOG + ".old")
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + text + "\n")
    except OSError:
        pass


class LiveSave:
    """When to save. Everything it knows about Windows and Resolve comes from the two objects it gets."""

    def __init__(self, windows, resolve, clock=now, tell=lambda: None):
        self.w, self.r, self.clock, self.tell = windows, resolve, clock, tell
        self.told = None                        # when it last said that saving doesn't work
        self.fails, self.unsaved = 0, None      # failed saves in a row, and when the first one was
        self.first = self.last = None           # first and last input since the last look at the comp
        self.wait = 2.0
        self.tries = 0                          # how often it asked for a save since the last input
        self.title, self.since = None, clock()

    def touched(self):
        """a click or key press in Resolve -> seconds until step() is due"""
        t = self.clock()
        if self.first is None:
            self.first, self.wait = t, 2.0
        self.last, self.tries = t, 0
        return self.need(t)

    def need(self, t):
        return PAUSE if t - self.first < LONGEST else SHORT_PAUSE

    def later(self):
        self.wait, w = min(self.wait * 2, 30.0), self.wait
        return w

    def step(self):
        """-> seconds until the next step, None: nothing to do until touched()"""
        if self.first is None:
            return None
        t = self.clock()
        if self.w.button_down():
            return 0.5
        idle = t - self.last
        if self.w.in_front():
            idle = min(idle, self.w.idle())
        need = self.need(t)
        if idle < need:
            return max(need - idle, 0.05)
        title = self.w.title()                  # None: no main window, a dialog is open, or it doesn't answer
        if title is None:
            return self.later()
        if self.w.button_down():
            return 0.5
        if title != self.title:
            self.title, self.since = title, t
            self.fails, self.told = 0, None
        if " - " not in title:
            return self.later()
        if t - self.since < SETTLE:
            return SETTLE - (t - self.since)
        result = self.r.save(title.split(" - ", 1)[1], self.tries)
        if result == "asked":                   # look again whether it worked
            self.tries += 1
            return WAIT
        if result == "busy":
            return self.later()
        if result == "failed":
            if self.fails == 0:
                self.unsaved = t
            self.fails += 1
            if self.fails >= FAILS and t - self.unsaved >= UNSAVED and (self.told is None or t - self.told >= AGAIN):
                self.told = t
                self.tell()
            self.first, self.tries = t, 0       # try again by itself, or sooner after the next input
            return min(RETRY * 2 ** min(self.fails - 1, 9), SLOWEST)
        if result != "other page":              # saved, or nothing left to save
            self.fails, self.told = 0, None
        self.first = None                       # next look after the next input
        return None


class Resolve:
    """The part that talks to Resolve, only called while nobody touches it"""

    def __init__(self, quiet, in_front):
        self.app, self.quiet, self.in_front, self.asked = None, quiet, in_front, False

    def connect(self):
        if self.app is None:
            if MODULES not in sys.path:
                sys.path.append(MODULES)
            import DaVinciResolveScript as script
            self.app = script.scriptapp("Resolve")
        return self.app

    def save(self, title, tries):
        """tries: how often it was asked for since the last input. "asked": call again in a moment to see whether it worked"""
        try:
            return self.look(title, tries)
        except Exception as e:
            log("no answer from Resolve: %s: %s" % (type(e).__name__, e))
            self.app = None
            return "failed"

    def look(self, title, tries):
        app = self.connect()
        if app is None:
            log("Resolve does not let scripts in: set Preferences > System > General > External scripting using to Local")
            return "failed"
        page = app.GetCurrentPage()
        if page is None:                        # a dialog is open
            self.app = None
            return "busy"
        if page != "fusion":
            return "other page"
        comp = app.Fusion().GetCurrentComp()
        if comp is None:
            return "other page"
        asked, self.asked = self.asked, False
        if not self.changed(comp):
            if asked:
                log("%s: saved%s" % (title, " after renewing the mark" if tries == 2 else ""))
            return "saved" if asked else "clean"
        manager = app.GetProjectManager()
        project = manager.GetCurrentProject()
        name = project.GetName() if project else None
        if not name or name != title:
            return "busy"
        if name == "Untitled Project":          # not saved by hand yet: it has no name of its own
            return "clean"
        if comp.IsPlaying() or comp.IsRendering() or project.IsRenderingInProgress() or comp.GetAttrs().get("COMPB_Locked"):
            return "busy"
        if not self.quiet():
            return "busy"
        if tries == 1:
            # Resolve overlooks a change that arrives while a script talks to it. The comp then stays marked as changed, and
            # every save leaves it out. Setting the mark again from inside Fusion tells Resolve.
            log("%s: still marked as changed after the save, renewing the mark" % name)
            comp.Execute("comp:SetAttrs({COMPB_Modified = false}) comp:SetAttrs({COMPB_Modified = true})")
            time.sleep(1.0)
        if tries < 2:
            timeline = project.GetCurrentTimeline()
            item = timeline and timeline.GetMediaPoolItem()
            if item and item.SetThirdPartyMetadata(LABEL):
                self.asked = True
                return "asked"
            log("%s: could not write the label" % name)
        if not self.in_front():                 # in the background an ordinary save shows no window
            manager.SaveProject()
            time.sleep(0.5)
            if not self.changed(comp):
                log("%s: saved the ordinary way" % name)
                return "saved"
        log("%s: not saved, trying again later. Is Live Save on?" % name)
        return "failed"

    @staticmethod
    def changed(comp):
        return bool(comp.GetAttrs().get("COMPB_Modified"))


# ---------------- Windows ----------------
P, I, UI, LP, WP = ctypes.c_void_p, ctypes.c_int, ctypes.c_uint, ctypes.c_ssize_t, ctypes.c_size_t
WNDPROC = ctypes.WINFUNCTYPE(LP, P, UI, WP, LP)
ENUM = ctypes.WINFUNCTYPE(I, P, LP)
EVENT = ctypes.WINFUNCTYPE(None, P, wintypes.DWORD, P, wintypes.LONG, wintypes.LONG, wintypes.DWORD, wintypes.DWORD)


class WNDCLASS(ctypes.Structure):
    _fields_ = [("style", UI), ("proc", WNDPROC), ("a", I), ("b", I), ("instance", P), ("icon", P), ("cursor", P),
                ("brush", P), ("menu", ctypes.c_wchar_p), ("name", ctypes.c_wchar_p)]


class RAWDEVICE(ctypes.Structure):
    _fields_ = [("page", ctypes.c_ushort), ("usage", ctypes.c_ushort), ("flags", wintypes.DWORD), ("window", P)]


class GUITHREAD(ctypes.Structure):
    _fields_ = [("size", wintypes.DWORD), ("flags", wintypes.DWORD), ("active", P), ("focus", P), ("capture", P),
                ("menu", P), ("move", P), ("caret", P), ("rect", wintypes.RECT)]


class LASTINPUT(ctypes.Structure):
    _fields_ = [("size", UI), ("time", wintypes.DWORD)]


u, k = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("kernel32", use_last_error=True)
for _f, _r, _a in (
        (u.RegisterClassW, ctypes.c_ushort, [P]), (u.DefWindowProcW, LP, [P, UI, WP, LP]),
        (u.CreateWindowExW, P, [wintypes.DWORD, ctypes.c_wchar_p, ctypes.c_wchar_p, wintypes.DWORD] + [I] * 4 + [P] * 4),
        (u.FindWindowExW, P, [P, P, ctypes.c_wchar_p, ctypes.c_wchar_p]), (u.PostMessageW, I, [P, UI, WP, LP]),
        (u.GetMessageW, I, [P, P, UI, UI]), (u.DispatchMessageW, LP, [P]), (u.PostQuitMessage, None, [I]),
        (u.SetTimer, WP, [P, WP, UI, P]), (u.KillTimer, I, [P, WP]), (u.RegisterRawInputDevices, I, [P, UI, UI]),
        (u.SetWinEventHook, P, [wintypes.DWORD, wintypes.DWORD, P, EVENT, wintypes.DWORD, wintypes.DWORD, wintypes.DWORD]),
        (u.EnumWindows, I, [ENUM, LP]), (u.GetWindowTextW, I, [P, P, I]), (u.IsWindowVisible, I, [P]),
        (u.IsWindowEnabled, I, [P]), (u.GetWindow, P, [P, UI]), (u.GetForegroundWindow, P, []),
        (u.GetWindowThreadProcessId, wintypes.DWORD, [P, P]), (u.GetAsyncKeyState, ctypes.c_short, [I]),
        (u.GetLastInputInfo, I, [P]), (u.GetGUIThreadInfo, I, [wintypes.DWORD, P]), (u.GetWindowRect, I, [P, P]), (u.ShowWindow, I, [P, I]), (u.DestroyWindow, I, [P]), (u.SendMessageTimeoutW, LP, [P, UI, WP, LP, UI, UI, P]),
        (k.GetTickCount, wintypes.DWORD, []), (k.CreateMutexW, P, [P, I, ctypes.c_wchar_p]),
        (k.OpenProcess, P, [wintypes.DWORD, I, wintypes.DWORD]), (k.WaitForSingleObject, wintypes.DWORD, [P, wintypes.DWORD]),
        (k.GetModuleHandleW, P, [ctypes.c_wchar_p])):
    _f.restype, _f.argtypes = _r, _a


def pid_of(window):
    p = wintypes.DWORD()
    u.GetWindowThreadProcessId(window, ctypes.byref(p))
    return p.value


class Windows:
    def __init__(self, pid):
        self.pid, self.thread = pid, 0

    def button_down(self):
        if any(u.GetAsyncKeyState(b) & 0x8000 for b in (1, 2, 4)):
            return True
        g = GUITHREAD(ctypes.sizeof(GUITHREAD))         # also when Resolve holds on to the mouse, or to a pen, for a drag
        return bool(self.thread and u.GetGUIThreadInfo(self.thread, ctypes.byref(g)) and g.capture)

    def in_front(self):
        return pid_of(u.GetForegroundWindow()) == self.pid

    def idle(self):
        i = LASTINPUT(ctypes.sizeof(LASTINPUT), 0)
        u.GetLastInputInfo(ctypes.byref(i))
        return ((k.GetTickCount() - i.time) & 0xFFFFFFFF) / 1000.0

    def title(self):
        """title of Resolve's main window, None when Resolve should be left alone"""
        found = []

        def each(h, _):
            if pid_of(h) == self.pid and u.IsWindowVisible(h) and not u.GetWindow(h, 4):     # 4: its owner
                b = ctypes.create_unicode_buffer(512)
                u.GetWindowTextW(h, b, 512)
                if b.value.startswith("DaVinci Resolve"):
                    found.append((h, b.value))
            return 1
        u.EnumWindows(ENUM(each), 0)
        if len(found) != 1 or not u.IsWindowEnabled(found[0][0]):       # switched off: a dialog waits for an answer
            return None
        answer = P()
        if not u.SendMessageTimeoutW(found[0][0], 0, 0, 0, 2, 300, ctypes.byref(answer)):    # busy, loading for example
            return None
        self.thread = u.GetWindowThreadProcessId(found[0][0], None)
        return found[0][1]


def show_note(pid):
    """one line at the top of Resolve, never takes the focus and lies only above Resolve itself"""
    main_window = []

    def each(h, _):
        b = ctypes.create_unicode_buffer(64)
        u.GetWindowTextW(h, b, 64)
        if pid_of(h) == pid and u.IsWindowVisible(h) and not u.GetWindow(h, 4) and b.value.startswith("DaVinci Resolve"):
            main_window.append(h)
        return 1
    u.EnumWindows(ENUM(each), 0)
    if not main_window:
        return None
    r = wintypes.RECT()
    u.GetWindowRect(main_window[0], ctypes.byref(r))
    w = 560
    h = u.CreateWindowExW(0x08000080, "STATIC", NOTE, 0x80800201, (r.left + r.right - w) // 2, r.top + 80, w, 30,
                          main_window[0], None, None, None)
    u.SendMessageTimeoutW(h, 0x30, ctypes.windll.gdi32.GetStockObject(17), 0, 2, 300, None)      # Windows' normal font
    u.ShowWindow(h, 4)                          # visible, without the focus
    return h


def running():
    return u.FindWindowExW(P(-3), None, CLASS, None)


def main():
    if "--stop" in sys.argv:
        h = running()
        if h:
            u.PostMessageW(h, 0x10, 0, 0)
        return
    pid = int(sys.argv[sys.argv.index("--pid") + 1])
    ctypes.set_last_error(0)
    main.mutex = k.CreateMutexW(None, 0, CLASS + str(pid))
    if ctypes.get_last_error() == 183:          # already running for this Resolve
        return
    process = k.OpenProcess(0x100000, 0, pid)
    if not process:
        return

    def end():                                  # Resolve is gone: so is this
        k.WaitForSingleObject(process, 0xFFFFFFFF)
        log("Resolve has ended")
        os._exit(0)
    threading.Thread(target=end, daemon=True).start()

    windows = Windows(pid)
    auto = LiveSave(windows, Resolve(lambda: not windows.button_down() and (not windows.in_front() or windows.idle() >= SHORT_PAUSE),
                                     windows.in_front),
                    tell=lambda: note.append(show_note(pid)) or u.SetTimer(window, 2, 15000, None))
    note = []

    def due(seconds):
        if seconds is None:
            u.KillTimer(window, 1)
        else:
            u.SetTimer(window, 1, max(50, int(seconds * 1000)), None)

    def proc(h, message, a, b):
        if message == 0xFF:                     # WM_INPUT: some key, somewhere
            if windows.in_front():
                due(auto.touched())
        elif message == 0x113 and a == 2:       # the line has been there long enough
            u.KillTimer(h, 2)
            while note:
                u.DestroyWindow(note.pop() or None)
            return 0
        elif message == 0x113:                  # WM_TIMER
            u.KillTimer(h, 1)
            due(auto.step())
            return 0
        elif message == 0x10:                   # WM_CLOSE: livesaveoff()
            u.PostQuitMessage(0)
            return 0
        return u.DefWindowProcW(h, message, a, b)

    c = WNDCLASS()
    c.proc, c.name, c.instance = WNDPROC(proc), CLASS, k.GetModuleHandleW(None)
    u.RegisterClassW(ctypes.byref(c))
    window = u.CreateWindowExW(0, CLASS, CLASS, 0, 0, 0, 0, 0, P(-3), None, c.instance, None)
    keys = RAWDEVICE(1, 6, 0x100, window)       # keyboard, also while another window has the focus
    keyboard = u.RegisterRawInputDevices(ctypes.byref(keys), 1, ctypes.sizeof(keys))
    # 3 to 9: Resolve comes to the front, its menus open or close, a mouse button goes down or up in it
    event = EVENT(lambda *_: due(auto.touched()))
    mouse = u.SetWinEventHook(3, 9, None, event, pid, 0, 0)
    log("started for Resolve %d%s%s" % (pid, "" if keyboard else ", no keyboard signal", "" if mouse else ", no mouse signal"))
    message = wintypes.MSG()
    while u.GetMessageW(ctypes.byref(message), None, 0, 0) > 0:
        u.DispatchMessageW(ctypes.byref(message))
    log("switched off")


if __name__ == "__main__":
    main()
