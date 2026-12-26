# Spline Presets: easing presets as buttons in Fusion's Spline panel, DaVinci Resolve Studio on Windows (by vizion1y - coded with Claude)

# SETTING: where the buttons go. A change counts from the next start of Resolve. To switch at once, type presetsrow()
# in Resolve's Console (Workspace > Console, Lua): it changes this line, too. presetsrow(true) and presetsrow(false) say which.
#   False   bottom left in the Spline panel's list
#   True    in the row below the curves, in place of everything Fusion has there (its buttons, Time and Value).
#           When there are too many for the row, scroll it with the mouse wheel or the thin bar below them.
REPLACE_FUSION_ROW = False
# Shift+click a preset to apply it the other way round in time: an ease in becomes the matching ease out.
# Drag a preset to put it somewhere else. The order is saved, and it is the same in both places.
# PRESET FILES: your own presets are in presets.json in %APPDATA%\vizion1y-curvepresets. You can replace that file, or put
#   more preset files next to it under any name that ends with .json: the buttons show the presets of all of them, each
#   curve once, and follow a change at once. Only presets.json is ever written; remove a preset of another file and it is
#   only hidden. There is room for 14 own presets in the list and for 100 in the row.

# INSTALL (needs Resolve Studio, the free version can't run this)
#   1. Close Resolve. This was called Preset Buttons before. If you have that version, delete preset_buttons.py and
#      preset-buttons.scriptlib from the folder in step 2. Your own presets stay. The first versions also had a folder
#      called PresetButtons, in %APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion or in
#      C:\ProgramData\Blackmagic Design\DaVinci Resolve\Fusion: delete it, and Scripts\preset-buttons.scriptlib beside it.
#   2. Paste this into the address bar of the Explorer, and copy spline_presets.py and spline-presets.scriptlib into it:
#        %APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\Scripts
#   3. Start Resolve. Preferences > System > General: set "External scripting using" to "Local". Restart if you changed it.
#   The buttons appear in the Spline panel on the Fusion page, after a few seconds.
# TURN OFF FOR NOW: type presetsoff() in Resolve's Console (Workspace > Console, Lua). The buttons are back when Resolve
#   starts again, or with presetson().
# TURN OFF FOR GOOD: close Resolve and move spline-presets.scriptlib somewhere else. REMOVE: delete both files.
#   Your own presets are in %APPDATA%\vizion1y-curvepresets.
# GOOD TO KNOW: this relies on undocumented parts of Fusion and has only been run with Resolve Studio 21.1.1 on one PC.
#   Save your work and try it in an empty project first, also after every Resolve update.
#   If no buttons appear, VizionTools-buttons.log and VizionTools-qt.log in %TEMP% say what happened.
#
# This program runs next to Resolve and ends with it. It puts the buttons into the panel, sends them their list, and
# applies a curve when one is clicked. The .scriptlib starts it with the Python that comes with Resolve.
#   python spline_presets.py          start by hand (a second start does nothing)
#   python spline_presets.py --stop   takes the buttons out again and ends the running one
#
# This file has two halves: first the Python part, which runs outside Resolve, then three Lua texts that Resolve runs:
#   CURVES    reads and writes the curves, once for every click
#   BUTTONS   the buttons themselves
#   INSTALL   puts BUTTONS into Resolve, once
import os
import sys
# other scripts can lie in the same folder: never take one of them for a part of Python, and write nothing there
HERE = os.path.dirname(os.path.abspath(globals().get("__file__") or "spline_presets.py"))
sys.path[:] = [p for p in sys.path if os.path.abspath(p) != HERE]
sys.dont_write_bytecode = True
import ctypes
import hashlib
import json
import queue
import re
import threading
import time
from ctypes import wintypes

STORE = os.path.join(os.environ["APPDATA"], "vizion1y-curvepresets", "presets.json")
ICONS = os.path.join(os.path.dirname(STORE), "icons")      # always writable
LOG = os.path.join(os.environ["TEMP"], "VizionTools-buttons.log")
UI_CLASS, MY_CLASS = "VizionPresetsUi", "VizionPresetsHelper"

STOP = "--stop" in sys.argv
AUTOSTART = "--autostart" in sys.argv      # started by Resolve itself (spline-presets.scriptlib)


def log(*a):
    try:
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(time.strftime("%H:%M:%S ") + " ".join(str(x) for x in a) + "\n")
    except Exception:
        pass


# ---------------- windows ----------------
u = ctypes.WinDLL("user32", use_last_error=True)
k = ctypes.WinDLL("kernel32", use_last_error=True)
P, UI, WP, LP = ctypes.c_void_p, ctypes.c_uint, ctypes.c_size_t, ctypes.c_ssize_t
WNDPROC = ctypes.WINFUNCTYPE(LP, P, UI, WP, LP)
ENUM = ctypes.WINFUNCTYPE(ctypes.c_int, P, P)


class WNDCLASS(ctypes.Structure):
    _fields_ = [("style", UI), ("proc", WNDPROC), ("a", ctypes.c_int), ("b", ctypes.c_int), ("instance", P), ("icon", P),
                ("cursor", P), ("brush", P), ("menu", ctypes.c_wchar_p), ("name", ctypes.c_wchar_p)]


class COPYDATA(ctypes.Structure):
    _fields_ = [("kind", WP), ("size", wintypes.DWORD), ("data", ctypes.c_char_p)]


class INDATA(ctypes.Structure):       # the same, for reading what arrives
    _fields_ = [("kind", WP), ("size", wintypes.DWORD), ("data", P)]


for _f, _r, _a in (
        (u.FindWindowExW, P, [P, P, ctypes.c_wchar_p, ctypes.c_wchar_p]), (u.RegisterClassW, ctypes.c_ushort, [P]),
        (u.CreateWindowExW, P, [wintypes.DWORD, ctypes.c_wchar_p, ctypes.c_wchar_p, wintypes.DWORD] + [ctypes.c_int] * 4 + [P] * 4),
        (u.DefWindowProcW, LP, [P, UI, WP, LP]), (u.PostMessageW, ctypes.c_int, [P, UI, WP, LP]),
        (u.SendMessageTimeoutW, LP, [P, UI, WP, P, UI, UI, P]), (u.GetMessageW, ctypes.c_int, [P, P, UI, UI]),
        (u.DispatchMessageW, LP, [P]), (u.PostQuitMessage, None, [ctypes.c_int]), (u.DestroyWindow, ctypes.c_int, [P]),
        (k.CreateMutexW, P, [P, ctypes.c_int, ctypes.c_wchar_p]), (k.WaitForSingleObject, wintypes.DWORD, [P, wintypes.DWORD]),
        (k.OpenProcess, P, [wintypes.DWORD, ctypes.c_int, wintypes.DWORD]), (k.CloseHandle, ctypes.c_int, [P]),
        (k.FindFirstChangeNotificationW, P, [ctypes.c_wchar_p, ctypes.c_int, wintypes.DWORD]),
        (k.FindNextChangeNotification, ctypes.c_int, [P]), (k.FindCloseChangeNotification, ctypes.c_int, [P]),
        (u.GetWindowThreadProcessId, wintypes.DWORD, [P, P]), (k.GetModuleHandleW, P, [ctypes.c_wchar_p]),
        (u.IsWindow, ctypes.c_int, [P]), (u.IsWindowVisible, ctypes.c_int, [P]), (u.IsIconic, ctypes.c_int, [P]),
        (u.GetWindowRect, ctypes.c_int, [P, P]), (u.GetWindowTextW, ctypes.c_int, [P, P, ctypes.c_int]),
        (u.EnumWindows, ctypes.c_int, [ENUM, P]), (k.OpenProcess, P, [UI, ctypes.c_int, UI]),
        (k.QueryFullProcessImageNameW, ctypes.c_int, [P, UI, P, P]), (k.CloseHandle, ctypes.c_int, [P])):
    _f.restype, _f.argtypes = _r, _a
APP = 0x8000
ATTACH, STATUS, ANSWER, OFF, ROWS, KEYS = APP + 1, APP + 2, APP + 3, APP + 4, APP + 6, APP + 7     # to the buttons
CLICK, RIGHT, MOVE, LOST = APP + 1, APP + 2, APP + 3, APP + 4            # from them
WHO, ROW = APP + 5, APP + 6      # from another helper: whose are you? From presetsrow(): the setting was changed (1: on)


def message_window(cls, pid=None):
    """the first one of this class; with pid: the one of that program only"""
    h = u.FindWindowExW(P(-3), None, cls, None)
    while h and pid is not None and pid_of(h) != pid:
        h = u.FindWindowExW(P(-3), h, cls, None)
    return h


def pid_of(h):
    p = wintypes.DWORD()
    u.GetWindowThreadProcessId(h, ctypes.byref(p))
    return p.value


def send(h, msg, w=0, l=None, wait=3000):
    """-> the answer, or None when nobody answered"""
    r = ctypes.c_size_t()
    if not h or not u.SendMessageTimeoutW(h, msg, w, l, 2, wait, ctypes.byref(r)):   # 2: give up on a hanging window
        return None
    return r.value


def send_text(h, kind, text):
    b = text.encode("utf-8")
    d = COPYDATA(kind, len(b), b)
    return send(h, 0x4A, 0, ctypes.byref(d))


# ---------------- presets: x1, y1, x2, y2 like CSS cubic-bezier; own ones are kept in STORE ----------------
BUILTIN = [
    ("Linear", [0, 0, 1, 1]),
    ("Ease in", [0.5, 0, 0.9, 0.6]),
    ("Ease out", [0.1, 0.4, 0.5, 1]),
    ("Ease in-out", [0.65, 0, 0.35, 1]),
    ("Expo out", [0.16, 1, 0.3, 1]),
    ("Snap", [0.87, 0, 0.13, 1]),
    ("Overshoot", [0.34, 1.3, 0.64, 1]),
]
MAX_OWN = 14
SAME = 0.005      # plus: a curve is "already a preset" when all four values are this close to one (0.005 = 0.5 %)
MAX_ROW = 100      # own presets with REPLACE_FUSION_ROW: that row scrolls. In the list there is less room (max_own)
TWIN = 0.0005     # the same numbers, for reading the file and for bringing one back


def clean(c):
    """four numbers, x inside 0..1, y within reason, 3 decimals; None: not a curve"""
    if not isinstance(c, (list, tuple)) or len(c) != 4:
        return None
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) and abs(v) < 1e6 for v in c):
        return None
    r = [round(float(v), 3) + 0.0 for v in c]
    if not (0 <= r[0] <= 1 and 0 <= r[2] <= 1 and abs(r[1]) <= 10 and abs(r[3]) <= 10):
        return None
    return [int(v) if v == int(v) else v for v in r]


def clean_name(s):
    """a preset's name: one line, no odd spaces, at most 40 letters; anything else than a text is no name"""
    return " ".join("".join(x if x.isprintable() else " " for x in s).split())[:40].strip() if isinstance(s, str) else ""


def near_one(c, those):
    """is one of those the same curve?"""
    return any(all(abs(a - b) <= SAME + 1e-9 for a, b in zip(p, c)) for p in those)


def read_presets(path):
    """what is in a preset file; none there: no presets; None: can't be read or is something else"""
    name = os.path.basename(path)
    try:
        if path != STORE and os.path.getsize(path) > 1000000:
            log(name, "is too big for a preset file")
            return None
        with open(path, encoding="utf-8-sig") as f:
            j = json.load(f)
    except FileNotFoundError:
        return {"presets": []}
    except Exception as e:
        log(name, "can't be read:", repr(e))
        return None
    if not isinstance(j, dict) or j.get("version") != 1 or not isinstance(j.get("presets"), list):
        log(name, "has another format")
        return None
    return j


def other_files():
    """every other .json next to STORE, by name"""
    folder, name = os.path.split(STORE)
    try:
        there = sorted(os.listdir(folder), key=lambda n: (n.lower(), n))
    except OSError:
        return []
    return [os.path.join(folder, n) for n in there if n.lower().endswith(".json") and n.lower() != name.lower()]


def plain(text):
    """Qt takes a tooltip with <...> in it for a web page and would even load pictures; a name is only ever a text"""
    return text.replace("<", "<\u2060")


def inverse(c):
    """the same easing the other way round in time: an ease in becomes the matching ease out"""
    return [round(1 - v, 3) + 0.0 for v in (c[2], c[3], c[0], c[1])]


def curve_text(c):
    return ", ".join("%.2f" % v for v in c)


class Presets(object):
    def __init__(self):
        self.builtin = [(name, clean(c)) for name, c in BUILTIN]
        self.max_own = MAX_OWN
        self.own, self.names, self.removed, self.blocked = [], {}, None, False      # own: all that are not built in
        self.extra, self.known, self.hidden = [], [], []      # own ones shown from other files; all in those; removed ones of those
        self.seq = [c for _, c in self.builtin]      # all of them, the way they are shown; own: only the own ones, same order
        self.load()

    def load(self):
        """read again before every change: a file may have been changed, added or taken away meanwhile"""
        self.blocked = False
        j = read_presets(STORE)
        if j is None:
            self.blocked = True        # never write over a file that could not be read
            return
        own, names, at = [], {}, {}
        for n, p in enumerate(j["presets"]):
            c = clean(p.get("curve") if isinstance(p, dict) else None)
            if c is None or len(own) >= MAX_ROW:      # not max_own: the setting may have been on before
                self.blocked = True    # something in it this version does not know: show the good ones, write nothing
            elif not self.find(c, own, TWIN):
                own.append(c)
                at[n] = c
                if clean_name(p.get("name")):
                    names[tuple(c)] = clean_name(p.get("name"))
        # the other files: only read, and only what is not there yet. "hidden": what was removed here, their files keep it
        hidden = [c for c in map(clean, j["hidden"] if isinstance(j.get("hidden"), list) else []) if c]
        extra, known, room = [], [], MAX_ROW if REPLACE_FUSION_ROW else self.max_own
        for path in other_files():
            for p in (read_presets(path) or {"presets": []})["presets"]:
                c = clean(p.get("curve") if isinstance(p, dict) else None)
                if c is None:
                    continue
                known.append(c)
                if len(own) + len(extra) < room and not self.find(c, own + extra) and not near_one(c, hidden):
                    extra.append(c)
                    if clean_name(p.get("name")):
                        names[tuple(c)] = clean_name(p.get("name"))
        # "order", only there when it was changed: a built-in one by its name, an own one by its place in "presets", one
        # from another file by its numbers
        first = [c for _, c in self.builtin]
        for name, c in self.builtin:
            at[name] = c
        seq = []
        for x in j["order"] if isinstance(j.get("order"), list) else []:
            c = at.get(x) if isinstance(x, (int, str)) and not isinstance(x, bool) else clean(x)
            if c is not None and c not in seq and (c in first or c in own or c in extra):
                seq.append(c)
        for i, c in enumerate(first):              # whatever it does not mention: built-in ones at their usual place, the others last
            if c not in seq:
                seq.insert(i, c)
        seq += [c for c in own + extra if c not in seq]
        self.own, self.names, self.seq = [c for c in seq if c not in first], names, seq
        self.extra, self.known, self.hidden = extra, known, hidden

    def title(self, c):
        """an own preset's name, or its numbers when it has none"""
        return self.names.get(tuple(c)) or curve_text(c)

    def find(self, c, own=None, near=SAME):
        """the name of the preset this curve matches, or None"""
        for name, p in self.builtin + [(self.title(o), o) for o in (self.own if own is None else own)]:
            if all(abs(a - b) <= near + 1e-9 for a, b in zip(p, c)):
                return name
        return None

    def save(self, seq, extra=None, hidden=None):
        """extra: the ones that stay in their own file, the others are written; hidden: the ones not to show from there"""
        extra = [c for c in (self.extra if extra is None else extra) if c in seq]
        hidden = self.hidden if hidden is None else hidden
        first = [c for _, c in self.builtin]
        own = [c for c in seq if c not in first and c not in extra]
        def one(c):
            p = {"curve": c}
            if self.names.get(tuple(c)):
                p["name"] = self.names[tuple(c)]
            return "  " + json.dumps(p, separators=(",", ":"), ensure_ascii=False)
        order = ""
        if seq != first + own + extra:
            names = dict((tuple(c), name) for name, c in self.builtin)
            order = ', "order": ' + json.dumps([names[tuple(c)] if c in first else c if c in extra else own.index(c) for c in seq], ensure_ascii=False)
        if hidden:
            order += ', "hidden": ' + json.dumps(hidden)
        body = '{ "version": 1, "presets": [\n%s\n]%s }\n' % (",\n".join(one(c) for c in own), order)
        tmp = STORE + ".tmp"
        os.makedirs(os.path.dirname(STORE), exist_ok=True)
        for i in range(5):
            try:
                with open(tmp, "w", encoding="utf-8", newline="\n") as f:
                    f.write(body)
                os.replace(tmp, STORE)
                self.own, self.seq, self.extra, self.hidden = [c for c in seq if c not in first], seq, extra, hidden
                return True
            except Exception as e:
                if i == 4:
                    log("cannot save:", repr(e))
                time.sleep(0.025)
        return False

    def insert(self, curve, at=None, near=SAME, back=False):
        """-> (changed, text). back: one from another file that was removed and is shown again"""
        self.load()
        if self.blocked:
            return False, "presets.json can't be read right now"
        c = clean(curve)
        if c is None:
            return False, "This curve can't be a preset"
        same = self.find(c, near=near)
        if same:
            return False, "Already a preset: " + same
        most, back = MAX_ROW if REPLACE_FUSION_ROW else self.max_own, back and c in self.known
        if len(self.own) >= most:
            return False, "%d own presets is the limit. Right-click one to remove it" % most
        seq = list(self.seq)
        seq.insert(len(seq) if at is None else min(at, len(seq)), c)
        ok = self.save(seq, self.extra + [c] if back else None, [x for x in self.hidden if not near_one(c, [x])])
        return (True, "") if ok else (False, "The preset could not be saved")

    def remove(self, curve):
        self.load()
        if self.blocked or curve not in self.own:
            return False, "The change could not be saved"
        i, extra = self.seq.index(curve), curve in self.extra
        hidden = self.hidden + [curve] if near_one(curve, self.known) else None      # another file has it, too
        if not self.save(self.seq[:i] + self.seq[i + 1:], None, hidden):
            return False, "The change could not be saved"
        self.removed = (curve, i, self.names.pop(tuple(curve), None), extra)
        return True, "Removed (right-click plus to bring it back)"

    def restore(self):
        if not self.removed:
            return False, "Nothing to bring back"
        c, at, name, extra = self.removed
        ok, text = self.insert(c, at, TWIN, extra)
        if ok:
            self.removed = None
            if c in self.extra:
                self.load()            # its name comes from its file
            elif name:
                self.rename(c, name)
            text = "Brought back " + self.title(c)
        return ok, text

    def move(self, curve, to):
        """to its new place, 0: first"""
        self.load()
        if self.blocked or curve not in self.seq:
            return False, "The change could not be saved"
        seq = [c for c in self.seq if c != curve]
        seq.insert(max(0, to), curve)
        return (True, "") if self.save(seq) else (False, "The change could not be saved")

    def rename(self, curve, name):
        """an empty name: back to the numbers. One from another file becomes an own one, that file is never written"""
        self.load()
        if self.blocked or curve not in self.own:
            return False, "The change could not be saved"
        before = dict(self.names)
        self.names[tuple(curve)] = clean_name(name)
        if self.save(self.seq, [c for c in self.extra if c != curve]):
            return True, self.title(curve)
        self.names = before
        return False, "The change could not be saved"


# ---------------- look ----------------
def grey_ui():
    try:
        p = os.path.join(os.environ["APPDATA"], "Blackmagic Design", "DaVinci Resolve", "Preferences", "config.user.xml")
        with open(p, encoding="utf-8", errors="replace") as f:
            m = re.search(r"<IsGrayUserInterfaceEnabled>(true|false)<", f.read())
        return not m or m.group(1) == "true"
    except Exception:
        return True


GREY = grey_ui()


def fill(v):
    blue = 0 if GREY or v < 0x17 or v > 0x40 else 3 if v < 0x1D else 5 if v < 0x24 else 6
    return "#%02x%02x%02x" % (v, v, v + blue)


def ui_options():
    """what BUTTONS is told at its start: with the setting on, the colour of Fusion's row"""
    return ', [[{row="%s"}]]' % row_colour() if REPLACE_FUSION_ROW else ""


def row_colour():
    return fill(0x28)


def curve_path(c):
    x1, y1, x2, y2 = c
    lo, hi = 0.0, 1.0
    for i in range(1, 60):
        t = i / 60.0
        s = 1 - t
        y = 3 * s * s * t * y1 + 3 * s * t * t * y2 + t * t * t
        lo, hi = min(lo, y), max(hi, y)
    a = max(lo, -0.3)
    f = (min(hi, 1.3) - a) / (hi - lo) if lo < -0.3 or hi > 1.3 else 1.0
    off = a - lo * f if f < 1 else 0.0

    def pt(x, y):
        return "%.2f %.2f" % (6 + x * 16, 22 - (off + y * f) * 16)
    return "M%sC%s %s %s" % (pt(0, 0), pt(x1, y1), pt(x2, y2), pt(1, 1))


def icon(path, colour, opacity=1.0, width=1.6):
    """an SVG file Qt can use as a picture; named by its content, so a changed look never meets an old cached one"""
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="28" height="28" viewBox="0 0 28 28"><path d="%s" fill="none" stroke="%s" '
           'stroke-opacity="%s" stroke-width="%s" stroke-linecap="round"/></svg>' % (path, colour, opacity, width))
    p = os.path.join(ICONS, hashlib.md5(svg.encode()).hexdigest()[:12] + ".svg")
    if not os.path.isfile(p):
        os.makedirs(ICONS, exist_ok=True)
        with open(p, "w", encoding="utf-8") as f:
            f.write(svg)
    return p.replace("\\", "/")


def style(path, plus=False):
    w = 1.3 if plus else 1.6
    rest, over, down = icon(path, "#9a9a9a", 0.4 if plus else 1.0, w), icon(path, "#e0e0e0", 1.0, w), icon(path, "#e6e6e6", 1.0, w)
    return ('QPushButton{background-color:%s;background-image:url("%s");background-position:center;background-repeat:no-repeat;'
            'border:1px solid #1a1a1a;border-radius:7px;padding:0;margin:0;min-width:0;min-height:0}'
            'QPushButton:hover{background-color:%s;background-image:url("%s")}'
            'QPushButton:pressed{background-color:%s;background-image:url("%s")}' % (fill(0x21), rest, fill(0x30), over, fill(0x3A), down))


# ---------------- the Spline list's checkmarks ----------------
def parse_rows(text):
    """what BUTTONS sent -> (number, [(depth, state, text)]); state 2 checked, 1 partly, 0 not, -1 no checkmark"""
    lines = text.split("\n")
    rows = []
    for x in lines[1:]:
        d, s, t = x.split("\t", 2)
        rows.append((int(d), int(s), t.strip()))
    return int(lines[0]), rows


def checked_curves(comp, rows):
    """-> (names of the splines behind the checked rows, texts of checked rows whose curve was not found)
    A row below another one is an input of that row's node ("Size"), or of its modifier: "Center(Path1)" > "Displacement"."""
    parent, last = [], {}
    for i, (d, _, _) in enumerate(rows):
        parent.append(last.get(d - 1) if d else None)
        last[d] = i
    has_child = set(p for p in parent if p is not None)
    tools, inputs = {}, {}

    def tool_of(i):
        if i not in tools:
            text = rows[i][2]
            m = re.search(r"\(([^()]+)\)$", text) if parent[i] is not None else None
            tools[i] = (comp.FindTool(m.group(1)) if m else None) or comp.FindTool(text)
        return tools[i]

    def curves_of(i):          # [(label, spline name)] of the row's node, in Fusion's own order
        if i not in inputs:
            r = []
            t = tool_of(i)
            lst = (t.GetInputList() or {}) if t else {}
            for k in sorted(lst):
                o = lst[k].GetConnectedOutput()
                s = o.GetTool() if o else None
                if s and s.GetAttrs("TOOLS_RegID") == "BezierSpline":
                    r.append((" ".join(str(lst[k].GetAttrs("INPS_Name")).split()), s.GetAttrs("TOOLS_Name")))
            inputs[i] = r
        return inputs[i]

    names, lost = [], []
    for i, (_, state, text) in enumerate(rows):
        if state != 2 or parent[i] is None:
            continue
        label = " ".join(text.split())
        found = [n for lab, n in curves_of(parent[i]) if lab == label]
        twins = [j for j in range(len(rows)) if parent[j] == parent[i] and " ".join(rows[j][2].split()) == label]
        if len(found) == len(twins):
            found = [found[twins.index(i)]]
        elif len(found) != 1 or not all(rows[j][1] == 2 for j in twins):
            found = []                       # same name twice and no way to tell which one is checked
        if found:
            names += [n for n in found if n not in names]
        elif i not in has_child:
            lost.append(text)
    return names, lost


# ---------------- the keys selected in the Spline panel ----------------
def parse_keys(text):
    """what BUTTONS sent -> (number, {spline name: [times]}, what went wrong or None)"""
    lines = text.split("\n")
    keys = {}
    for x in lines[1:]:
        if x.startswith("!"):
            return int(lines[0]), {}, x[1:]
        name, t = x.rsplit("\t", 1)
        keys.setdefault(name, []).append(float(t))
    return int(lines[0]), keys, None


def usable_keys(comp, names, keys):
    """the selected keys on these curves -> [(name, time)]. Only curves with two or more keys, and only keys the curve really
    has: with none of them left CURVES would take the segment at the playhead instead."""
    r = []
    for n in names:
        s = comp.FindTool(n) if n in keys else None
        times = [t for t in (s.GetKeyFrames() or {}) if isinstance(t, (int, float))] if s else []
        if len(times) > 1:
            r += [(n, float(t)) for t in sorted(times) if any(abs(t - x) < 0.001 for x in keys[n])]
    return r


ONLY = "PresetButtons.Only"      # what CURVES gets: the checked curves: spline names, one per line
PICK = "PresetButtons.KFSel"     # and the selected keys: unix time, then "spline name|time" per line


# ---------------- Resolve and Fusion ----------------
# Resolve's own scripting module; needs "External scripting using: Local" in Resolve's preferences
MOD = r"C:\ProgramData\Blackmagic Design\DaVinci Resolve\Support\Developer\Scripting\Modules"
if MOD not in sys.path:
    sys.path.append(MOD)
VIEW = "Spline"
now = time.perf_counter
_win = {"hwnd": None, "pid": 0, "t": 0.0}
_exe = {}
_app = {"f": None}


def is_resolve(pid):
    if pid not in _exe:
        ok = False
        h = k.OpenProcess(0x1000, 0, pid)
        if h:
            buf, n = ctypes.create_unicode_buffer(1024), wintypes.DWORD(1024)
            if k.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(n)):
                ok = os.path.basename(buf.value).lower() == "resolve.exe"
            k.CloseHandle(h)
        _exe[pid] = ok
    return _exe[pid]


def is_resolve_running(pid):
    _exe.pop(pid, None)
    return is_resolve(pid)


def win_rect(h):
    rc = wintypes.RECT()
    if not h or not u.GetWindowRect(h, ctypes.byref(rc)):
        return None
    return (rc.left, rc.top, rc.right, rc.bottom)


def resolve_window():
    # the largest visible window titled "DaVinci Resolve..." that belongs to Resolve.exe (splash and project manager
    # carry the title too, a browser tab about Resolve as well); looked up again every 2 s
    h = _win["hwnd"]
    if h and now() - _win["t"] < 2.0 and u.IsWindow(h) and u.IsWindowVisible(h):
        return h
    found = []

    def cb(hh, _):
        if u.IsWindowVisible(hh):
            b = ctypes.create_unicode_buffer(64)
            u.GetWindowTextW(hh, b, 64)
            if b.value.startswith("DaVinci Resolve") and is_resolve(pid_of(hh)) and _win.get("only") in (None, pid_of(hh)):
                r = win_rect(hh)
                found.append(((r[2] - r[0]) * (r[3] - r[1]) if r else 0, hh))
        return 1
    u.EnumWindows(ENUM(cb), None)
    _win["t"] = now()
    # minimized it is tiny: as long as the known window still exists it stays the one
    if h and u.IsWindow(h) and u.IsWindowVisible(h) and u.IsIconic(h):
        return h
    _win["hwnd"] = max(found)[1] if found else None
    if found:
        _win["pid"] = pid_of(_win["hwnd"])
    return _win["hwnd"]


def connect():
    import DaVinciResolveScript as dvr
    r = dvr.scriptapp("Resolve")
    f = r.Fusion() if r else None
    return (r, f) if f else (None, None)


class View(object):
    """the Spline view through its own scripting connection. GetViewList() and full GetAttrs() tables are never freed
    by Fusion's Python bridge, so the view object is kept and only its four numbers are read, one by one."""

    def __init__(self):
        self.r = self.f = self.v = None
        self.ck, self.t = None, 0.0
        self.t_try = -99.0
        self.wait = 1.0

    def read(self):
        """-> (state, rect): state 'off' (no Resolve), 'page', 'nocomp', 'closed' or 'open'"""
        t = now()
        if self.f is None:
            if t - self.t_try < self.wait:
                return "off", None
            self.t_try = t
            self.r, self.f = connect()
            if self.f is None:
                self.wait = min(3.0, self.wait + 0.5)
                return "off", None
            self.wait = 1.0
        pg = self.r.GetCurrentPage()
        if pg != "fusion":
            if pg is None:
                self.drop()
            self.v = None
            return "page", None
        c = self.f.CurrentComp
        if c is None:
            # connected while Resolve was still starting, the Fusion object can stay without a comp: connect again
            if t - self.t_try > 2.0:
                self.drop()
            return "nocomp", None
        if not c.IsViewShowing(VIEW):
            self.v = None
            return "closed", None
        ck = (c.GetAttrs("COMPS_FileName") or "", c.GetAttrs("COMPS_Name") or "")
        if self.v is None or ck != self.ck or t - self.t > 5.0:
            self.v = (c.CurrentFrame.GetViewList() or {}).get(VIEW)
            self.ck, self.t = ck, t
        if self.v is None:
            return "closed", None
        a = [self.v.GetAttrs("VIEWN_" + k) for k in ("Left", "Top", "Right", "Bottom")]
        if not all(isinstance(x, (int, float)) for x in a):
            self.v = None
            return "closed", None
        return "open", (int(a[0]), int(a[1]), int(a[2]) + 1, int(a[3]) + 1)

    def drop(self):
        self.r = self.f = self.v = None


def run_script(cmd, curve=None):
    """runs CURVES in Resolve: 'apply' writes the curve, 'read' only reads the selected keys'.
    -> (fu, result, text): 'ok' / 'fail' as the script says, 'none' when it did not answer, 'fail' too without a comp
    (fu is None without a comp)"""
    fu = c = None
    for _ in range(2):   # once more with a new connection when the old one is dead (or never got a comp)
        try:
            fu = _app["f"]
            c = fu.CurrentComp if fu is not None else None
        except Exception:
            c = None
        if c is not None:
            break
        _app["f"] = connect()[1]
    if c is None:
        return None, "fail", "No Fusion composition is open"
    if curve:
        fu.SetData("PresetButtons.Curve", {1: float(curve[0]), 2: float(curve[1]), 3: float(curve[2]), 4: float(curve[3])})
    fu.SetData("PresetButtons.Result", None)
    fu.SetData("PresetButtons.Cmd", cmd)
    c.Execute(CURVES)
    end = now() + 3.0
    while now() < end:
        v = fu.GetData("PresetButtons.Result")
        if isinstance(v, str) and "|" in v:
            kind, text = v.split("|", 1)
            return fu, "ok" if kind.strip() == "ok" else "fail", text.strip()
        time.sleep(0.06)
    return fu, "none", ""


def apply(curve):
    """-> {result: 'ok' | 'fail' | 'none', text}"""
    _, res, text = run_script("apply", curve)
    return {"result": res, "text": text}


def four(v):
    """four finite numbers out of a Lua table or a list of texts, or None"""
    try:
        r = [float(v[i]) for i in (1, 2, 3, 4)] if isinstance(v, dict) else [float(x) for x in v]
    except Exception:
        return None
    return r if len(r) == 4 and all(x == x and abs(x) < 1e6 for x in r) else None


def read_curve():
    """the curve for a new preset -> {result: 'ok', curve, name} or {result: 'fail', text}"""
    fu, res, text = run_script("read")
    if fu is None:
        return {"result": "fail", "text": text}
    if res == "ok":
        nums, _, name = text.partition("|")
        c = four(nums.split(","))
        if c:
            name = name.strip()
            return {"result": "ok", "curve": c, "name": name[10:] if name.startswith("Read from ") else name}
        text = "The curve could not be read"
    return {"result": "fail", "text": text or "Fusion did not answer"}


# ---------------- the thread that does the work ----------------
class Helper(threading.Thread):
    daemon = True
    files, shown = False, None      # something changed in the presets' folder; the list the buttons have

    def __init__(self, presets, hwnd):
        threading.Thread.__init__(self)
        self.presets, self.hwnd = presets, hwnd
        self.view = View()
        self.q = queue.Queue()
        self.gen = 0
        self.ui = None
        self.items = []
        self.tries, self.next_try, self.attach_wait = 0, 0.0, 1.0
        self.pid, self.gone = 0, 0
        self.quiet, self.watching, self.over = False, False, False
        self.turned = False                # the setting was changed meanwhile, the buttons don't know yet
        if AUTOSTART and is_resolve_running(os.getppid()):
            self.pid = os.getppid()        # known before its window is there, so the helper also ends if Resolve never opens
            _win["only"] = self.pid      # never the window of an earlier Resolve that hangs
        self.asked, self.rows, self.keys = 0, None, None
        self.picked = []

    def buttons(self):
        """(tooltip, style) of every button, the plus last"""
        r, builtin = [], dict((tuple(c), name) for name, c in self.presets.builtin)
        for c in self.presets.seq:
            if tuple(c) in builtin:
                r.append((builtin[tuple(c)], style(curve_path(c))))
                continue
            name = self.presets.names.get(tuple(c), "")      # the third part makes it an own one: "=" and its name, for the text field
            tip = plain(name.replace("\\", "\u29f5")) or curve_text(c)
            r.append((tip, style(curve_path(c)), "=" + name))
        r.append(("Add the selected keys' curve as a preset\\nNo key selected: the checked curve at the playhead", style("M14 9V19M9 14H19", True)))
        return r

    def push(self):
        self.gen += 1
        self.items = list(self.presets.seq)
        lines = ["%d\t%d" % (self.gen, self.hwnd)] + ["\t".join(b) for b in self.buttons()]
        ok = send_text(self.ui, 1, "\n".join(lines)) == 1
        self.shown = (self.items, dict(self.presets.names)) if ok else None
        return ok

    def tip(self, i, text):
        if text:
            send_text(self.ui, 2, "%d\t%s" % (i, plain(text).replace("\n", " ").replace("\t", " ")))

    def watch_files(self):
        """Windows tells when a preset file is changed, added or taken away"""
        folder = os.path.dirname(STORE)
        os.makedirs(folder, exist_ok=True)
        n = k.FindFirstChangeNotificationW(folder, 0, 0x11)      # names and times of the files right in it
        if n is None or n == P(-1).value:
            log("the presets' folder can't be watched")
            return

        def wait():
            while k.WaitForSingleObject(n, 0xFFFFFFFF) == 0:
                time.sleep(0.3)                    # until it is written completely
                more = k.FindNextChangeNotification(n)      # first this, then reading: nothing is missed
                self.files = True
                self.q.put(None)
                if not more:
                    break                          # the folder itself is gone
            k.FindCloseChangeNotification(n)
        threading.Thread(target=wait, daemon=True).start()

    def read_files(self):
        self.files = False
        self.presets.load()
        if self.ui and self.shown != (self.presets.seq, self.presets.names):
            ok = self.push()
            self.files = not ok                    # not answered: once more in a second
            log("preset files changed,", len(self.presets.own), "own presets,", len(self.presets.extra), "of them from other files", "" if ok else "(not shown yet)")

    def watch(self):
        """Windows tells when Resolve has ended"""
        p = k.OpenProcess(0x100000, 0, self.pid)      # SYNCHRONIZE
        if not p:
            return
        self.watching = True

        def wait():
            k.WaitForSingleObject(p, 0xFFFFFFFF)
            self.over = True
            self.q.put(None)
        threading.Thread(target=wait, daemon=True).start()

    # puts the buttons in, and again when Fusion's whole page was built anew
    def look(self):
        self.quiet = False
        h = resolve_window()
        if h:
            self.pid, self.gone = pid_of(h), 0
        elif self.pid and not is_resolve_running(self.pid):
            self.gone += 1
            if self.gone > 1:
                return False
        if self.pid and not self.watching:
            self.watch()
        if not h:
            return True
        ui = message_window(UI_CLASS, self.pid)
        if not ui:
            self.ui = None
            now = time.time()
            if self.tries >= 1:        # only once: if it went wrong, trying again could make it worse
                if now < self.next_try:
                    return True        # Resolve is busy while it starts: they can still come
                log("the buttons could not be put in, giving up")
                return False
            if now < self.next_try or self.view.read()[0] not in ("open", "closed"):      # closed is fine: ready before it is opened
                return True
            self.tries += 1
            self.next_try = now + 90
            self.turned = False
            log("install, window", h)
            self.view.f.Execute(install_text(int(h)))
            for _ in range(40):
                time.sleep(0.05)
                ui = message_window(UI_CLASS, self.pid)
                if ui:
                    break
            else:
                log("no answer from INSTALL")
                return True
        if ui != self.ui:
            self.ui, self.next_try = ui, 0.0
            log("list sent", self.push())
        self.follow()
        return True

    def follow(self):
        """Each comp has its own Spline panel. As soon as one is known, buttons.lua hears from Qt when a comp is opened or closed
        (8), and the helper sleeps until a click, a message (LOST) or the end of Resolve. Before that, or should a Resolve
        version have no such signal, it asks for a search now and then."""
        ui = self.ui
        if not ui:
            return
        if self.turned:
            self.turned = send_text(ui, 7, row_colour() if REPLACE_FUSION_ROW else "") != 1
        s = send(ui, STATUS)
        if s is None:
            return
        if s & 8:
            self.quiet, self.attach_wait = not self.turned, 1.0
        elif s & 1:
            self.attach_wait = 1.0
            if time.time() >= self.next_try:
                self.next_try = time.time() + 5
                send(ui, ATTACH)
        elif self.view.read()[0] not in ("open", "closed"):
            self.next_try, self.attach_wait = 0.0, 1.0
        elif time.time() >= self.next_try:
            t = time.time()
            r = send(ui, ATTACH)
            log("attach", r, "%.0f ms" % ((time.time() - t) * 1000), "status", send(ui, STATUS))
            self.next_try = time.time() + (0 if r else self.attach_wait)
            self.attach_wait = min(15.0, self.attach_wait * 2)
            self.quiet = bool((send(ui, STATUS) or 0) & 8) and not self.turned

    def only_checked_failed(self):
        self.why = self.only_checked()
        return self.why is not None

    def only_checked(self):
        """tells CURVES which curves and keys count -> what is in the way, or None"""
        self.asked, self.rows, self.picked = self.asked + 1, None, []
        if send(self.ui, ROWS, self.asked) != 1 or not self.rows or self.rows[0] != self.asked:
            return "The list could not be read"
        rows = self.rows[1]
        if not any(s == 2 for _, s, _ in rows):
            log("nothing checked:", rows[:12])
            return "Check a curve in the list first"
        fu = self.view.f
        comp = fu.CurrentComp if fu is not None else None
        if comp is None:
            return "No Fusion composition is open"
        names, lost = checked_curves(comp, rows)
        if lost:
            log("no curve found for", lost, "in", rows[:40])
        if not names:
            return "The checked curve could not be found" if lost else "Check a curve in the list first"
        self.keys = None
        if send(self.ui, KEYS, self.asked) != 1 or not self.keys or self.keys[0] != self.asked:
            return "The selected keyframes could not be read"
        _, keys, wrong = self.keys
        if wrong:
            log("selected keys:", wrong)
            return "The selected keyframes could not be read"
        picked = usable_keys(comp, names, keys)
        if keys and not picked:        # something is selected, but not there: never change other keys instead
            log("no usable key selected:", keys, "checked:", names)
            return "The selected keyframes are not on a checked curve"
        self.picked = picked
        fu.SetData(ONLY, "\n".join(names))
        # no key selected: no list, and CURVES takes the checked curves at the playhead
        fu.SetData(PICK, "%d\n%s" % (time.time(), "\n".join("%s|%.10g" % p for p in picked)) if picked else None)
        return None

    def keep_selection(self):
        """Fusion drops the selection when a curve had to be written as a whole. Put it back: with nothing selected the next
        preset would change the part at the playhead instead."""
        if not self.picked:
            return
        self.asked, self.keys = self.asked + 1, None
        if send(self.ui, KEYS, self.asked) != 1 or not self.keys or self.keys[2]:
            return
        there = self.keys[1]
        gone = [(n, t) for n, t in self.picked if not any(abs(t - x) < 0.001 for x in there.get(n, []))]
        if gone:
            r = send_text(self.ui, 5, "\n".join("%s\t%.10g" % p for p in gone))
            log("selection was dropped, put back", (r or 1) - 1, "of", len(gone))

    def forget_keys(self):
        """the list of keys is for one click only: nothing else may find it afterwards"""
        try:
            fu = self.view.f
            if fu is not None:
                fu.SetData(PICK, None)
                fu.SetData(ONLY, None)
        except Exception as e:
            log("forget:", repr(e))

    def clicked(self, right, i, gen, name=None, to=None, shift=False):
        if gen != self.gen or not 1 <= i <= len(self.items) + 1:
            return
        plus = i == len(self.items) + 1
        if to is not None:                 # dragged to another place
            if plus or not 1 <= to <= len(self.items):
                return
            changed, text = self.presets.move(self.items[i - 1], to - 1)
            log("move", i, "to", to, "ok" if changed else "not done " + text)
            self.push()                    # also when it failed: the buttons show the saved order again
            self.tip(i, text)
            return
        own = not plus and self.items[i - 1] in self.presets.own
        text, changed, ok = "", False, False
        t = time.time()
        if right and not plus and not own:
            return
        send(self.ui, ANSWER, i, P(1))
        try:
            if name is not None:
                if own:
                    changed, text = self.presets.rename(self.items[i - 1], name)
            elif right:
                changed, text = self.presets.restore() if plus else self.presets.remove(self.items[i - 1])
            elif self.only_checked_failed():
                text = self.why
            elif plus:
                r = read_curve()
                if r["result"] != "ok":
                    text = r.get("text") or "Resolve did not answer"
                else:
                    changed, text = self.presets.insert(r["curve"])
                    if changed:
                        text = "Saved " + curve_text(clean(r["curve"]))
                        text += " from " + r["name"] if r.get("name") else ""
            else:
                r = apply(inverse(self.items[i - 1]) if shift else self.items[i - 1])
                ok = r["result"] == "ok"
                text = "" if ok else r.get("text") or "Fusion did not answer"
        except Exception as e:
            log("click:", repr(e))
            _app["f"] = None
            text = "Resolve did not answer"
        if not right:
            self.forget_keys()
        log("rename" if name is not None else "right" if right else "shift" if shift else "left", i, "ok" if ok or changed else "not done", text, "%.0f ms" % ((time.time() - t) * 1000))
        if ok:
            time.sleep(0.15)          # long enough to be seen
            self.keep_selection()
        send(self.ui, ANSWER, 0, None)
        if changed:
            self.push()
            i = min(i, len(self.items) + 1) if right and not plus else len(self.items) + 1      # renamed or removed: stay there
        self.tip(i, text)

    def run(self):
        while True:
            try:
                m = self.q.get(timeout=None if self.quiet and self.watching and not self.files else 1.0)      # None: until something comes
                while m and not m[0] and not self.q.empty():      # of several quick left clicks only the last one counts
                    m = self.q.get() or m
                if m:
                    self.clicked(*m)
            except queue.Empty:
                pass
            except Exception as e:
                log("click failed:", repr(e))
            try:
                if self.files:
                    self.read_files()
            except Exception as e:
                log("preset files:", repr(e))
            if self.over:
                break
            try:
                if not self.look():
                    break
            except Exception as e:
                log("look failed:", repr(e))
                self.view.drop()
        u.PostMessageW(self.hwnd, 0x10, 0, 0)


def only_one():
    """-> True: no other helper runs. Windows keeps this mark until this program ends"""
    ctypes.set_last_error(0)
    m = k.CreateMutexW(None, 0, MY_CLASS)
    if ctypes.get_last_error() != 183:      # 183: somebody else already has it
        return True
    k.CloseHandle(m)
    return False


def take_over(other):
    """After quitting or a crash Resolve can stay in memory for minutes, and its helper waits for it. When Resolve starts
    again meanwhile, the new helper sends that one away. -> True: it is gone"""
    whose = send(other, WHO)
    if not AUTOSTART or not whose or whose == os.getppid():
        return False
    p = k.OpenProcess(0x100000, 0, pid_of(other))
    u.PostMessageW(other, 0x10, 0, 0)
    ended = not p or k.WaitForSingleObject(p, 15000) == 0
    if p:
        k.CloseHandle(p)
    log("an earlier Resolve is still in memory, its helper", "has ended" if ended else "does not end")
    return ended and only_one()


def install_text(hwnd):
    """the Lua text Fusion runs once: INSTALL with BUTTONS and Resolve's window as its arguments"""
    return "(function(...)\n%s\nend)([=====[\n%s]=====], %d%s)" % (INSTALL, BUTTONS, hwnd, ui_options())


def main():
    other = message_window(MY_CLASS)
    if STOP:
        ui = message_window(UI_CLASS)
        print("buttons:", "taken out" if ui and send(ui, OFF) else "none", "| helper:", "stopped" if other else "not running")
        if other:
            u.PostMessageW(other, 0x10, 0, 0)
        return
    if (not only_one() or other) and not (other and take_over(other)):
        print("already running")
        return
    if os.path.isfile(LOG) and os.path.getsize(LOG) > 200000:
        os.remove(LOG)
    log("start, python", sys.version.split()[0], "pid", os.getpid())
    helper = [None]

    def proc(h, m, w, l):
        global REPLACE_FUSION_ROW
        if m == MOVE and helper[0]:
            helper[0].q.put((True, int(w) & 0xFFFF, int(l), None, int(w) >> 16))
            return 1
        if m == ROW and helper[0]:
            REPLACE_FUSION_ROW = bool(w)
            helper[0].turned = helper[0].files = True      # files: the row has room for more of them
            helper[0].q.put(None)
            return 1
        if m == WHO:
            return helper[0].pid if helper[0] else 0
        if m == LOST and helper[0]:
            helper[0].next_try = time.time() + 5      # a project may just be closing: leave Resolve alone meanwhile
            helper[0].q.put(None)
            return 1
        if m in (CLICK, RIGHT):
            if helper[0]:
                helper[0].q.put((m == RIGHT, int(w) & 0xFFFF, int(l), None, None, int(w) >> 16 == 1))      # 1: with Shift
            return 1
        if m == 0x4A and helper[0]:
            d = ctypes.cast(ctypes.c_void_p(l), ctypes.POINTER(INDATA)).contents
            if d.kind not in (3, 4, 6):
                return 0
            try:
                text = ctypes.string_at(d.data, d.size).decode("utf-8", "replace")
                if d.kind == 3:
                    helper[0].rows = parse_rows(text)
                elif d.kind == 6:
                    i, gen, name = text.split("\t", 2)
                    helper[0].q.put((True, int(i), int(gen), name))
                else:
                    helper[0].keys = parse_keys(text)
                return 1
            except Exception as e:
                log("message from the buttons:", repr(e))
                return 0
        if m == 0x10:
            u.DestroyWindow(h)
            return 0
        if m == 2:
            u.PostQuitMessage(0)
            return 0
        return u.DefWindowProcW(h, m, w, l)
    cb = WNDPROC(proc)
    c = WNDCLASS(proc=cb, instance=k.GetModuleHandleW(None), name=MY_CLASS)
    u.RegisterClassW(ctypes.byref(c))
    hwnd = u.CreateWindowExW(0, MY_CLASS, "Vizion Tools preset helper", 0, 0, 0, 0, 0, P(-3), None, c.instance, None)
    time.sleep(1.0)      # an older version doesn't know the mutex: when both start at the same moment, that one stays
    w = u.FindWindowExW(P(-3), None, MY_CLASS, None)
    while w and pid_of(w) == os.getpid():
        w = u.FindWindowExW(P(-3), w, MY_CLASS, None)
    if w:
        log("another version is already running, this one ends")
        return
    helper[0] = Helper(Presets(), hwnd)
    helper[0].watch_files()
    helper[0].start()
    msg = (ctypes.c_byte * 64)()
    while u.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
        u.DispatchMessageW(ctypes.byref(msg))
    ui = message_window(UI_CLASS, helper[0].pid or None)      # no buttons without somebody who listens
    if ui:
        send(ui, OFF)
    log("end")
    os._exit(0)


# ====================================================================================================================
# The Lua texts
# ====================================================================================================================

CURVES = r'''
-- Spline Presets, buttons in Fusion's Spline panel: reads and writes the curves (by vizion1y - coded with Claude).
-- Runs in Resolve for every click. The curve is written as ordinary Bezier handles on the two
-- keyframes of each segment: no expressions, no baked frames, no extra keyframes.
local fu = fu or fusion or bmd.scriptapp("Fusion")
local now = function() return (bmd.gettime and bmd.gettime()) or os.clock() end
local function log() end

local EPS = 1e-4

local function sortedTimes(k)
	local ts = {}
	for t, v in pairs(k) do
		if type(t) == "number" and type(v) == "table" and type(v[1]) == "number" then ts[#ts + 1] = t end
	end
	table.sort(ts)
	return ts
end

-- the visible (node view) tools a curve ends up driving, through hidden modifiers such as Path or XY Path
local function ownersOf(tool, depth, found)
	found = found or {}
	depth = depth or 0
	if depth > 4 then return found end
	local outs = tool:GetOutputList()
	for _, o in pairs(outs or {}) do
		local ins = o:GetConnectedInputs()
		for _, inp in pairs(ins or {}) do
			local t = inp:GetTool()
			if t then
				local a = t:GetAttrs()
				if a.TOOLB_Visible == false then ownersOf(t, depth + 1, found) else found[a.TOOLS_Name] = true end
			end
		end
	end
	return found
end

-- every BezierSpline in the comp with the visible tools it drives: { tool =, name =, owners = { [toolName] = true } }
-- Walking them costs a round trip per call, so the list is kept for 2 seconds; fresh = true always rebuilds it.
local splineCache = nil                                      -- { id = comp identity, at = time, list = {...} }
local function dropSplineIndex() splineCache = nil end
local function splineIndex(comp, fresh)
	local id = tostring(comp:GetAttrs().COMPS_Name) .. "|" .. tostring(comp)
	if not fresh and splineCache and splineCache.id == id and now() - splineCache.at < 2 then return splineCache.list end
	local list = {}
	for _, sp in pairs(comp:GetToolList(false, "BezierSpline") or {}) do
		list[#list + 1] = { tool = sp, name = sp.Name, owners = ownersOf(sp) }
	end
	splineCache = { id = id, at = now(), list = list }
	return list
end

local function selectedToolNames(comp)
	local names, n = {}, 0
	for _, t in pairs(comp:GetToolList(true) or {}) do
		local a = t:GetAttrs()
		if a.TOOLS_RegID == "BezierSpline" then names["\0" .. a.TOOLS_Name] = true else names[a.TOOLS_Name] = true end
		n = n + 1
	end
	if n == 0 and comp.ActiveTool then names[comp.ActiveTool.Name] = true; n = 1 end
	return names, n
end

-- the selected keyframes, handed over as "unixtime\ncurve|time\ncurve|time" (valid for 8 s)
local function panelSelection()
	local raw = fu:GetData("PresetButtons.KFSel")
	if type(raw) == "string" and raw ~= "" then
		local stamp, rest = raw:match("^(%d+)\n(.*)$")
		if stamp and math.abs(os.time() - tonumber(stamp)) <= 8 then
			local by, n = {}, 0
			for line in rest:gmatch("[^\n]+") do
				local s, t = line:match("^(.*)|([%-%d%.eE]+)$")
				if s and tonumber(t) then by[s] = by[s] or {}; table.insert(by[s], tonumber(t)); n = n + 1 end
			end
			if n > 0 then return by, n end
		end
	end

end

-- scope: 1 = auto, 2 = segment at playhead, 3 = all segments of the selected nodes
-- fresh: true = look every spline up again instead of using the 2 second list (see splineIndex)
-- returns list of { spline = tool, name = string, segs = { {a, b}, ... } }, a short description, and the source used
local function collectTargets(comp, scope, fresh)
	local targets = {}
	local nseg = 0
	local function add(spline, name, segs)
		if #segs > 0 then targets[#targets + 1] = { spline = spline, name = name, segs = segs }; nseg = nseg + #segs end
	end

	local by, nsel = nil, 0
	if scope == 1 then by, nsel = panelSelection() end
	if by then
		for name, times in pairs(by) do
			local sp = comp:FindTool(name)
			if sp and sp:GetAttrs().TOOLS_RegID == "BezierSpline" then
				local ts = sortedTimes(sp:GetKeyFrames())
				local isSel = {}
				for i, t in ipairs(ts) do
					for _, st in ipairs(times) do if math.abs(st - t) < EPS then isSel[i] = true; break end end
				end
				local segs, used = {}, {}
				for i = 1, #ts - 1 do
					if isSel[i] and isSel[i + 1] then segs[#segs + 1] = { ts[i], ts[i + 1] }; used[i] = true; used[i + 1] = true end
				end
				-- a key selected on its own: ease the segment that leaves it (or, on the last key, the one that arrives)
				for i = 1, #ts do
					if isSel[i] and not used[i] then
						if ts[i + 1] then segs[#segs + 1] = { ts[i], ts[i + 1] } elseif ts[i - 1] and not isSel[i - 1] then segs[#segs + 1] = { ts[i - 1], ts[i] } end
					end
				end
				add(sp, name, segs)
			end
		end
		if #targets > 0 then
			return targets, string.format("Selected keyframes: %d segment%s on %d curve%s", nseg, nseg == 1 and "" or "s", #targets, #targets == 1 and "" or "s"), "panel"
		end
	end

	local sel, n = selectedToolNames(comp)
	if n == 0 then return targets, "Select a node first", "none" end
	local t = comp.CurrentTime
	local whole = (scope == 3)
	for _, item in ipairs(splineIndex(comp, fresh)) do
		local sp, name = item.tool, item.name
		local hit = sel["\0" .. name]
		if not hit then for o in pairs(item.owners) do if sel[o] then hit = true; break end end end
		if hit then
			local ts = sortedTimes(sp:GetKeyFrames() or {})      -- a listed spline may have been deleted since
			local segs = {}
			if whole then
				for i = 1, #ts - 1 do segs[#segs + 1] = { ts[i], ts[i + 1] } end
			else
				for i = 1, #ts - 1 do
					if (t >= ts[i] - EPS and t < ts[i + 1] - EPS) or (i == #ts - 1 and math.abs(t - ts[i + 1]) < EPS) then segs[#segs + 1] = { ts[i], ts[i + 1] }; break end
				end
			end
			add(sp, name, segs)
		end
	end
	if #targets == 0 then
		return targets, whole and "The selected nodes have no keyframes" or "No keyframe segment under the playhead on the selected nodes", "nodes"
	end
	local what = whole and "all segments" or ("segment at frame " .. tostring(math.floor(t + 0.5)))
	return targets, string.format("Selected nodes: %s, %d curve%s", what, #targets, #targets == 1 and "" or "s"), "nodes"
end

--[[ Writing handles.
Handles in Get/SetKeyFrames are offsets from their key: RH = { +dt, dv }, LH = { -dt, dv }.
Fusion recalculates the previous key's right handle whenever a key is written, so keys are written
one at a time from the last one back to the first key of the curve, each with its value and both handles.
First a merge write: that is the only kind that is safe on a Path's Displacement curve, where keys are tied
to path points. On some ordinary curves Fusion recalculates the facing handle of BOTH neighbours of a written
key, so the two handles of a segment undo each other whatever the order (seen on a curve whose key was moved
in the editor; nothing in the stored settings tells such a curve apart). The handles are therefore read back,
and where they did not stick an ordinary curve is written once more as a whole in replace mode, which keeps
every handle. Tested on Resolve Studio 21.1.1.]]

-- flags of the curve's keys (Linear, StepIn, LockedY ...): only the stored settings have them
local function keyFlags(sp)
	local r, locked = {}, false
	pcall(function()
		local name = sp:GetAttrs().TOOLS_Name
		local st = sp:SaveSettings()
		local kf = st and st.Tools and st.Tools[name] and st.Tools[name].KeyFrames or {}
		for t, e in pairs(kf) do
			if type(t) == "number" and type(e) == "table" and type(e.Flags) == "table" then
				r[t] = e.Flags
				if e.Flags.LockedY then locked = true end
			end
		end
	end)
	return r, locked
end
-- a Path's Displacement curve: its keys are tied to the path's points, never rewrite it as a whole
local function isPathCurve(sp)
	local yes = false
	pcall(function()
		local o = sp:FindMainOutput(1)
		for _, inp in pairs(o:GetConnectedInputs() or {}) do
			local t = inp:GetTool()
			if t and t:GetAttrs().TOOLS_RegID == "PolyPath" then yes = true end
		end
	end)
	return yes
end

-- k: the curve's keys if the caller already has them (a live drag reads them once); quick: skip the check afterwards;
-- memo: a table the caller keeps per curve during a live drag (remembers that this curve needs the replace write)
local function writeSpline(sp, segs, c, k, quick, memo)
	k = k or sp:GetKeyFrames()
	local ts = sortedTimes(k)
	if #ts < 2 then return 0 end
	local want, last, n = {}, nil, 0
	for _, s in ipairs(segs) do
		local a, b = s[1], s[2]
		local ka, kb = k[a], k[b]
		if ka and kb then
			local dt, dv = b - a, kb[1] - ka[1]
			want[a] = want[a] or {}; want[b] = want[b] or {}
			want[a].RH = { c[1] * dt, c[2] * dv }
			want[b].LH = { (c[3] - 1) * dt, (c[4] - 1) * dv }
			if not last or b > last then last = b end
			n = n + 1
		end
	end
	if not last then return 0 end
	local function chain()
		for i = #ts, 1, -1 do
			local t = ts[i]
			if t <= last + EPS then
				local key, w = k[t], want[t] or {}
				local e = { [1] = key[1] }
				local lh, rh = w.LH or key.LH, w.RH or key.RH
				if lh then e.LH = { lh[1], lh[2] } end
				if rh then e.RH = { rh[1], rh[2] } end
				sp:SetKeyFrames({ [t] = e }, false)
			end
		end
	end
	-- the whole curve in one replace write: every key with its value, both handles and its flags
	-- Undo: Fusion does not record a replace write by itself (undo then jumps back to an older state of the curve),
	-- it has to come after a merge write on the same curve. The merge chain normally runs first; `alone` is for
	-- the case where it did not, and writes one key the merge way before the replace.
	local function replaceAll(alone)
		local flags = memo and memo.flags
		if not flags then
			local locked
			flags, locked = keyFlags(sp)
			if locked or isPathCurve(sp) then
				if memo then memo.noReplace = true end
				return false
			end
			if memo then memo.flags = flags end
		end
		local all = {}
		for _, t in ipairs(ts) do
			local key, w = k[t], want[t] or {}
			local e = { [1] = key[1] }
			local lh, rh = w.LH or key.LH, w.RH or key.RH
			if lh then e.LH = { lh[1], lh[2] } end
			if rh then e.RH = { rh[1], rh[2] } end
			local f = flags[t]
			if not f then for ft, fv in pairs(flags) do if math.abs(ft - t) < EPS then f = fv; break end end end
			if f then
				local nf = {}
				-- a key that gets a handle is no longer a linear key
				for name, v in pairs(f) do if v and not (name == "Linear" and want[t]) then nf[name] = v end end
				if next(nf) then e.Flags = nf end
				-- a linear key written with handles would lose its Linear flag: Fusion makes its handles itself
				if nf.Linear then e.LH = nil; e.RH = nil end
			end
			all[t] = e
		end
		if alone then sp:SetKeyFrames({ [ts[1]] = all[ts[1]] }, false) end
		sp:SetKeyFrames(all, true)
		return true
	end
	local function near(g, w)
		if not g then return false end
		return math.abs(g[1] - w[1]) <= 1e-3 * math.max(1, math.abs(w[1])) and math.abs(g[2] - w[2]) <= 1e-3 * math.max(1, math.abs(w[2]))
	end
	local function stuck(what)
		local got, good = sp:GetKeyFrames() or {}, true
		for t, w in pairs(want) do
			local g = got[t]
			if g and ((w.LH and not near(g.LH, w.LH)) or (w.RH and not near(g.RH, w.RH))) then
				good = false
				log(string.format("handle did not stick at %s (%s): LH %s,%s RH %s,%s", tostring(t), what,
					tostring(g.LH and g.LH[1]), tostring(g.LH and g.LH[2]), tostring(g.RH and g.RH[1]), tostring(g.RH and g.RH[2])))
			end
		end
		return good
	end
	-- a live drag that already found out this curve needs it
	if memo and memo.replace and not memo.noReplace and replaceAll(true) then
		if not quick and not stuck("replace") then log("replace write did not keep the handles") end
		return n
	end
	chain()
	if quick then return n end
	if stuck("merge") then return n end
	-- Fusion undid a handle: an ordinary curve is written as a whole instead
	if not (memo and memo.noReplace) and replaceAll() then
		if stuck("replace") then
			if memo then memo.replace = true end
			log("replace write kept the handles")
			return n
		end
	end
	-- a path curve (or the replace write failed too): the merge write again, at most twice
	for pass = 1, 2 do
		chain()
		if stuck("merge again " .. pass) then break end
	end
	return n
end

-- keep only the curves named in `only` (a set of spline names), when there is one
local function narrow(targets, only)
	if not only then return targets end
	local keep = {}
	for _, tg in ipairs(targets) do if only[tg.name] then keep[#keep + 1] = tg end end
	return keep
end

local function applyCurve(scope, c, only)
	local comp = fu:GetCurrentComp()
	if not comp then return false, "No Fusion comp is open" end
	local targets, desc = collectTargets(comp, scope, true)
	if #targets == 0 then return false, desc end
	if only then
		targets = narrow(targets, only)
		if #targets == 0 then return false, "No checked curve among: " .. tostring(desc) end
	end
	local nseg, names = 0, {}
	comp:StartUndo("Spline preset")
	local ok, err = pcall(function()
		for _, tg in ipairs(targets) do
			nseg = nseg + writeSpline(tg.spline, tg.segs, c)
			names[#names + 1] = tg.name
		end
	end)
	comp:EndUndo(true)
	if not ok then log("apply error " .. tostring(err)); return false, "Could not write: " .. tostring(err) end
	return true, string.format("Applied to %d segment%s on %d curve%s", nseg, nseg == 1 and "" or "s", #targets, #targets == 1 and "" or "s")
end

-- the curve of the first usable segment: c, spline name, "name|a|b" (nil when there is none)
local function curveOfTargets(targets)
	for _, tg in ipairs(targets) do
		local k = tg.spline:GetKeyFrames() or {}
		for _, s in ipairs(tg.segs) do
			local ka, kb = k[s[1]], k[s[2]]
			local dt = s[2] - s[1]
			if ka and kb and dt > 0 then
				local dv = kb[1] - ka[1]
				local rh, lh = ka.RH or { dt / 3, dv / 3 }, kb.LH or { -dt / 3, -dv / 3 }
				local c = { rh[1] / dt, 0, 1 + lh[1] / dt, 1 }
				if math.abs(dv) > 1e-12 then c[2] = rh[2] / dv; c[4] = 1 + lh[2] / dv else c[2] = c[1]; c[4] = c[3] end
				c[1] = math.max(0, math.min(1, c[1])); c[3] = math.max(0, math.min(1, c[3]))
				return c, tg.name, tg.name .. "|" .. s[1] .. "|" .. s[2]
			end
		end
	end
	return nil
end

local function readCurve(scope, only)
	local comp = fu:GetCurrentComp()
	if not comp then return nil, "No Fusion comp is open" end
	local targets, desc = collectTargets(comp, scope, true)
	if only and #targets > 0 then
		targets = narrow(targets, only)
		if #targets == 0 then return nil, "No checked curve among: " .. tostring(desc) end
	end
	local c, name = curveOfTargets(targets)
	if c then return c, "Read from " .. name end
	return nil, desc
end

-- ------------------------------------------------------------------ what the click asked for
local cmd = fu:GetData("PresetButtons.Cmd")
if cmd then fu:SetData("PresetButtons.Cmd", nil) end
-- "PresetButtons.Only": spline names, one per line, set together with Cmd: only these curves are used (it narrows
-- the usual targets, it never adds any). Cleared at once so an old list cannot reach a later call.
local only
do
	local o = fu:GetData("PresetButtons.Only")
	if o ~= nil then
		fu:SetData("PresetButtons.Only", nil)
		if cmd and type(o) == "string" then
			only = {}
			for line in o:gmatch("[^\r\n]+") do
				local name = line:match("^%s*(.-)%s*$")
				if name ~= "" then only[name] = true end
			end
		end
	end
end
if cmd == "apply" then
	local c = fu:GetData("PresetButtons.Curve")
	local ok, msg = false, "No curve to write"
	if type(c) == "table" and tonumber(c[1]) and tonumber(c[2]) and tonumber(c[3]) and tonumber(c[4]) then
		ok, msg = applyCurve(1, { tonumber(c[1]), tonumber(c[2]), tonumber(c[3]), tonumber(c[4]) }, only)
	end
	fu:SetData("PresetButtons.Result", (ok and "ok|" or "fail|") .. tostring(msg))
elseif cmd == "read" then
	local ok, c, msg = pcall(readCurve, 1, only)
	if ok and c then
		fu:SetData("PresetButtons.Result", string.format("ok|%.3f,%.3f,%.3f,%.3f|%s", c[1], c[2], c[3], c[4], tostring(msg)))
	else
		fu:SetData("PresetButtons.Result", "fail|" .. tostring(ok and msg or c))
	end
end
'''


BUTTONS = r'''
-- Spline Presets: preset buttons inside Fusion's Spline panel. This file runs in its own Lua state that only ever
-- works on Resolve's interface thread (INSTALL makes it). It draws, places and removes the buttons; it knows
-- nothing about curves. The Python part (outside Resolve) sends the list and gets a message for each click.
--
--   list column of the Spline panel = a Qt tree (SplineStateTreeCtrl). The buttons are its children, bottom left,
--   above the horizontal scroll bar, and wrap onto more rows when the column gets narrower.
--   OPT.row (a colour): they take the place of Fusion's own row below the curves instead (buttons, Time, Value). That one
--   is only covered, never changed: without the cover everything is as before. Too many buttons: the row scrolls.
--   A button (not the plus) can be dragged to another place; the helper saves the order and sends the new list.
--   Fusion makes a Spline panel for each comp as soon as that comp is opened, and shows and hides it later. Each of them
--   gets its own buttons while it is still closed, so they are simply there whenever a panel is shown.
jit.off()
local OPT = ...
OPT = OPT or {}
local M = (function()
-- Vizion Tools: Resolve's own Qt from Lua. For a Lua state of its own on the interface thread (see INSTALL).
--
-- LuaJIT has room for 65536 C types per state and never frees one, so every type is parsed once here.
jit.off()
local ffi = require("ffi")
local M = { ffi = ffi }

-- Entry 0 of LuaJIT's callback table must never be a real callback. After a C function has called back into Lua,
-- LuaJIT notes that function in the same table under a tiny number (lj_ccall.c). Resolve's interface thread treats such
-- numbers as zero, so the note lands on entry 0 and the next call to it crashes (Resolve, 2026-12-25 03:12 and 03:18).
-- This one takes entry 0 and is never called. It has to stay the first callback of this state.
M.spare = ffi.cast("void(*)(void)", function() end)

for _, d in ipairs{
	"void* GetModuleHandleA(const char*);", "void* GetProcAddress(void*, const char*);",
} do pcall(ffi.cdef, d) end
local C = ffi.C
M.C = C

local TEMP = os.getenv("TEMP")
function M.log(t)
	local f = io.open(TEMP .. "\\VizionTools-qt.log", "a")
	if f then f:write(os.date("%H:%M:%S "), tostring(t), "\n") f:close() end
end

-- ---------------- types, parsed once ----------------
local T = {}
local function typ(s) T[s] = T[s] or ffi.typeof(s) return T[s] end
local voidp, voidpp, voidppp, u8p, intp, uptr = typ("void*"), typ("void**"), typ("void***"), typ("uint8_t*"), typ("int*"), typ("uintptr_t")
local int2, ptr1, uptr1, ulong1 = typ("int[2]"), typ("void*[1]"), typ("uintptr_t[1]"), typ("unsigned long[1]")
local intpp, charp = typ("int**"), typ("char*")
local MetaFn = typ("const void*(*)(void*)")
M.typ = typ

function M.address(dll, name)
	local m = C.GetModuleHandleA(dll)
	if m == nil then error(dll .. " is not loaded") end
	local p = C.GetProcAddress(m, name)
	if p == nil then error("missing in " .. dll .. ": " .. name) end
	return p
end
local function fn(dll, name, sig) return ffi.cast(typ(sig), M.address(dll, name)) end
M.fn = fn
local W, Q, G = "Qt5Widgets.dll", "Qt5Core.dll", "Qt5Gui.dll"
local q = {
	allWidgets = fn(W, "?allWidgets@QApplication@@SA?AV?$QList@PEAVQWidget@@@@XZ", "void*(*)(void*)"),
	isVisible = fn(W, "?isVisible@QWidget@@QEBA_NXZ", "bool(*)(void*)"),
	mapToGlobal = fn(W, "?mapToGlobal@QWidget@@QEBA?AVQPoint@@AEBV2@@Z", "void*(*)(void*, int*, const int*)"),
	layout = fn(W, "?layout@QWidget@@QEBAPEAVQLayout@@XZ", "void*(*)(void*)"),
	className = fn(Q, "?className@QMetaObject@@QEBAPEBDXZ", "const char*(*)(const void*)"),
	superClass = fn(Q, "?superClass@QMetaObject@@QEBAPEBU1@XZ", "const void*(*)(const void*)"),
	parent = fn(Q, "?parent@QObject@@QEBAPEAV1@XZ", "void*(*)(void*)"),
	findChildren = fn(Q, "?qt_qFindChildren_helper@@YAXPEBVQObject@@AEBVQString@@AEBUQMetaObject@@PEAV?$QList@PEAX@@V?$QFlags@W4FindChildOption@Qt@@@@@Z",
		"void(*)(void*, void*, const void*, void*, int)"),
	fromUtf8 = fn(Q, "?fromUtf8@QString@@SA?AV1@PEBDH@Z", "void*(*)(void*, const char*, int)"),
	dropList = fn(Q, "?dispose@QListData@@SAXPEAUData@1@@Z", "void(*)(void*)"),
}
M.q = q

-- ---------------- looking at widgets (interface thread only) ----------------
local zero, pt = int2(0, 0), int2()
function M.meta(o) return ffi.cast(MetaFn, ffi.cast(voidppp, o)[0][0])(o) end
function M.class(o) return ffi.string(q.className(M.meta(o))) end
function M.classes(o)   -- its class and the ones it is made from, up to QWidget / QObject
	local m, t = M.meta(o), {}
	while m ~= nil and #t < 20 do
		local n = ffi.string(q.className(m))
		if n == "QWidget" or n == "QObject" then break end
		t[#t + 1] = n
		m = q.superClass(m)
	end
	return #t > 0 and table.concat(t, " < ") or "QWidget"
end
function M.key(p) return tostring(ffi.cast(voidp, p)):match("0x%x+") end
function M.geo(w)   -- place on screen, size
	q.mapToGlobal(w, pt, zero)
	local d = ffi.cast(intpp, ffi.cast(charp, w) + 40)[0]
	return pt[0], pt[1], d[7] - d[5] + 1, d[8] - d[6] + 1
end
local function through(list, f)                                   -- a QList of pointers, freed afterwards when it is only ours
	local d, result = ffi.cast(intp, list[0]), nil
	local arr = ffi.cast(voidpp, ffi.cast(charp, list[0]) + 16)
	for i = d[2], d[3] - 1 do
		result = f(arr[i])
		if result ~= nil then break end
	end
	if d[0] == 1 then q.dropList(list[0]) end
	return result
end
function M.each(f)                                               -- every widget there is: takes about 0.1 s in Resolve
	local list = ptr1()
	q.allWidgets(list)
	return through(list, f)
end
local emptyList = M.address(Q, "?shared_null@QListData@@2UData@1@B")
local noName = ptr1()
q.fromUtf8(noName, nil, 0)                                       -- a null QString: any name
function M.below(top, meta, f)                                   -- every widget of exactly this class below another one; Qt does the search
	local list = ptr1(emptyList)
	q.findChildren(top, noName, meta, list, 1)
	return through(list, function(w) if M.meta(w) == meta then return f(w) end end)
end

return M
end)()

local ffi, C, q, fn = M.ffi, M.C, M.q, M.fn
local TREE_CLASS = OPT.tree or "Fusion::SplineStateTreeCtrl"
local WINDOW_CLASS = OPT.window or "VizionPresetsUi"
local AREA_CLASS = OPT.area or "Fusion::FusionMdiArea"
local BAR_CLASS, COMBO_CLASS = OPT.bar or "Fusion::FuCustomToolbar", OPT.combo or "Fusion::FuComboBox"

-- ---------------- numbers (px) ----------------
local BTN, GAP, LEFT, RIGHT_MIN, MARGIN, CLEAR = 30, 6, 8, 4, 6, 3
local STEP = BTN + GAP
local ROW_BTN, ROW_GAP, ROW_LINE, ROW_BAR = 26, 4, 1, 6      -- Fusion's row: the line above it stays free; height of the scroll bar

local function log(t) M.log("buttons: " .. tostring(t)) end
local errors = 0
local function guard(what, f, ...)
	local ok, r = pcall(f, ...)
	if ok then return r end
	errors = errors + 1
	if errors <= 20 then log("ERROR in " .. what .. ": " .. tostring(r)) end
end

-- ---------------- Windows and Qt functions, declared once ----------------
for _, d in ipairs{
	"typedef intptr_t (*VP_WNDPROC)(void*, unsigned int, uintptr_t, intptr_t);",
	"typedef struct { unsigned int style; VP_WNDPROC proc; int a, b; void* instance; void* icon; void* cursor; void* brush; const char* menu; const char* name; } VP_WNDCLASS;",
	"typedef struct { uintptr_t kind; unsigned long size; const char* data; } VP_COPYDATA;",
	"unsigned short RegisterClassA(const VP_WNDCLASS*);", "int UnregisterClassA(const char*, void*);",
	"void* CreateWindowExA(unsigned long, const char*, const char*, unsigned long, int, int, int, int, void*, void*, void*, void*);",
	"int DestroyWindow(void*);", "intptr_t DefWindowProcA(void*, unsigned int, uintptr_t, intptr_t);",
	"int PostMessageA(void*, unsigned int, uintptr_t, intptr_t);", "int IsWindow(void*);",
	"uintptr_t SetTimer(void*, uintptr_t, unsigned int, void*);", "int KillTimer(void*, uintptr_t);", "short GetAsyncKeyState(int);",
	"intptr_t SendMessageTimeoutA(void*, unsigned int, uintptr_t, intptr_t, unsigned int, unsigned int, uintptr_t*);",
} do ffi.cdef(d) end
local U = ffi.load("user32")
local W, Q = "Qt5Widgets.dll", "Qt5Core.dll"
local newObject = fn(Q, "??0QObject@@QEAA@PEAV0@@Z", "void*(*)(void*, void*)")
local installFilter = fn(Q, "?installEventFilter@QObject@@QEAAXPEAV1@@Z", "void(*)(void*, void*)")
local removeFilter = fn(Q, "?removeEventFilter@QObject@@QEAAXPEAV1@@Z", "void(*)(void*, void*)")
local deleteLater = fn(Q, "?deleteLater@QObject@@QEAAXXZ", "void(*)(void*)")
local weak = fn(Q, "?getAndRef@ExternalRefCountData@QtSharedPointer@@SAPEAU12@PEBVQObject@@@Z", "int*(*)(void*)")
local fromUtf8 = fn(Q, "?fromUtf8@QString@@SA?AV1@PEBDH@Z", "void*(*)(void*, const char*, int)")
local freeString = fn(Q, "??1QString@@QEAA@XZ", "void(*)(void*)")
local newButton = fn(W, "??0QPushButton@@QEAA@AEBVQString@@PEAVQWidget@@@Z", "void*(*)(void*, void*, void*)")
local setStyle = fn(W, "?setStyleSheet@QWidget@@QEAAXAEBVQString@@@Z", "void(*)(void*, void*)")
local setToolTip = fn(W, "?setToolTip@QWidget@@QEAAXAEBVQString@@@Z", "void(*)(void*, void*)")
local setFocus = fn(W, "?setFocusPolicy@QWidget@@QEAAXW4FocusPolicy@Qt@@@Z", "void(*)(void*, int)")
local setFixedSize = fn(W, "?setFixedSize@QWidget@@QEAAXHH@Z", "void(*)(void*, int, int)")
local move = fn(W, "?move@QWidget@@QEAAXHH@Z", "void(*)(void*, int, int)")
local setParent = fn(W, "?setParent@QWidget@@QEAAXPEAV1@@Z", "void(*)(void*, void*)")      -- hides it, too
local isVisibleTo = fn(W, "?isVisibleTo@QWidget@@QEBA_NPEBV1@@Z", "bool(*)(void*, void*)")
local setAttribute = fn(W, "?setAttribute@QWidget@@QEAAXW4WidgetAttribute@Qt@@_N@Z", "void(*)(void*, int, bool)")
local newArea = fn(W, "??0QScrollArea@@QEAA@PEAVQWidget@@@Z", "void*(*)(void*, void*)")
local setContent = fn(W, "?setWidget@QScrollArea@@QEAAXPEAVQWidget@@@Z", "void(*)(void*, void*)")
local scrollBar = fn(W, "?horizontalScrollBar@QAbstractScrollArea@@QEBAPEAVQScrollBar@@XZ", "void*(*)(void*)")
local barAcross = fn(W, "?setHorizontalScrollBarPolicy@QAbstractScrollArea@@QEAAXW4ScrollBarPolicy@Qt@@@Z", "void(*)(void*, int)")
local barDown = fn(W, "?setVerticalScrollBarPolicy@QAbstractScrollArea@@QEAAXW4ScrollBarPolicy@Qt@@@Z", "void(*)(void*, int)")
local setFrame = fn(W, "?setFrameShape@QFrame@@QEAAXW4Shape@1@@Z", "void(*)(void*, int)")
local scrollTo = fn(W, "?setValue@QAbstractSlider@@QEAAXH@Z", "void(*)(void*, int)")
local scrollPos = fn(W, "?value@QAbstractSlider@@QEBAHXZ", "int(*)(void*)")
local scrollMax = fn(W, "?maximum@QAbstractSlider@@QEBAHXZ", "int(*)(void*)")
local scrollStep = fn(W, "?setSingleStep@QAbstractSlider@@QEAAXH@Z", "void(*)(void*, int)")
local setName = fn(Q, "?setObjectName@QObject@@QEAAXAEBVQString@@@Z", "void(*)(void*, void*)")
local sendEvent = fn(Q, "?sendEvent@QCoreApplication@@SA_NPEAVQObject@@PEAVQEvent@@@Z", "bool(*)(void*, void*)")
local newWidget = fn(W, "??0QWidget@@QEAA@PEAV0@V?$QFlags@W4WindowType@Qt@@@@@Z", "void*(*)(void*, void*, int)")
local show = fn(W, "?show@QWidget@@QEAAXXZ", "void(*)(void*)")
local hide = fn(W, "?hide@QWidget@@QEAAXXZ", "void(*)(void*)")
local raise = fn(W, "?raise@QWidget@@QEAAXXZ", "void(*)(void*)")
local viewportOf = fn(W, "?viewport@QAbstractScrollArea@@QEBAPEAVQWidget@@XZ", "void*(*)(void*)")
local indexAt = fn(W, "?indexAt@QTreeView@@UEBA?AVQModelIndex@@AEBVQPoint@@@Z", "int*(*)(void*, int*, const int*)")
local setDown = fn(W, "?setDown@QAbstractButton@@QEAAX_N@Z", "void(*)(void*, bool)")
local isDown = fn(W, "?isDown@QAbstractButton@@QEBA_NXZ", "bool(*)(void*)")
local showTip = fn(W, "?showText@QToolTip@@SAXAEBVQPoint@@AEBVQString@@PEAVQWidget@@@Z", "void(*)(const int*, void*, void*)")
local topCount = fn(W, "?topLevelItemCount@QTreeWidget@@QEBAHXZ", "int(*)(void*)")
local topItem = fn(W, "?topLevelItem@QTreeWidget@@QEBAPEAVQTreeWidgetItem@@H@Z", "void*(*)(void*, int)")
local columnCount = fn(W, "?columnCount@QTreeWidget@@QEBAHXZ", "int(*)(void*)")
local childCount = fn(W, "?childCount@QTreeWidgetItem@@QEBAHXZ", "int(*)(void*)")
local childItem = fn(W, "?child@QTreeWidgetItem@@QEBAPEAV1@H@Z", "void*(*)(void*, int)")
local isValid = fn(Q, "?isValid@QVariant@@QEBA_NXZ", "bool(*)(void*)")
local toInt = fn(Q, "?toInt@QVariant@@QEBAHPEA_N@Z", "int(*)(void*, void*)")
local toString = fn(Q, "?toString@QVariant@@QEBA?AVQString@@XZ", "void*(*)(void*, void*)")
local freeVariant = fn(Q, "??1QVariant@@QEAA@XZ", "void(*)(void*)")
local DataFn, voidppp, intptr = M.typ("void*(*)(void*, void*, int, int)"), M.typ("void***"), M.typ("intptr_t")
local malloc = fn("ucrtbase.dll", "malloc", "void*(*)(size_t)")   -- Qt frees its objects itself

local voidp, voidpp, uptr, u16p, intpp, charp = M.typ("void*"), M.typ("void**"), M.typ("uintptr_t"), M.typ("uint16_t*"), M.typ("int**"), M.typ("char*")
local ptr1, int2, int8, uptr1 = M.typ("void*[1]"), M.typ("int[2]"), M.typ("int[8]"), M.typ("uintptr_t[1]")
local CopyData = M.typ("VP_COPYDATA*")
local function id(p) return tonumber(ffi.cast(uptr, p)) end
local function withString(s, f)
	local s1 = ptr1()
	fromUtf8(s1, s, #s)
	f(s1)
	freeString(s1)
end
-- a widget's place inside its parent and its size
local function geometry(w)
	local d = ffi.cast(intpp, ffi.cast(charp, w) + 40)[0]
	return d[5], d[6], d[7] - d[5] + 1, d[8] - d[6] + 1
end
-- Qt's own weak reference: tells whether an object still exists without touching it
local function hold(p) return { p = p, ref = weak(p) } end
local function alive(h) return h ~= nil and h.ref[1] ~= 0 end

-- ---------------- state ----------------
local items, gen, helper = {}, 0, nil      -- what the helper sent
local tree, view                           -- the list and its visible part (weak)
local buttons, byId = {}, {}               -- the buttons, and number of each by address
local posted, main = false, nil
local row, cover, content, across, inRow = nil, nil, nil, nil, 0  -- Fusion's row; what covers it: a scroll area, its inside, its scroll bar
local wheelOver = {}                       -- the parts of it where the mouse wheel scrolls
local build                                -- below
local dropMenu                             -- below
local order, spots = {}, {}                -- place -> number of the button there, and where that place is
local drag                                 -- the button being dragged: i, b, slot, where the mouse took it
local moving = false                       -- dropped somewhere else, the new list is on its way
local filter                               -- our event filter object
-- One entry per Spline panel. The names above that belong to a panel (tree to inRow, wheelOver, order, spots) always are those of
-- the panel "now"; use() changes over to another one.
local function blank() return { buttons = {}, byId = {}, inRow = 0, wheelOver = {}, order = {}, spots = {} } end
local panels, now, owner, last = {}, blank(), {}, nil      -- owner: address of a watched widget -> its panel; last: the one used last
local function use(p)
	if p == now then return end
	local n = now
	n.tree, n.view, n.buttons, n.byId, n.row, n.cover = tree, view, buttons, byId, row, cover
	n.content, n.across, n.inRow, n.wheelOver, n.order, n.spots = content, across, inRow, wheelOver, order, spots
	tree, view, buttons, byId, row, cover = p.tree, p.view, p.buttons, p.byId, p.row, p.cover
	content, across, inRow, wheelOver, order, spots = p.content, p.across, p.inRow, p.wheelOver, p.order, p.spots
	now = p
end
local function all(f)                      -- does something for every panel
	local was = now
	for i = #panels, 1, -1 do use(panels[i]) f() end
	use(was.gone and blank() or was)
end
local function seen(p) return alive(p.tree) and q.isVisible(p.tree.p) end      -- a panel's own list never changes
local function active()                    -- the panel a question is about: where the last click was, else the visible one
	if last and not last.gone and seen(last) then return last end
	for _, p in ipairs(panels) do if seen(p) then return p end end
	return last and not last.gone and last or panels[1] or now
end
local function watch(p) installFilter(p, filter) owner[id(p)] = now end
local function unwatch(h)
	if not h then return end
	owner[id(h.p)] = nil
	if alive(h) then removeFilter(h.p, filter) end
end
local APP = 0x8000
local MSG = { attach = APP + 1, status = APP + 2, answer = APP + 3, off = APP + 4, place = APP + 5, rows = APP + 6, keys = APP + 7,
	menu = APP + 8, field = APP + 9, named = APP + 10, lost = APP + 11 }      -- the last four come from ourselves
local OUT = { click = APP + 1, right = APP + 2, move = APP + 3, lost = APP + 4 }      -- lost: the helper has to look for panels again
local EV = { wheel = 31, press = 2, double = 4, mouse = 5, release = 3, paint = 12, resize = 14, show = 17, child = 68, menu = 82, close = 19, override = 51, keyDown = 6, keyUp = 7 }
-- keys the name field uses: Esc, Backspace, Return, Enter, Delete, Home, End, Left, Right; with Ctrl also A C V X Y Z
local EDIT = {}
for _, k in ipairs{0x00, 0x03, 0x04, 0x05, 0x07, 0x10, 0x11, 0x12, 0x14} do EDIT[0x01000000 + k] = true end
local CTRL = {}
for c in ("ACVXYZ"):gmatch(".") do CTRL[c:byte()] = true end
local function fieldUses(ev)                                      -- QKeyEvent: modifiers at 24, key at 40 (test_standin checks both)
	local e = ffi.cast("uint32_t*", ev)
	local mods, key = e[6], tonumber(e[10])
	if EDIT[key] then return true end
	local ctrl, alt, meta = bit.band(mods, 0x04000000) ~= 0, bit.band(mods, 0x08000000) ~= 0, bit.band(mods, 0x10000000) ~= 0
	if key >= 0x01000000 or meta or alt ~= ctrl then return ctrl and not alt and not meta and CTRL[key] or false end
	return true                                                     -- plain letters, and AltGr (Ctrl and Alt together)
end

local function later()
	now.dirty = true
	if not posted and main then posted = true U.PostMessageA(main, MSG.place, 0, 0) end
end

-- ---------------- placing ----------------
local at, index = int2(), int8()
local function display(b, yes)
	if b.shown == yes then return end
	b.shown = yes
	if yes then show(b.p) else hide(b.p) end
end
local function anyShown()
	for _, b in ipairs(buttons) do if b.shown then return true end end
	return false
end
local function put(place, b, x, y)
	spots[place] = { x, y }
	if drag and drag.moved and drag.b == b then return end        -- that one follows the mouse
	if b.x ~= x or b.y ~= y then b.x, b.y = x, y move(b.p, x, y) end
end
-- a button lives in the list or in Fusion's row
local function home(b, parent, size)
	if b.home == id(parent) then return end
	setParent(b.p, parent)
	b.home, b.shown, b.x, b.y = id(parent), false, nil, nil
	setFixedSize(b.p, size, size)
	raise(b.p)
end
local function placeList()                                         -- all buttons that are not in Fusion's row
	if not alive(tree) or not alive(view) or #buttons <= inRow then return end
	local _, _, w = geometry(tree.p)
	local vx, vy, _, vh = geometry(view.p)
	local n = #buttons - inRow
	local cols = math.min(n, math.floor((w - LEFT - RIGHT_MIN + GAP) / STEP))
	local fits = cols >= 1
	local y
	if fits then
		local rows = math.ceil(n / cols)
		y = vh - MARGIN - (rows * STEP - GAP)          -- inside the visible part, which ends above the scroll bar
		fits = y >= CLEAR
		if fits then                                   -- the list itself comes first: never cover a row
			at[0], at[1] = 3, y - CLEAR
			index[0] = -1
			indexAt(view.owner, index, at)
			fits = index[0] < 0
		end
	end
	for i = 1, n do
		local b = buttons[order[inRow + i]]
		if alive(b) and b.home == id(tree.p) then
			if fits then
				local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
				local bx, by = LEFT + c * STEP, vy + y + r * STEP
				put(inRow + i, b, bx, by)
			end
			display(b, fits)
		end
	end
end

-- ---------------- Fusion's own row below the curves (only with OPT.row) ----------------
local function dropRow()
	for _, w in ipairs(wheelOver) do unwatch(w) end
	unwatch(row)
	if alive(cover) then hide(cover.p) deleteLater(cover.p) end
	row, cover, content, across, inRow, wheelOver = nil, nil, nil, nil, 0, {}
end
local function findRow()                                           -- the toolbar beside the list that has the Time and Value menus
	dropRow()
	local panel = q.parent(tree.p)
	if panel == nil then return end
	local bar = M.each(function(w)
		local p = q.parent(w)
		if p ~= nil and q.parent(p) == panel and M.class(w) == COMBO_CLASS and M.class(p) == BAR_CLASS then return p end
	end)
	if not bar then log("Fusion's own row was not found, the buttons stay in the list") return end
	row = hold(bar)
	watch(bar)
	cover = hold(newArea(malloc(256), bar))
	content = hold(newWidget(malloc(256), nil, 0))
	withString("VizionPresetRow", function(s) setName(cover.p, s) setName(content.p, s) end)      -- so that the look stays with these two
	withString(("QWidget#VizionPresetRow{background:%s;border:0}"):format(OPT.row), function(s) setStyle(content.p, s) end)
	withString(("QScrollArea#VizionPresetRow{background:%s;border:0}"):format(OPT.row), function(s) setStyle(cover.p, s) end)
	setFrame(cover.p, 0)
	setFocus(cover.p, 0)
	barAcross(cover.p, 1) barDown(cover.p, 1)                      -- 1: never, 2: always; placeRow decides
	setContent(cover.p, content.p)
	across = hold(scrollBar(cover.p))
	withString(("QScrollBar:horizontal{background:%s;border:0;margin:0;height:%dpx}"
		.. "QScrollBar::handle:horizontal{background:#5a5a5a;border:0;border-radius:2px;margin:0 8px 2px 8px;min-width:30px}"
		.. "QScrollBar::handle:horizontal:hover{background:#808080}"
		.. "QScrollBar::add-line:horizontal,QScrollBar::sub-line:horizontal{width:0;height:0;border:0}"
		.. "QScrollBar::add-page:horizontal,QScrollBar::sub-page:horizontal{background:none}"):format(OPT.row, ROW_BAR),
		function(s) setStyle(across.p, s) end)
	scrollStep(across.p, ROW_BTN + ROW_GAP)
	wheelOver = { hold(viewportOf(cover.p)), content }
	for _, w in ipairs(wheelOver) do wheelOver[id(w.p)] = true watch(w.p) end
	for _, w in ipairs{ cover, wheelOver[1], content, across } do setAttribute(w.p, 73, true) end      -- Qt::WA_NoMousePropagation: Fusion's row gets no clicks
	hide(cover.p)
end
local function placeRow()
	local use = alive(row) and alive(cover) and alive(content) and isVisibleTo(row.p, q.parent(row.p))
	inRow = use and #buttons or 0
	if not use then
		if alive(cover) then display(cover, false) end
		for _, b in ipairs(buttons) do home(b, tree.p, BTN) end
		return
	end
	local step, _, _, w, h = ROW_BTN + ROW_GAP, geometry(row.p)
	h = h - ROW_LINE
	local need = 2 * LEFT + inRow * step - ROW_GAP
	local scrolls = need > w
	local inside = scrolls and h - ROW_BAR or h                    -- height that is left for the buttons
	if cover.w ~= w or cover.h ~= h or cover.need ~= need then
		cover.w, cover.h, cover.need = w, h, need
		barAcross(cover.p, scrolls and 2 or 1)
		setFixedSize(cover.p, w, h)
		move(cover.p, 0, ROW_LINE)
		setFixedSize(content.p, math.max(need, w), inside)
	end
	for i, n in ipairs(order) do
		local b = buttons[n]
		home(b, content.p, ROW_BTN)
		local bx, by = LEFT + (i - 1) * step, math.floor((inside - ROW_BTN) / 2)
		put(i, b, bx, by)
		display(b, true)
	end
	if not cover.shown then raise(cover.p) end
	display(cover, true)
end
local function place()                                             -- never from inside an event: buttons may move to another parent
	M.placed = (M.placed or 0) + 1                                  -- counted for the tests
	if not alive(tree) or not alive(view) or #buttons == 0 then return end
	if OPT.row then
		for _, b in ipairs(buttons) do
			if not alive(b) then return build() end                -- Fusion made its row anew, our buttons went with it
		end
		placeRow()
	end
	placeList()
end

-- ---------------- dragging a button to another place ----------------
-- Nothing changes before the button is let go; then the helper gets the old and the new place. Away from the buttons it
-- goes back to its own place: letting go there changes nothing.
local DRAG, EDGE, SCROLL, AWAY = 10, 24, 10, 40      -- how far the mouse has to go first; near the row's ends it scrolls, this much at a time
local doubles, ints = M.typ("double*"), M.typ("int*")
local function mouseAt(ev)                                         -- QMouseEvent: place on screen at 64, button at 80, buttons held at 84 (test_row checks them)
	local d, n = ffi.cast(doubles, ev), ffi.cast(ints, ev)
	return d[8], d[9], n[20], n[21]
end
local function endDrag()                                           -- everything back to the order of the list
	U.KillTimer(main, 1)
	local was = now
	if not drag or not drag.panel.gone then
		if drag then use(drag.panel) end
		for i = 1, #buttons do order[i] = i end
		later()
	end
	drag = nil
	use(was)
end
local function dragTo(sx, sy)
	local d = drag
	d.sx, d.sy = sx, sy
	if not d.moved then
		if math.max(math.abs(sx - d.x0), math.abs(sy - d.y0)) < DRAG then return end
		d.moved = true
		raise(d.b.p)
		U.SetTimer(main, 1, 25, nil)
	end
	local parent = inRow > 0 and content.p or tree.p
	local px, py, pw, ph = M.geo(parent)
	local _, _, size = geometry(d.b.p)
	local x = math.max(0, math.min(pw - size, math.floor(sx - d.gx - px)))
	local y = inRow > 0 and spots[1][2] or math.max(0, math.min(ph - size, math.floor(sy - d.gy - py)))
	d.b.x = nil                                                    -- wherever it is now: placing it moves it again
	move(d.b.p, x, y)
	local near, best = d.slot, nil
	for s = 1, #order do
		local far = (spots[s][1] - x) ^ 2 + (spots[s][2] - y) ^ 2
		if not best or far < best then near, best = math.min(s, #order - 1), far end      -- the last place belongs to the plus
	end
	local top, bottom = py + spots[1][2], py + spots[#spots][2] + size
	if sy < top - AWAY or sy > bottom + AWAY or inRow == 0 and (sx < px - AWAY or sx > px + pw + AWAY) then near = d.i end
	if near ~= d.slot then
		table.remove(order, d.slot)
		table.insert(order, near, d.i)
		d.slot = near
		later()                                                    -- the others make room
	end
end
local function mouseHeld()                                         -- the left button, or the right one for people who swapped them
	if OPT.held then return OPT.held() end                         -- tests only
	return U.GetAsyncKeyState(1) < 0 or U.GetAsyncKeyState(2) < 0
end
local function dragTimer()                                         -- runs while a button is dragged
	if not drag or not drag.moved or not alive(drag.b) then U.KillTimer(main, 1) return end
	use(drag.panel)
	drag.gone = mouseHeld() and 0 or (drag.gone or 0) + 1
	if drag.gone > 3 then setDown(drag.b.p, false) endDrag() return end      -- let go, and Qt was never told
	if inRow == 0 or not alive(across) then return end
	local x, _, w = M.geo(wheelOver[1].p)
	local by = drag.sx < x + EDGE and -SCROLL or drag.sx > x + w - EDGE and SCROLL or 0
	if by == 0 or scrollMax(across.p) == 0 then return end
	scrollTo(across.p, scrollPos(across.p) + by)
	dragTo(drag.sx, drag.sy)
end
local function dragPress(i, ev)
	if drag then endDrag() end
	local x, y, button = mouseAt(ev)
	if button ~= 1 or i >= #buttons or #spots < #buttons or moving then return end      -- the plus stays the last one
	local gx, gy = M.geo(buttons[i].p)
	drag = { panel = now, i = i, b = buttons[i], slot = i, x0 = x, y0 = y, gx = x - gx, gy = y - gy }
end

-- ---------------- renaming: a small menu, then a text field ----------------
-- Made of Qt's own menu and text field. Qt tells us what was chosen by closing a hidden helper widget ("marker"): a signal
-- can be connected to that by name, and our event filter sees it.
local fieldText, openMenu, openField, noteEnd, dropNote
local ask = {}                                -- menu, box, field, markers; which: number, gen: list it belongs to
local onMarker = {}                           -- marker address -> message to ourselves
do -- a block of its own: Lua allows 200 local names at a time
local newMenu = fn(W, "??0QMenu@@QEAA@PEAVQWidget@@@Z", "void*(*)(void*, void*)")
local addAction = fn(W, "?addAction@QMenu@@QEAAPEAVQAction@@AEBVQString@@@Z", "void*(*)(void*, void*)")
local popup = fn(W, "?popup@QMenu@@QEAAXAEBVQPoint@@PEAVQAction@@@Z", "void(*)(void*, const int*, void*)")
local newField = fn(W, "??0QLineEdit@@QEAA@PEAVQWidget@@@Z", "void*(*)(void*, void*)")
local setFieldText = fn(W, "?setText@QLineEdit@@QEAAXAEBVQString@@@Z", "void(*)(void*, void*)")
local setHint = fn(W, "?setPlaceholderText@QLineEdit@@QEAAXAEBVQString@@@Z", "void(*)(void*, void*)")
fieldText = fn(W, "?text@QLineEdit@@QEBA?AVQString@@XZ", "void*(*)(void*, void*)")
local maxLength = fn(W, "?setMaxLength@QLineEdit@@QEAAXH@Z", "void(*)(void*, int)")
local selectAll = fn(W, "?selectAll@QLineEdit@@QEAAXXZ", "void(*)(void*)")
local focus = fn(W, "?setFocus@QWidget@@QEAAXW4FocusReason@Qt@@@Z", "void(*)(void*, int)")
local connect = fn(Q, "?connect@QObject@@SA?AVConnection@QMetaObject@@PEBV1@PEBD01W4ConnectionType@Qt@@@Z", "void*(*)(void*, void*, const char*, void*, const char*, int)")
local FIELD_W, FIELD_H = 190, 28
local ended                                   -- a marker for everything that must not vanish unnoticed: Qt says "destroyed"
function noteEnd(w)
	if not alive(ended) then
		ended = hold(newWidget(malloc(256), nil, 0))
		setAttribute(ended.p, 76, false)                              -- Qt::WA_QuitOnClose
		installFilter(ended.p, filter)
	end
	onMarker[id(ended.p)] = MSG.lost
	connect(M.typ("void*[2]")(), w, "2destroyed()", ended.p, "1close()", 0)
end
function dropNote()
	if alive(ended) then removeFilter(ended.p, filter) deleteLater(ended.p) end
	ended = nil
end
local function marker(from, signal, message)
	local m = hold(newWidget(malloc(256), nil, 0))
	installFilter(m.p, filter)
	onMarker[id(m.p)] = message
	connect(ffi.new("void*[2]"), from, "2" .. signal, m.p, "1close()", 0)
	ask[#ask + 1] = m
end
function dropMenu()
	if alive(ask.field) then removeFilter(ask.field.p, filter) end      -- it is deleted later, maybe after this Lua state has ended
	for _, k in ipairs{"menu", "box"} do
		if alive(ask[k]) then hide(ask[k].p) deleteLater(ask[k].p) end
	end
	for _, m in ipairs(ask) do if alive(m) then removeFilter(m.p, filter) deleteLater(m.p) end end
	ask, onMarker = {}, {}
	if alive(ended) then onMarker[id(ended.p)] = MSG.lost end
end
local function makeMenu()
	if alive(ask.menu) and alive(ask.box) and alive(ask.field) then return end
	dropMenu()
	ask.menu = hold(newMenu(malloc(256), nil))
	local function entry(text, message)
		withString(text, function(s) marker(addAction(ask.menu.p, s), "triggered()", message) end)
	end
	entry("Rename", MSG.field)
	entry("Remove", MSG.off + 0x100)                               -- see onEvent
	ask.box = hold(newWidget(malloc(256), nil, 9))                 -- Qt::Popup: takes the keyboard, closes on Esc or a click elsewhere
	setFixedSize(ask.box.p, FIELD_W, FIELD_H)
	ask.field = hold(newField(malloc(256), ask.box.p))
	setFixedSize(ask.field.p, FIELD_W, FIELD_H)
	maxLength(ask.field.p, 40)
	withString("QLineEdit{background:#1c1c1c;color:#e0e0e0;border:1px solid #6a6a6a;padding:0 7px;selection-background-color:#4a4a4a;selection-color:#ffffff}",
		function(s) setStyle(ask.field.p, s) end)
	installFilter(ask.field.p, filter)
	marker(ask.field.p, "returnPressed()", MSG.named)
	if OPT.unseen then for _, k in ipairs{"menu", "box"} do setAttribute(ask[k].p, 103, true) end end      -- tests only: not on screen
end
function openMenu(i)
	if not (items[i] and items[i].name and alive(buttons[i])) then return 0 end
	makeMenu()
	ask.which, ask.gen = i, gen
	local x, y = M.geo(buttons[i].p)
	at[0], at[1] = x + 6, y + 6
	popup(ask.menu.p, at, nil)
	return 1
end
function openField()
	local i = ask.which
	if not i or ask.gen ~= gen or not alive(ask.box) or not alive(buttons[i]) then return 0 end
	local x, y = M.geo(buttons[i].p)
	withString(items[i].name, function(s) setFieldText(ask.field.p, s) end)
	withString(items[i].name == "" and "Name" or "Empty: no name", function(s) setHint(ask.field.p, s) end)
	move(ask.box.p, x, y - FIELD_H - 6)
	show(ask.box.p)
	focus(ask.field.p, 4)                                          -- Qt::PopupFocusReason
	selectAll(ask.field.p)
	return 1
end
end

-- ---------------- the buttons ----------------
local function clear()
	for _, b in ipairs(buttons) do
		unwatch(b)
		if alive(b) then hide(b.p) deleteLater(b.p) end
	end
	if drag and drag.panel == now then U.KillTimer(main, 1) drag = nil end
	buttons, byId, order, spots, moving = {}, {}, {}, {}, false
end
function build()
	clear()
	if not alive(tree) then return end
	if OPT.row and not alive(row) then findRow() end
	local empty = ptr1()
	fromUtf8(empty, "", 0)
	for i, it in ipairs(items) do
		local p = newButton(malloc(256), empty, tree.p)
		local b = hold(p)
		buttons[i], byId[id(p)], order[i] = b, i, i
		setFocus(p, 0)
		withString(it.style, function(s) setStyle(p, s) end)
		withString(it.tip, function(s) setToolTip(p, s) end)
		setFixedSize(p, BTN, BTN)
		b.home, b.shown = id(tree.p), false
		watch(p)
		raise(p)
	end
	freeString(empty)
	place()
end
local function detach()                                            -- takes our things out of the panel "now"
	clear()
	dropRow()
	if last == now then dropMenu() last = nil end
	unwatch(tree) unwatch(view)
	tree, view = nil, nil
	for i, p in ipairs(panels) do if p == now then table.remove(panels, i) break end end
	now.gone = true
	now = blank()
end
local attach, searchSoon, searchTimer, lostOne
local area                                                       -- holds one window per open comp, each with its Spline panel
do
local treeMeta                                                   -- known once the first list was found: from then on Qt can search
local function lists()
	local out, known = {}, {}
	if treeMeta and alive(area) then                               -- 0.2 ms
		M.below(area.p, treeMeta, function(w) out[#out + 1] = w end)
		return out
	end
	M.each(function(w)                                             -- 0.1 s: only as long as no panel is known
		local m = id(M.meta(w))        -- the class name is only read once per class
		if known[m] == nil then known[m] = M.class(w) == TREE_CLASS end
		if known[m] then treeMeta = M.meta(w) out[#out + 1] = w end
	end)
	return out
end
local function findArea()
	if alive(area) then return end
	area = nil
	local w = tree.p
	for _ = 1, 30 do
		w = q.parent(w)
		if w == nil then log("the place for the comps was not found") return end
		if M.class(w) == AREA_CLASS then area = hold(w) installFilter(w, filter) noteEnd(w) return end
	end
end
local function purge()
	local lost = false
	all(function() if not alive(tree) or not alive(view) then detach() lost = true end end)
	return lost
end
function attach(by)                                          -- buttons for every Spline panel that has none yet, open or closed
	if purge() then searchSoon() end                                    -- a comp was closed, or Fusion makes a panel anew
	local have, new = {}, false
	for _, p in ipairs(panels) do have[id(p.tree.p)] = true end
	for _, w in ipairs(lists()) do
		if not have[id(w)] then
			have[id(w)] = true
			use(blank())
			panels[#panels + 1] = now
			tree, view = hold(w), hold(viewportOf(w))
			view.owner = w
			now.tree, now.view = tree, view
			watch(tree.p)
			watch(view.p)
			noteEnd(tree.p)
			build()
			findArea()
			new = true
			log("panel " .. #panels .. (by or "") .. (seen(now) and ", open" or ", closed") .. ": " .. #buttons .. " buttons, " .. (anyShown() and "shown" or "not shown") .. (OPT.row and ", " .. inRow .. " in Fusion's row" or ""))
		end
	end
	return #panels > 0, new
end
-- Qt tells when a comp's window is put into the area. Its panel is in it a moment later.
function lostOne()                                                -- -> true: we find a new one ourselves
	if alive(area) then attach(", again") return true end
	purge()
	return false
end
local WAITS, looks = { 10, 30, 100, 300, 900 }, 0
function searchSoon() looks = 1 U.SetTimer(main, 2, WAITS[1], nil) end
function searchTimer()
	if not alive(area) then U.KillTimer(main, 2) return end
	local _, new = attach(", new comp")
	looks = new and #WAITS + 1 or looks + 1
	if WAITS[looks] then U.SetTimer(main, 2, WAITS[looks], nil) else U.KillTimer(main, 2) end
end
end

-- ---------------- what happens in the panel ----------------
local function send(kind, i)
	if helper and U.IsWindow(helper) ~= 0 then
		U.PostMessageA(helper, kind, i, gen)
		return true
	end
	return false
end
local function tip(i, text)
	local b = buttons[i]
	if not alive(b) then return end
	local x, y = M.geo(b.p)
	at[0], at[1] = x, y - BTN - 14
	withString(text, function(s) showTip(at, s, b.p) end)
end
local function onEvent(watched, ev)
	local t = ffi.cast(u16p, ev)[8]
	if t == EV.close then
		local m = onMarker[id(watched)]
		if m == MSG.off + 0x100 then
			if ask.which and ask.gen == gen then send(OUT.right, ask.which) end      -- removing is the helper's right click
		elseif m then U.PostMessageA(main, m, 0, 0) end
		return
	end
	if t == EV.override then                                         -- while a name is typed no key is a Resolve shortcut
		if alive(ask.field) and id(watched) == id(ask.field.p) then
			local bits = ffi.cast(u16p, ev) + 9
			bits[0] = bit.bor(bits[0], 4)                            -- QEvent::accept()
			return true
		end
		return
	end
	if t == EV.keyDown or t == EV.keyUp then
		if alive(ask.field) and id(watched) == id(ask.field.p) then
			local esc = ffi.cast("uint32_t*", ev)[10] == 0x01000000
			if esc and t == EV.keyDown then hide(ask.box.p) end           -- Resolve would take it before the popup closes itself
			if esc or not fieldUses(ev) then
				local bits = ffi.cast(u16p, ev) + 9
				bits[0] = bit.bor(bits[0], 4)
				return true
			end
		end
		return
	end
	if t == EV.paint then
		if view and id(watched) == id(view.p) or row and id(watched) == id(row.p) then later() end      -- the list may have got more or fewer rows
		return
	end
	if t == EV.child then
		if area and id(watched) == id(area.p) then searchSoon() end
		return
	end
	if t == EV.resize or t == EV.show then
		if row and id(watched) == id(row.p) then later()                 -- Fusion places its own buttons after this
		elseif not byId[id(watched)] then placeList() later() end
		return
	end
	if t == EV.wheel then
		if across and (wheelOver[id(watched)] or inRow > 0 and byId[id(watched)]) and alive(across) then
			sendEvent(across.p, ev)                                  -- a scroll bar takes the wheel in both directions
			local bits = ffi.cast(u16p, ev) + 9
			bits[0] = bit.bor(bits[0], 4)                            -- also at its end: nothing below may scroll or zoom
			return true
		end
		return
	end
	if t ~= EV.release and t ~= EV.menu and t ~= EV.mouse and t ~= EV.press and t ~= EV.double then return end
	local i = byId[id(watched)]
	if not i then return end
	last = now
	if t == EV.press or t == EV.double then
		if not (drag and drag.moved) then dragPress(i, ev) return end
		return true                                                  -- another mouse button while dragging
	end
	if drag and drag.i == i then
		local x, y, button, held = 0, 0, 0, 0
		if t ~= EV.menu then x, y, button, held = mouseAt(ev) end
		if t == EV.mouse then
			if bit.band(held, 1) == 0 then return end
			dragTo(x, y)
			return drag.moved
		end
		if drag.moved then
			if t == EV.release and button == 1 then
				local from, to = i, drag.slot
				U.KillTimer(main, 1)
				drag = nil
				setDown(watched, false)
				if to ~= from and U.IsWindow(helper) ~= 0 then
					moving = true
					send(OUT.move, from + to * 65536)
					later()
				else
					endDrag()
					if to ~= from then tip(i, "The preset helper isn't running") end
				end
			end
			return true                                              -- no click, no menu
		end
		if t == EV.release then drag = nil end
	end
	if t == EV.mouse then return end
	if t == EV.release then
		if isDown(watched) then
			local shift = bit.band(ffi.cast(ints, ev)[6], 0x02000000) ~= 0      -- QInputEvent: the keys held, at 24
			if not send(OUT.click, i + (shift and 65536 or 0)) then tip(i, "The preset helper isn't running") end
		end
	else
		if items[i].name then U.PostMessageA(main, MSG.menu, i, 0) else send(OUT.right, i) end
		return true                                                  -- not the list's own menu
	end
end

-- ---------------- the rows of the list with their checkmarks ----------------
-- One line per row: depth <tab> state <tab> text. State: 2 checked, 1 partly, 0 not, -1 this row has no checkmark.
local variant, str1 = M.typ("uint64_t[2]")(), ptr1()
local function utf8(s)                                           -- a QString* as Lua text
	local d = ffi.cast(intpp, s)[0]                              -- QArrayData: ref, size, alloc, (pad), offset
	local n, p = d[1], ffi.cast(u16p, ffi.cast(charp, d) + d[4])
	local t, i = {}, 0
	while i < n do
		local c = p[i]
		if c >= 0xD800 and c < 0xDC00 and i + 1 < n then i = i + 1 c = 0x10000 + (c - 0xD800) * 1024 + (p[i] - 0xDC00) end
		if c < 32 then t[#t + 1] = " "
		elseif c < 0x80 then t[#t + 1] = string.char(c)
		elseif c < 0x800 then t[#t + 1] = string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64)
		elseif c < 0x10000 then t[#t + 1] = string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
		else t[#t + 1] = string.char(0xF0 + math.floor(c / 262144), 0x80 + math.floor(c / 4096) % 64, 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64) end
		i = i + 1
	end
	return table.concat(t)
end
local function itemData(item, column, role, read)
	ffi.cast(DataFn, ffi.cast(voidppp, item)[0][2])(item, variant, column, role)     -- QTreeWidgetItem::data, slot 2
	local r
	if isValid(variant) then r = read() end
	freeVariant(variant)
	return r
end
local function asInt() return toInt(variant, nil) end
local function asText() toString(variant, str1) local s = utf8(str1) freeString(str1) return s end
local function rows()
	if not alive(tree) then return nil end
	local out, cols = {}, columnCount(tree.p)
	local function walk(item, depth)
		if item == nil or #out >= 5000 or depth > 20 then return end
		local text, state
		for c = 0, cols - 1 do
			if not text or text == "" then text = itemData(item, c, 0, asText) end      -- DisplayRole
			if not state then state = itemData(item, c, 10, asInt) end                  -- CheckStateRole
		end
		out[#out + 1] = depth .. "\t" .. (state or -1) .. "\t" .. (text or "")
		for i = 0, childCount(item) - 1 do walk(childItem(item, i), depth + 1) end
	end
	for i = 0, topCount(tree.p) - 1 do walk(topItem(tree.p, i), 0) end
	return out
end
local function answerWith(kind, lines)                           -- the helper asks, and gets this before its question returns
	if not helper or U.IsWindow(helper) == 0 then return 0 end
	local text = table.concat(lines, "\n")
	local d = ffi.new("VP_COPYDATA", kind, #text, text)
	local answer = uptr1()
	if U.SendMessageTimeoutA(helper, 0x4A, 0, ffi.cast(intptr, ffi.cast(voidp, d)), 2, 1000, answer) == 0 then return 0 end
	return tonumber(answer[0])
end
local function sendRows(number)
	local r = rows()
	if not r then return 0 end
	table.insert(r, 1, tostring(number))
	return answerWith(3, r)
end

-- ---------------- the keys selected in the Spline panel ----------------
-- Only looks, through functions Fusion itself uses for drawing the curves. All of them are found by name; should another
-- Resolve version lack one, or build its panel differently, the answer is a line "!reason" and nothing is guessed.
local sendKeys, selectAgain, testKeys, sendName
do
local F = "fusionsystem.dll"
local fusion
local QT_PART = 0x340                                          -- where the Qt object sits inside a Fusion view (checked below)
local function loadFusion()
	local f = {
		window = M.address(F, "??_7SplineWindow@Fusion@@6B?$FuViewQtT@VFuWidget@Fusion@@@1@@"),
		windowQt = M.address(F, "??_7SplineWindow@Fusion@@6BQObject@@@"),
		graph = M.address(F, "??_7GraphView@Fusion@@6B@"),
		graphQt = M.address(F, "??_7GraphView@Fusion@@6BQObject@@@"),
		getView = fn(F, "?GetView@SplineWindow@Fusion@@QEAAPEAVGraphView@2@XZ", "void*(*)(void*)"),
		count = fn(F, "?GetOperatorCount@GraphView@Fusion@@QEAAIXZ", "unsigned int(*)(void*)"),
		curve = fn(F, "?IsActiveSpline@GraphView@Fusion@@IEAAPEAVSpline@2@H@Z", "void*(*)(void*, int)"),
		name = fn(F, "?GetName@Operator@Fusion@@QEAAPEADXZ", "const char*(*)(void*)"),
		keyCount = fn(F, "?GetKeyPointCount@Spline@Fusion@@QEAAHXZ", "int(*)(void*)"),
		nextKey = fn(F, "?NextKPt@Spline@Fusion@@QEAAPEAUKeyPoint@2@PEAU32@@Z", "void*(*)(void*, void*)"),    -- nil: the first one
		selected = fn(F, "?IsPointSelected@GraphView@Fusion@@IEAA_NPEAUKeyPoint@2@HH@Z", "bool(*)(void*, void*, int, int)"),
	}
	-- a key's time is its second number: the function that looks a key up by time subtracts exactly that one
	local code = ffi.string(ffi.cast(charp, M.address(F, "?IsKeyPoint@Spline@Fusion@@QEAAPEAUKeyPoint@2@NPEAH@Z")), 128)
	if not code:find("\xF2\x0F\x5C\x40\x08", 1, true) then error("keys are stored differently") end      -- subsd xmm0, [rax+8]
	-- where the marks are, for putting them back: only when the function above reads them from exactly there
	local look = ffi.string(ffi.cast(charp, M.address(F, "?IsPointSelected@GraphView@Fusion@@IEAA_NPEAUKeyPoint@2@HH@Z")), 100)
	f.marks = look:find("\x49\x8B\x82\xE8\x04\x00\x00", 1, true)       -- mov rax, [view+4E8h]    a table per curve
		and look:find("\x48\x8B\x4A\x28", 1, true)                      -- mov rcx, [table+28h]   one byte per key
		and look:find("\x44\x3B\x42\x20", 1, true) and true or false    -- cmp key, [table+20h]   how many
	f.redraw = fn(F, "?InvalidateView@GraphView@Fusion@@UEAAXE@Z", "void(*)(void*, int)")
	return f
end
local doublep = M.typ("double*")
local update = fn(W, "?update@QWidget@@QEAAXXZ", "void(*)(void*)")
local voidppp3, bytep = M.typ("void***"), M.typ("uint8_t*")
-- "curve <tab> time" for every selected key of a shown curve. again: { [curve] = { times } } selects those keys first, the
-- way Fusion's own "select all" does it (its mark of the key is set)
local function selectedKeys(graph, again)
	local f, out, set = fusion, {}, 0
	if ffi.cast(voidpp, graph)[0] ~= f.graph or ffi.cast(voidpp, ffi.cast(charp, graph) + QT_PART)[0] ~= f.graphQt then return { "!another view" } end
	for i = 0, math.min(tonumber(f.count(graph)), 5000) - 1 do
		local s = f.curve(graph, i)
		if s ~= nil then
			local n, k, name = f.keyCount(s), f.nextKey(s, nil), nil
			local times, marks, room = again and again[ffi.string(f.name(s))], nil, 0
			if times and f.marks then
				local a = ffi.cast(charp, ffi.cast(voidppp3, ffi.cast(charp, graph) + 0x4e8)[0][i])
				if a ~= nil then marks, room = ffi.cast(bytep, ffi.cast(voidpp, a + 0x28)[0]), ffi.cast(M.typ("int*"), a + 0x20)[0] end
			end
			for j = 0, n - 1 do
				if k == nil then break end
				if marks ~= nil and j < room then
					for _, t in ipairs(times) do
						if math.abs(ffi.cast(doublep, k)[1] - t) < 0.001 and marks[j] == 0 then marks[j] = 1 set = set + 1 end
					end
				end
				if f.selected(graph, k, j, i) then
					name = name or ffi.string(f.name(s))
					out[#out + 1] = name .. "\t" .. string.format("%.10g", ffi.cast(doublep, k)[1])
				end
				k = f.nextKey(s, k)
				if #out >= 20000 then return out, set end
			end
		end
	end
	return out, set
end
local function splineView()                                      -- the view beside our list
	if not fusion then
		local ok, r = pcall(loadFusion)
		if not ok then log("selected keys: " .. tostring(r)) return nil, "!this Resolve version is not known" end
		fusion = r
	end
	if not alive(tree) then return nil, "!no list" end
	local w = tree.p
	for _ = 1, 30 do
		w = q.parent(w)
		if w == nil then break end
		if ffi.cast(voidpp, w)[0] == fusion.windowQt then
			local window = ffi.cast(charp, w) - QT_PART
			if ffi.cast(voidpp, window)[0] ~= fusion.window then break end
			local g = fusion.getView(window)
			if g ~= nil then return g end
			break
		end
	end
	return nil, "!no view"
end
function sendKeys(number)
	local g, why = splineView()
	local r = g and selectedKeys(g) or { why }
	table.insert(r, 1, tostring(number))
	return answerWith(4, r)
end
function sendName()
	if not alive(ask.field) or not alive(ask.box) then return 0 end
	fieldText(ask.field.p, str1)
	local name = utf8(str1)
	freeString(str1)
	hide(ask.box.p)
	if not ask.which or ask.gen ~= gen then return 0 end
	return answerWith(6, { ask.which .. "\t" .. gen .. "\t" .. name })
end
function selectAgain(text)                                 -- the same lines as sendKeys gives
	local g = splineView()
	if not g then return 0 end
	local want = {}
	for name, t in text:gmatch("([^\t\n]+)\t([^\n]+)") do
		want[name] = want[name] or {}
		table.insert(want[name], tonumber(t))
	end
	local _, set = selectedKeys(g, want)
	if set and set > 0 then
		fusion.redraw(g, 1)
		update(ffi.cast(charp, g) + QT_PART)
	end
	return 1 + (set or 0)
end
function testKeys(g, again) fusion = fusion or loadFusion() return selectedKeys(g, again) end
end

-- an object of Qt's plainest class, with our own function in the place of eventFilter
do
	local std = ffi.cast(voidpp, M.address(Q, "??_7QObject@@6B@"))
	if std[5] ~= M.address(Q, "?eventFilter@QObject@@UEAA_NPEAV1@PEAVQEvent@@@Z") then error("this Qt is laid out differently") end
	M.filterCallback = ffi.cast(M.typ("bool(*)(void*, void*, void*)"), function(_, watched, ev)
		local was, p = now, owner[id(watched)]
		if p then use(p) end
		local r = guard("event", onEvent, watched, ev) == true
		use(was.gone and blank() or was)
		return r
	end)
	M.table = ffi.new("void*[13]")
	for i = -1, 11 do M.table[i + 1] = std[i] end
	M.table[6] = ffi.cast(voidp, M.filterCallback)
	filter = malloc(64)
	newObject(filter, nil)
	ffi.cast(voidpp, filter)[0] = M.table + 1
end

-- ---------------- messages from the helper ----------------
local function unescape(s) return (s:gsub("\\n", "\n")) end
local function onList(text)
	-- first line: generation, helper window; then one line per button: tooltip <tab> style
	local first = true
	local new = {}
	for line in text:gmatch("[^\r\n]+") do
		if first then
			local g, h = line:match("^(%d+)\t(%d+)$")
			if not g then error("bad list") end
			gen, helper, first = tonumber(g), ffi.cast(voidp, ffi.cast(uptr, tonumber(h))), false
		else
			local t, s, name = line:match("^([^\t]*)\t([^\t]+)\t?(.*)$")      -- only own presets have the third part, "=" and the name
			if t then new[#new + 1] = { tip = unescape(t), style = s, name = name:match("^=(.*)$") } end
		end
	end
	local more = #items > 0 and #new > #items                    -- one was added: it and the plus are at the end
	items = new
	moving = false
	all(function()
		build()
		if more and inRow > 0 and alive(across) then scrollTo(across.p, scrollMax(across.p)) end
	end)
	return 1
end
local function onMessage(h, msg, w, l)
	if msg == 0x4A then                                              -- WM_COPYDATA
		local d = ffi.cast(CopyData, l)
		local text = ffi.string(d.data, d.size)
		if d.kind == 1 then return onList(text) end
		if d.kind == 2 then                                          -- number <tab> text
			local i, s = text:match("^(%d+)\t(.*)$")
			if i then use(active()) tip(tonumber(i), unescape(s)) end
			return 1
		end
		if d.kind == 5 then use(active()) return selectAgain(text) end
		if d.kind == 7 then                                          -- the row's colour: go there; nothing: into the list
			OPT.row = text ~= "" and text or nil
			all(function() clear() dropRow() build() end)
			log(OPT.row and "into Fusion's row" or "into the list")
			return 1
		end
		return 0
	elseif msg == MSG.attach then return attach() and 1 or 0
	elseif msg == MSG.status then                                    -- 1: there are panels and none was lost, 2: buttons shown, 4: no panel is open, 8: new comps are signalled
		use(active())
		local whole = #panels > 0
		for _, p in ipairs(panels) do whole = whole and alive(p.tree) and alive(p.view) end
		return (whole and 1 or 0) + (anyShown() and 2 or 0) + (alive(tree) and not q.isVisible(tree.p) and 4 or 0) + (alive(area) and 8 or 0) + #buttons * 256
	elseif msg == MSG.answer then                                    -- w: button (0: all), l: 1 waiting, 0 done
		all(function()
			for i, b in ipairs(buttons) do
				if (tonumber(w) == 0 or tonumber(w) == i) and alive(b) then setDown(b.p, l ~= 0) end
			end
		end)
		return 1
	elseif msg == MSG.lost then
		if not lostOne() then send(OUT.lost, 0) end
		return 1
	elseif msg == MSG.place then
		posted = false
		all(function() if now.dirty then now.dirty = false place() end end)
		return 1
	elseif msg == MSG.rows then use(active()) return sendRows(tonumber(w))
	elseif msg == MSG.keys then use(active()) return sendKeys(tonumber(w))
	elseif msg == MSG.menu then use(active()) return openMenu(tonumber(w))
	elseif msg == MSG.field then use(active()) return openField()
	elseif msg == MSG.named then return sendName()
	elseif msg == MSG.off then
		dropNote()
		all(detach)
		if alive(area) then removeFilter(area.p, filter) end
		area = nil
		dropMenu()
		U.KillTimer(main, 1)
		U.KillTimer(main, 2)
		log("off")
		U.PostMessageA(h, 0x10, 0, 0)                                -- WM_CLOSE: the window goes last
		return 1
	end
end
do
	local proc = ffi.cast("VP_WNDPROC", function(h, msg, w, l)
		if msg == 0x4A or (msg > APP and msg <= APP + 11) then
			local was = now
			local r = guard("message " .. msg, onMessage, h, msg, w, l) or 0
			use(was.gone and blank() or was)
			return r
		end
		if msg == 0x113 then                                           -- WM_TIMER
			local was = now
			if tonumber(w) == 2 then guard("search", searchTimer) else guard("timer", dragTimer) end
			use(was.gone and blank() or was)
			return 0
		end
		return U.DefWindowProcA(h, msg, w, l)
	end)
	M.proc = proc
	local c = ffi.new("VP_WNDCLASS")
	c.proc, c.instance, c.name = proc, C.GetModuleHandleA(nil), WINDOW_CLASS
	U.UnregisterClassA(WINDOW_CLASS, c.instance)                     -- of an earlier copy that has ended
	if U.RegisterClassA(c) == 0 then error("the window class is taken") end
	main = U.CreateWindowExA(0, WINDOW_CLASS, "Spline Presets", 0, 0, 0, 0, 0, ffi.cast(voidp, ffi.cast(M.typ("intptr_t"), -3)), nil, c.instance, nil)
	if main == nil then error("no message window") end
end
local function look()                                              -- for the tests: the panel in use, up to date
	local was, p = now, active()
	use(p)
	use(blank())
	use(was.gone and blank() or was)
	return p
end
VizionButtons = { M = M, attach = attach, place = place, panels = function() return panels end,
	buttons = function() return look().buttons end, row = function() local p = look() return p.cover, p.content, p.across end, onList = onList, ask = function() return ask end,
	selectedKeys = testKeys }
log("ready")
return "ready"
'''


INSTALL = r'''
-- Puts BUTTONS into Resolve. Arguments: BUTTONS, Resolve's window [, options]
--
-- BUTTONS gets a Lua state of its own that only the interface thread uses. It is made ready here, then handed over:
-- a message hook on the interface thread meets one message of ours and calls lua_pcall there, from a few bytes of
-- native code. Nothing of Fusion's shared Lua state is called from over there and nothing stays in it: a callback
-- kept in it breaks when other scripts drop "ffi" and load it anew.
local BUTTONS, hwnd, options = ...
jit.off()
local ffi = require("ffi")
for _, d in ipairs{
	"void* GetModuleHandleA(const char*);", "void* GetProcAddress(void*, const char*);",
	"unsigned long GetCurrentProcessId();", "unsigned long GetWindowThreadProcessId(void*, unsigned long*);",
	"void* SetWindowsHookExA(int, void*, void*, unsigned long);", "int UnhookWindowsHookEx(void*);",
	"unsigned int RegisterWindowMessageA(const char*);", "intptr_t SendMessageA(void*, unsigned int, uintptr_t, intptr_t);",
	"void* VirtualAlloc(void*, size_t, unsigned long, unsigned long);",
	"int VirtualProtect(void*, size_t, unsigned long, unsigned long*);",
	"typedef struct lua_State lua_State;",
	"lua_State* luaL_newstate(void);", "void luaL_openlibs(lua_State*);", "int luaL_loadstring(lua_State*, const char*);",
	"void lua_pushstring(lua_State*, const char*);",
} do pcall(ffi.cdef, d) end
local C, U, lua = ffi.C, ffi.load("user32"), ffi.load("lua5.1.dll")

local function log(t)
	local f = io.open(os.getenv("TEMP") .. "\\VizionTools-qt.log", "a")
	if f then f:write(os.date("%H:%M:%S "), "install: ", tostring(t), "\n") f:close() end
end

local START = [==[
	local BUTTONS, options = ...
	local ok, e = pcall(function()
		local f, e = loadstring(BUTTONS, "=buttons")
		if not f then error(e) end
		return f(loadstring("return " .. options)())
	end)
	if not ok then
		local f = io.open(os.getenv("TEMP") .. "\\VizionTools-qt.log", "a")
		f:write(os.date("%H:%M:%S "), "the buttons did not start: ", tostring(e), "\n") f:close()
	end
]==]

local ok, e = pcall(function()
	local h = ffi.cast("void*", ffi.cast("uintptr_t", hwnd))
	local pid = ffi.new("unsigned long[1]")
	local owner = U.GetWindowThreadProcessId(h, pid)
	if owner == 0 or pid[0] ~= C.GetCurrentProcessId() then error("not Resolve's window") end

	-- the new state, complete except for the first run
	local L = lua.luaL_newstate()
	if L == nil then error("no new Lua state") end
	lua.luaL_openlibs(L)
	if lua.luaL_loadstring(L, START) ~= 0 then error("the start does not compile") end
	lua.lua_pushstring(L, BUTTONS)
	lua.lua_pushstring(L, options or "{}")

	-- the native filter: hands every message on, except ours, which runs lua_pcall(L, 2, 0, 0)
	local message = U.RegisterWindowMessageA("VizionTools.Start")
	if message == 0 then error("no message") end
	local function address(dll, name)
		local p = C.GetProcAddress(C.GetModuleHandleA(dll), name)
		if p == nil then error("missing " .. name) end
		return p
	end
	local b = {}
	local function add(...) for _, v in ipairs{...} do b[#b + 1] = v end end
	local function addPtr(p)
		local raw = ffi.new("uintptr_t[1]", ffi.cast("uintptr_t", p))
		local c = ffi.cast("uint8_t*", raw)
		for i = 0, 7 do add(c[i]) end
	end
	add(0x85, 0xC9)                                          -- test ecx, ecx
	add(0x78, 57)                                            -- js next
	add(0x41, 0x81, 0x78, 0x10)                              -- cmp dword [r8+16], message
	for i = 0, 3 do add(math.floor(message / 256 ^ i) % 256) end
	add(0x75, 47)                                            -- jne next
	add(0x48, 0x83, 0xEC, 0x28)                              -- sub rsp, 28h
	add(0x48, 0xB9) addPtr(L)                                -- mov rcx, L
	add(0xBA, 2, 0, 0, 0)                                    -- mov edx, 2
	add(0x45, 0x31, 0xC0, 0x90, 0x90, 0x90)                  -- xor r8d, r8d
	add(0x45, 0x31, 0xC9)                                    -- xor r9d, r9d
	add(0x48, 0xB8) addPtr(address("lua5.1.dll", "lua_pcall"))
	add(0xFF, 0xD0)                                          -- call rax
	add(0x48, 0x83, 0xC4, 0x28)                              -- add rsp, 28h
	add(0x31, 0xC0, 0xC3)                                    -- xor eax, eax / ret
	assert(#b == 61)                                         -- next:
	add(0x4D, 0x89, 0xC1)                                    -- mov r9, r8
	add(0x49, 0x89, 0xD0)                                    -- mov r8, rdx
	add(0x89, 0xCA)                                          -- mov edx, ecx
	add(0x31, 0xC9)                                          -- xor ecx, ecx
	add(0x48, 0xB8) addPtr(address("user32.dll", "CallNextHookEx"))
	add(0xFF, 0xE0)                                          -- jmp rax
	local mem = C.VirtualAlloc(nil, 4096, 0x3000, 0x04)
	if mem == nil then error("no memory") end
	local p = ffi.cast("uint8_t*", mem)
	for i, v in ipairs(b) do p[i - 1] = v end
	if C.VirtualProtect(mem, 4096, 0x20, ffi.new("unsigned long[1]")) == 0 then error("not executable") end

	local hook = U.SetWindowsHookExA(4, mem, nil, owner)     -- WH_CALLWNDPROC, only that thread
	if hook == nil then error("no hook") end
	U.SendMessageA(h, message, 0, 0)                         -- waits until the buttons have started
	U.UnhookWindowsHookEx(hook)
	-- from here on the new state belongs to the interface thread
end)
log(ok and "done" or e)
'''


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        log("failed:", repr(e))
        raise
