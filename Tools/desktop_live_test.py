#!/usr/bin/env python3
"""Live test of desktop control (Take Over, Hand Back, the screen's own window, Stop) on this Mac's REAL screen.

    Tools/desktop_live_test.py                # the input checks, no model call and no chat on the server
    Tools/desktop_live_test.py --model        # also real model turns: Stop, Take Over, Hand Back, the Stop bar
    Tools/desktop_live_test.py --only stopbar # one part: input, window, model, arrows, stopbar (the last three use the model)

IT TAKES OVER THE REAL POINTER AND KEYBOARD for about two minutes (five with --model). Don't touch the Mac
while it runs, and run it only on purpose: it is in no test group, and Tools/test-groups.sh never starts it.

What it does to the Mac:
  - Opens a scratch TextEdit document (sixty numbered lines, a file in a temporary folder) at the right of the
    main screen, and closes and deletes it at the end. Every click, key and scroll it sends lands in that
    document: before each one it checks that TextEdit is the app in front, and stops if it isn't.
  - Starts this checkout's Debug build (build/dd) with LINDA_DESKTOP_FORCE_LIVE=1, so this Mac's own Tether
    device shows as a live screen, and puts its window at the left of the screen. The clicks and keys go
    Linda → Open WebUI → Tether → this Mac's screen, the way a person's do with another Mac's.
  - The clipboard: Paste is tested, and Tether pastes through the clipboard. Its text is put back at the end
    (a picture or file on the clipboard is not).
  - --model: two or three chats on the signed-in server, asked for screenshots (and one press of fn, see below), deleted
    at the end (--keep leaves them).
  - Arrow keys: one arrow key pressed through Tether leaves macOS's Fn state on for every key Tether presses
    afterwards, in later sessions too: E then opens the emoji picker, F is full screen, H shows the desktop.
    So no part presses one but `arrows` (--model), which shows the fault and has the model press fn, the one
    thing that turns it off. Each run first checks for it with a single e, and without --model stops there.

Needs: Open WebUI Tether running on this Mac with Screen Recording and Accessibility allowed, one display, the
Debug build signed in. LINDA_DESKTOP_MACHINE names the device when there are several.

Every check prints PASS or FAIL with what was read back from TextEdit. KNOWN lines are Tether's own faults
(see `paste` and `part_arrows` below): they are reported, not counted.
"""
import argparse
import json
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from linda_ui import AutomationError, Linda, ROOT  # noqa: E402

LINES = 60
FONT = 24
# The scratch document's window and Linda's, in points from the main screen's top left (set in place()).
DOC = (0, 0, 0, 0)
HAND_BACK = "I took over the desktop for a moment. Look at the screen again and continue."
PROMPT = ("UITest desktop: use the manage_desktop tool to take a screenshot of this Mac and tell me in one short "
          "sentence what is on it. Do that eight times in a row, one screenshot after another. Only take "
          "screenshots: do not click, type, scroll or press any key.")
SHIFTED = "ABC !@#$%^&*()_+{}|:<>?~"
FN_PROMPT = ('UITest desktop: call the manage_desktop tool exactly once with method "update" and actions '
             '[{"action": "key", "key": "fn"}] and nothing else. Do not click, type or scroll. Then reply with the single word done.')

results = []


class Abort(Exception):
    """Something is not as the test needs it: stop sending input."""


def report(kind, name, detail=""):
    results.append((kind, name))
    print(f"{kind}  {name}" + (f"\n      {detail}" if detail else ""), flush=True)


def check(name, ok, detail=""):
    report("PASS" if ok else "FAIL", name, detail)
    return ok


def osa(script, timeout=8):
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Abort("TextEdit doesn't answer (a menu or a panel of its own may be open)") from None
    if r.returncode != 0:
        raise Abort(f"osascript: {r.stderr.strip()}")
    return r.stdout[:-1] if r.stdout.endswith("\n") else r.stdout


def front_app():
    asn = subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()
    out = subprocess.run(["lsappinfo", "info", "-only", "name", asn], capture_output=True, text=True).stdout
    # Either `"LSDisplayName"="TextEdit"`, or the whole entry, which starts with the name in quotes.
    name = out.partition('"LSDisplayName"=')[2] or out
    return name.strip().partition('"')[2].partition('"')[0]


class Scratch:
    """The TextEdit document everything is typed into: a file in a temporary folder, deleted at the end. (A new
    untitled document won't do: macOS names one that is typed in after its text and keeps it in iCloud Drive.)"""

    NAME = "Linda desktop live test.rtf"

    def __init__(self):
        self.name = None
        self.folder = None
        self.was_running = subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True).returncode == 0
        self.filler = "\n".join(f"line {n:02d}" for n in range(1, LINES + 1)) + "\n"

    def open(self, bounds):
        x, y, w, h = bounds
        self.folder = tempfile.mkdtemp(prefix="linda-desktop-live-")
        path = Path(self.folder) / self.NAME
        body = "\\\n".join(self.filler.split("\n"))
        path.write_text("{\\rtf1\\ansi{\\fonttbl\\f0\\fswiss Helvetica;}\\f0\\fs%d %s}" % (FONT * 2, body))
        subprocess.run(["open", "-a", "TextEdit", str(path)], check=True)
        for _ in range(40):
            time.sleep(0.25)
            if self.NAME in osa('tell application "TextEdit" to get name of every document'):
                break
        else:
            raise Abort("TextEdit didn't open the scratch document")
        self.name = self.NAME
        osa(f'''tell application "TextEdit"
            activate
            set bounds of (first window whose name is "{self.name}") to {{{x}, {y}, {x + w}, {y + h}}}
        end tell''')
        if self.text() != self.filler:
            raise Abort(f"the scratch document doesn't read back as written: {self.text()[:40]!r}")

    def text(self):
        return osa(f'tell application "TextEdit" to get text of document "{self.name}"')

    def lines(self):
        return self.text().split("\n")

    def reset(self):
        osa(f'''tell application "TextEdit"
            set text of document "{self.name}" to "{self.filler}"
            set size of text of document "{self.name}" to {FONT}
        end tell''')

    def activate(self):
        osa(f'''tell application "TextEdit"
            activate
            set index of (first window whose name is "{self.name}") to 1
        end tell''')

    def close(self):
        try:
            if self.name:
                osa(f'tell application "TextEdit" to close document "{self.name}" saving no')
                if not self.was_running and osa('tell application "TextEdit" to count documents') == "0":
                    osa('tell application "TextEdit" to quit')
        finally:
            self.name = None
            if self.folder:
                shutil.rmtree(self.folder, ignore_errors=True)
                self.folder = None


class Live:
    def __init__(self, ui, doc, machine):
        self.ui, self.doc, self.machine = ui, doc, machine
        self.screen = (0, 0)

    # What Linda holds

    def state(self, **args):
        return self.ui.call("desktopLive", **args)

    def sent(self):
        return [json.loads(s) for s in self.state()["sent"]]

    def clear(self):
        self.state(clear=True)

    def wait_state(self, what, predicate, timeout=20):
        return self.ui.wait(lambda u: (lambda s: s if predicate(s) else None)(self.state()), timeout=timeout,
                            interval=0.3, what=what)

    def front(self):
        """Linda in front, its window the one typed in, as when a person works in it. (`activate` from inside the
        app is only a request, which macOS turns down while another app is in front.)"""
        subprocess.run(["open", str(self.ui.app_path)], check=True)
        self.wait_state("Linda to be in front", lambda s: s["active"], timeout=10)
        time.sleep(0.5)

    # Input, sent as AppKit events to Linda's screen view. With Linda in front they go through its window, as a
    # person's do. The machine's own click then puts TextEdit in front (the machine is this Mac), and from there
    # the hook hands them to the screen's view itself: a window in the background keeps a first click.

    def offset(self, sx, sy):
        """A point of the real screen as an offset from the centre of Linda's picture of it."""
        mark = self.ui.find(id="desktop.screen")[0]["frame"]
        pw, ph = self.state()["picture"]
        scale = min(mark[2] / pw, mark[3] / ph)  # the picture keeps its shape inside the view
        return ((sx / self.screen[0] - 0.5) * pw * scale, (sy / self.screen[1] - 0.5) * ph * scale)

    def click(self, sx, sy, expect_front=True):
        dx, dy = self.offset(sx, sy)
        self.ui.click(id="desktop.screen", dx=dx, dy=dy)
        time.sleep(0.8)
        if expect_front:
            self.need_textedit()

    def need_textedit(self):
        for _ in range(10):
            if front_app() == "TextEdit":
                return
            time.sleep(0.3)
        raise Abort(f"TextEdit is not the app in front ({front_app()!r} is): not typing")

    def type(self, text):
        """Types as a person does: Shift goes down before a character that needs it and up after."""
        self.need_textedit()
        plain = ""
        for ch in text:
            if ch.isupper() or ch in '!@#$%^&*()_+{}|:"<>?~':
                if plain:
                    self.ui.type(plain)
                    plain = ""
                    time.sleep(0.05)
                self.ui.call("flags", key="shift", modifiers=["shift"])
                time.sleep(0.08)
                self.ui.type(ch)
                time.sleep(0.04)
                self.ui.call("flags", key="shift", modifiers=[])
                time.sleep(0.06)
            else:
                plain += ch
        if plain:
            self.ui.type(plain)
        time.sleep(0.7)

    def shortcut(self, key, modifier="cmd"):
        """A modifier held, a key, the modifier let go."""
        self.need_textedit()
        self.ui.call("flags", key=modifier, modifiers=[modifier])
        time.sleep(0.15)
        self.ui.key(key, modifiers=[modifier])
        time.sleep(0.15)
        self.ui.call("flags", key=modifier, modifiers=[])
        time.sleep(0.5)

    def wheel(self, sx, sy, dy):
        dx, oy = self.offset(sx, sy)
        self.ui.call("wheel", id="desktop.screen", dy=dy, offsetX=dx, offsetY=oy)
        time.sleep(1.0)

    def line_with(self, marker):
        """The number (from 1) of the document's line that holds `marker`, and the line."""
        for n, line in enumerate(self.doc.lines(), 1):
            if marker in line:
                return n, line
        return 0, ""


def place(live):
    """Linda at the left, the scratch document at the right; nothing of Linda's over the document."""
    global DOC
    s = live.state()
    if len(s["screens"]) != 1:
        print(f"      note: {len(s['screens'])} displays; the test uses the main one, as Tether does")
    _, _, width, height = s["screens"][0]
    live.screen = (width, height)
    vx, vy, vw, vh = s["visible"][0]  # without the menu bar and the Dock
    live.state(frame=[vx, vy + 10, int(vw * 0.56), vh - 20])
    x, y, w, h = live.state()["window"]
    DOC = (x + w + 12, vy + 20, vx + vw - (x + w) - 24, vh - 40)
    if DOC[2] < 420:
        raise Abort(f"no room beside Linda's window for the document on a screen {width} points wide")


def points():
    """Three places in the document, 200 points apart, to the right of its short lines."""
    x = DOC[0] + DOC[2] - 120
    return [(x, DOC[1] + 180), (x, DOC[1] + 380), (x, DOC[1] + 580)]


def show_live_card(live):
    """A reply that used the machine's desktop, with no model call: the live card on the real screen stream."""
    ui = live.ui
    ui.new_chat()
    time.sleep(1)
    ui.call("fakeDesktopReply", machine=live.machine, show=True, unsaved=True)
    ui.wait_for(id="desktop.card", timeout=15)
    live.wait_state("the screen to be live", lambda s: s["phase"] == "live" and s["picture"][0] > 0, timeout=40)
    s = live.state()
    pw, ph = s["picture"]
    check("the card shows this Mac's screen live", s["forcedLive"] and s["frames"] > 0,
          f"picture {pw}x{ph}, {s['frames']} parts drawn, status {s['status']!r}")
    if abs(pw / ph - live.screen[0] / live.screen[1]) > 0.02:
        raise Abort(f"the picture ({pw}x{ph}) is not the main screen's shape {live.screen}: clicks would land elsewhere")


def take_over(live, how="card"):
    ui = live.ui
    if how == "card":
        ui.click(id="desktop.takeOver")
    else:
        live.state(toolbar="Take Over")  # the button in the screen's own window's toolbar
    live.wait_state("control", lambda s: s["controlling"], timeout=10)


# MARK: Tether's Fn fault

def probe_key(ui, machine, code):
    """One key pressed on the machine through the hook's own stream, whatever Linda shows."""
    ui.wait(lambda u: u.call("desktopProbe", machine=machine)["phase"] == "live", timeout=40, interval=2, what="the probe's stream")
    ui.call("desktopProbe", machine=machine, key=code, down=True)
    time.sleep(0.06)
    ui.call("desktopProbe", machine=machine, key=code, down=False)
    time.sleep(0.7)


def fn_stuck(live):
    """Whether macOS's Fn state is on for Tether's keys: then E opens the emoji picker instead of typing e, and
    A, C, D, F, H, M, N and Q are system shortcuts too. An arrow key pressed through Tether leaves it on, for
    every later session, until something presses fn. Checked with the one harmless letter, before any other."""
    ui, doc = live.ui, live.doc
    doc.activate()
    live.need_textedit()
    before = doc.text()
    probe_key(ui, live.machine, "KeyE")
    if len(doc.text()) == len(before) + 1:
        doc.reset()
        return False
    probe_key(ui, live.machine, "Escape")  # closes the emoji picker
    return True


def press_fn(live, chats):
    """Asks the model to press fn through Tether's tool (the stream Linda types on has no code for fn)."""
    ui = live.ui
    ui.click(id="chat.field")
    time.sleep(0.3)
    ui.type(FN_PROMPT)
    ui.key("return")
    start = time.time()
    while time.time() - start < 180:
        time.sleep(3)
        turn = ui.call("desktopTurn")
        if turn.get("chatId") and turn["chatId"] not in chats:
            chats.append(turn["chatId"])
        chat = ui.chat()
        messages = chat.get("messages", [])
        if not chat["isStreaming"] and messages and messages[-1]["role"] == "assistant" and messages[-1]["done"] and time.time() - start > 6:
            break
    else:
        ui.key(".", modifiers=["cmd"])
    time.sleep(1)


def part_arrows(live, chats):
    """Tether's arrow keys leave Fn on. Shown with a real arrow key in control, then put right with the model's fn."""
    ui, doc = live.ui, live.doc
    p1, _, _ = points()
    if not ui.exists(id="desktop.card"):
        show_live_card(live)
    doc.reset()
    live.front()
    if not live.state()["controlling"]:
        take_over(live)
    live.click(*p1)
    live.click(*p1)
    live.type("71")
    live.clear()
    ui.key("left")
    time.sleep(0.5)
    live.type("2")
    sent = [(m["code"], m["down"]) for m in live.sent() if m["type"] == "key"]
    _, line = live.line_with("72")
    check("an arrow key in control arrives", line.endswith("721") and ("ArrowLeft", True) in sent, f"read back: {line!r}; sent {sent}")
    stuck = fn_stuck(live)
    report("KNOWN" if stuck else "PASS", "after an arrow key, letters still type",
           "e opened the emoji picker instead: Tether's arrow key left macOS's Fn state on (pyautogui posts the key with no "
           "event source, and nothing it can send from Linda's keys turns Fn off again)" if stuck else "")
    if stuck:
        live.front()
        if live.state()["controlling"]:
            ui.key("escape", modifiers=["ctrl", "cmd"])
            time.sleep(0.5)
        if not ui.call("desktopTurn").get("chatId"):  # the model part's chat when it ran, or else a new one
            ui.new_chat()
            time.sleep(1)
            ui.call("desktopTurn", machine=live.machine)
        press_fn(live, chats)
        check("fn pressed by the model turns the Fn state off again", not fn_stuck(live), "")
    ui.call("desktopProbe", machine=live.machine, stop=True)


# MARK: Parts

def part_input(live):
    """Take Over in the reply's card: clicks, keys, shortcuts, scrolling, paste, ⌃⌘Esc, Hand Back."""
    ui, doc = live.ui, live.doc
    p1, p2, p3 = points()
    show_live_card(live)
    live.front()
    before = doc.text()
    live.clear()
    # Before Take Over nothing is forwarded.
    dx, dy = live.offset(*p1)
    ui.click(id="desktop.screen", dx=dx, dy=dy)
    time.sleep(1)
    check("view only: a click on the screen sends nothing",
          live.sent() == [] and doc.text() == before and front_app() != "TextEdit", f"sent {live.sent()}; in front: {front_app()}")

    take_over(live)
    check("Take Over: the card is in control", live.state()["controlling"] and ui.exists(id="desktop.note"), "")

    # The first click, through Linda's window while it is in front: it reaches this Mac, and TextEdit comes forward.
    live.clear()
    live.click(*p1)
    mouse = [m for m in live.sent() if m["type"] == "mouse"]
    want = [round(p1[i] * live.state()["picture"][i] / live.screen[i]) for i in (0, 1)]
    check("a click through the card reaches this Mac: TextEdit comes to the front",
          front_app() == "TextEdit" and [m["buttons"] for m in mouse] == [1, 0]
          and all(abs(m["x"] - want[0]) <= 3 and abs(m["y"] - want[1]) <= 3 for m in mouse),
          f"screen point {p1} sent as {[(m['x'], m['y'], m['buttons']) for m in mouse]} of the {live.state()['picture']} picture; "
          f"in front: {front_app()}")

    # Clicks: three places 200 points apart; a marker typed after each shows where the caret went.
    found = []
    for marker, point in (("a1", p1), ("b2", p2), ("c3", p3)):
        live.click(*point)
        live.type(marker)
        found.append(live.line_with(marker))
    rows = [n for n, _ in found]
    ends = all(line.endswith(m) for (_, line), m in zip(found, ("a1", "b2", "c3")))
    check("typed keys arrive as the right characters", ends, f"lines read back: {[l for _, l in found]}")
    gaps = (rows[1] - rows[0], rows[2] - rows[1])
    pitch = 200 / gaps[0] if gaps[0] > 0 else 0
    check("clicks land where they point (three clicks 200 pt apart, evenly spaced lines)",
          rows[0] > 0 and gaps[0] > 0 and abs(gaps[0] - gaps[1]) <= 1 and 20 <= pitch <= 45,
              f"markers on lines {rows}: {gaps[0]} and {gaps[1]} lines per 200 pt, so {pitch:.1f} pt a line at {FONT} pt text")

    # Shifted characters.
    live.click(*p1)
    live.type(" " + SHIFTED)
    _, line = live.line_with("a1")
    check("shifted characters arrive (capitals and symbols)", line.endswith("a1 " + SHIFTED), f"read back: {line!r}")

    # Backspace and Return.
    live.click(*p2)
    live.type("78")
    ui.key("delete")
    ui.key("return")
    live.type("45")
    n, line = live.line_with("b2")
    after = doc.lines()[n] if n else ""
    check("Backspace and Return arrive", line.endswith("b27") and after == "45", f"read back: {line!r} then {after!r}")
    # No arrow keys here: one arrow key through Tether leaves macOS's Fn state on (see `arrows`).

    # Scrolling: the same place holds a later line after scrolling down, and the same one again after scrolling back.
    live.click(*p3)
    live.type("m1")
    row1, _ = live.line_with("m1")
    live.clear()
    live.wheel(*p3, dy=100)
    scroll = [m for m in live.sent() if m.get("scrollY")]
    live.click(*p3)
    live.type("m2")
    row2, _ = live.line_with("m2")
    live.wheel(*p3, dy=-100)
    live.click(*p3)
    live.type("m3")
    row3, line3 = live.line_with("m3")
    moved = scroll[0]["scrollY"] if scroll else 0
    expected = moved * live.screen[1] / live.state()["picture"][1] / pitch if pitch else 0
    check("scrolling moves the document",
          row2 > row1 and abs((row2 - row1) - expected) <= 2 and row3 == row1,
          f"line {row1} under the pointer, line {row2} after scrolling down by {moved:.0f} picture px "
          f"(about {expected:.1f} lines), line {row3} again after scrolling back ({line3!r})")

    doc.reset()
    paste(live, p1)

    # ⌘A, then typing replaces everything.
    live.click(*p2)
    live.shortcut("a")
    live.type("z9")
    text = doc.text()
    check("⌘A then typing replaces the whole text", text.strip() == "z9", f"text read back: {text[:60]!r}")
    for _ in range(3):
        live.shortcut("z")
    undone = doc.text()
    check("⌘Z undoes it", "line 01" in undone and "line 60" in undone, f"text read back: {undone[:40]!r}… ({len(undone)} characters)")
    doc.reset()

    # Shift and a letter with no time between them: Tether loses the Shift (the same fault as its paste).
    live.click(*p1)
    ui.call("flags", key="shift", modifiers=["shift"])
    ui.type("Q")
    ui.call("flags", key="shift", modifiers=[])
    time.sleep(0.8)
    got = next((line[-1] for line in doc.lines() if line.endswith(("Q", "q"))), "?")
    report("PASS" if got == "Q" else "KNOWN", "Shift and a key sent in the same instant",
           f"arrived as {got!r}" + ("" if got == "Q" else ": Tether presses the key 1 ms after Shift, before macOS has "
                                    "taken the Shift (pyautogui's DARWIN_CATCH_UP_TIME set to 0.001); a person's keys are further apart"))

    # ⌃⌘Esc hands back, with Linda in front as when a person presses it; the keys are not sent to the machine.
    live.front()
    live.clear()
    before = doc.text()
    ui.key("escape", modifiers=["ctrl", "cmd"])
    time.sleep(0.8)
    s = live.state()
    sent = live.sent()
    check("⌃⌘Esc hands back and is not forwarded",
          not s["controlling"] and all(m["type"] == "release" for m in sent) and doc.text() == before,
          f"controlling {s['controlling']}; sent {[m['type'] for m in sent]}")

    nothing_after_hand_back(live, p1)

    # The card's Hand Back button.
    take_over(live)
    live.click(*p1)
    live.type("h1")
    n, line = live.line_with("h1")
    ui.click(id="desktop.handBack")
    live.wait_state("the card to be view only", lambda s: not s["controlling"], timeout=10)
    check("Take Over again, then the card's Hand Back", n > 0 and not live.state()["controlling"], f"typed before it: {line!r}")
    nothing_after_hand_back(live, p1, name="after the Hand Back button nothing more is forwarded")


def nothing_after_hand_back(live, point, name="after ⌃⌘Esc nothing more is forwarded"):
    ui, doc = live.ui, live.doc
    live.clear()
    before = doc.text()
    dx, dy = live.offset(*point)
    ui.click(id="desktop.screen", dx=dx, dy=dy)
    time.sleep(0.3)
    try:
        ui.type("n")
    except AutomationError:
        pass
    ui.call("wheel", id="desktop.screen", dy=60, offsetX=dx, offsetY=dy)
    time.sleep(1.2)
    sent = live.sent()
    check(name, sent == [] and doc.text() == before, f"a click, a key and a scroll on the screen sent {sent}")


def paste(live, point):
    """⌘V in control sends this Mac's clipboard text as Tether's `paste` message, which copies it there and presses ⌘V."""
    ui, doc = live.ui, live.doc
    good = 0
    seen = []
    for n in range(1, 4):
        text = f"Paste-{n}-OK"
        subprocess.run(["pbcopy"], input=text.encode(), check=True)
        live.click(*points()[n - 1])
        live.type(f" p{n}=")
        live.clear()
        live.shortcut("v")
        time.sleep(1.0)
        _, line = live.line_with(f"p{n}=")
        got = line.partition(f"p{n}=")[2]
        seen.append(got)
        good += got == text
        kinds = [m["type"] for m in live.sent()]
        if "paste" not in kinds:
            return check("⌘V sends the clipboard's text as a paste", False, f"sent {kinds}")
    if good == 3:
        check("⌘V pastes this Mac's clipboard text on the machine", True, f"read back: {seen}")
    else:
        report("KNOWN", "⌘V pastes this Mac's clipboard text on the machine",
               f"{good} of 3 arrived; read back {seen}. Linda sent the paste message each time; Tether's paste presses "
               "⌘ and V 1 ms apart, so macOS types a plain v")


def part_window(live):
    """The screen in its own window: the same input, bars beside the picture, ⌃⌘Esc, Bring Back."""
    ui, doc = live.ui, live.doc
    p1, p2, p3 = points()
    if not ui.exists(id="desktop.card"):
        show_live_card(live)
    doc.reset()
    main = live.state()["window"]
    ui.click(id="desktop.popOut")
    live.wait_state("the screen's window", lambda s: s["poppedOut"] and "screenWindow" in s, timeout=10)
    time.sleep(1)
    # Beside the document, as wide as Linda's window.
    live.state(screenFrame=[main[0], main[1], main[2], round(main[2] * live.screen[1] / live.screen[0]) + 52])
    time.sleep(0.5)
    check("Open in a Window: the screen has a window, the reply one line",
          ui.exists(id="desktop.bringBack") and live.state()["phase"] == "live", f"window {live.state()['screenWindow']}")
    take_over(live, how="toolbar")

    found = []
    for marker, point in (("w1", p1), ("w2", p3)):
        live.click(*point)
        live.type(marker)
        found.append(live.line_with(marker))
    rows = [n for n, _ in found]
    check("the window forwards clicks and keys", rows[0] > 0 and rows[1] > rows[0]
          and found[0][1].endswith("w1") and found[1][1].endswith("w2"),
          f"markers on lines {rows}: {[l for _, l in found]}")
    live.click(*p1)
    live.type(" " + SHIFTED[:8])
    _, line = live.line_with("w1")
    check("the window forwards shifted characters", line.endswith("w1 " + SHIFTED[:8]), f"read back: {line!r}")
    live.wheel(*p3, dy=100)
    live.click(*p3)
    live.type("w3")
    row3, _ = live.line_with("w3")
    live.wheel(*p3, dy=-100)
    check("the window forwards scrolling", row3 > rows[1], f"line {rows[1]} under the pointer, line {row3} after scrolling down")

    # Bars: a window taller than the picture's shape has black bars above and below it.
    frame = live.state()["screenWindow"]
    live.state(screenFrame=[frame[0], frame[1], frame[2], frame[3] + 240])
    time.sleep(0.6)
    mark = ui.find(id="desktop.screen")[0]["frame"]
    pw, ph = live.state()["picture"]
    bar = (mark[3] - mark[2] * ph / pw) / 2
    if bar < 30:
        check("a click on the bars beside the picture sends nothing", False, f"no bars to click: view {mark}, bar {bar:.0f} pt")
    else:
        before = doc.text()
        live.clear()
        for edge in (-1, 1):
            ui.click(id="desktop.screen", dx=0, dy=edge * (mark[3] / 2 - bar / 2))
            time.sleep(0.4)
            ui.call("wheel", id="desktop.screen", dy=50, offsetX=0, offsetY=edge * (mark[3] / 2 - bar / 2))
            time.sleep(0.4)
        sent = [m for m in live.sent() if m["type"] != "release"]
        check("a click or scroll on the bars beside the picture sends nothing", sent == [] and doc.text() == before,
              f"bars of {bar:.0f} pt above and below; sent {sent}")
        # And a click on the picture still lands where it points.
        live.click(*p1)
        live.type("L1")
        row, line = live.line_with("L1")
        check("with bars, a click on the picture lands on the same line", row == rows[0], f"line {row} ({line!r}), was {rows[0]}")

    # ⌃⌘Esc in the window.
    live.clear()
    before = doc.text()
    ui.key("escape", modifiers=["ctrl", "cmd"])
    time.sleep(0.8)
    s = live.state()
    sent = live.sent()
    check("⌃⌘Esc in the window hands back and is not forwarded",
          not s["controlling"] and all(m["type"] == "release" for m in sent) and doc.text() == before,
          f"controlling {s['controlling']}; sent {[m if m['type'] != 'release' else 'release' for m in sent]}")
    nothing_after_hand_back(live, p1, name="after Hand Back the window forwards nothing")
    ui.click(id="desktop.bringBack")
    live.wait_state("the screen back in the reply", lambda s: not s["poppedOut"], timeout=10)
    check("Bring Back: the screen is in the reply again", ui.exists(id="desktop.card") or ui.exists(id="desktop.show"), "")


def ask(live, chats):
    """Sends the screenshots prompt and waits until the reply uses the desktop."""
    ui = live.ui
    used = len([t for t in ui.call("desktopTurn")["trace"] if t.startswith("used")])
    ui.click(id="chat.field")
    time.sleep(0.3)
    ui.type(PROMPT)
    ui.key("return")
    start = time.time()
    turn = {}
    while time.time() - start < 240:
        time.sleep(3)
        turn = ui.call("desktopTurn")
        if turn.get("chatId") and turn["chatId"] not in chats:
            chats.append(turn["chatId"])
        s = live.state()
        if s["streaming"] and len([t for t in turn["trace"] if t.startswith("used")]) > used and (s["stopBar"] or (s["session"] and s["phase"] == "live")):
            return turn
        if not s["streaming"] and time.time() - start > 20:
            break
    raise Abort(f"the reply didn't use the desktop: trace {turn.get('trace')}, {len(turn.get('calls', []))} calls")


def wait_stopped(live, timeout=15):
    try:
        live.wait_state("the reply to stop", lambda s: not s["streaming"], timeout=timeout)
        return True
    except AutomationError:
        return False


def part_model(live, chats):
    """Real replies that use this Mac's desktop, shown live: ⌘., Take Over, Hand Back's message, the card's Stop."""
    ui, doc = live.ui, live.doc
    p1, _, _ = points()
    doc.reset()
    ui.new_chat()
    time.sleep(1)
    ui.call("desktopTurn", machine=live.machine)
    live.front()
    turn = ask(live, chats)
    check("a real reply using the desktop shows the live card", ui.exists(id="desktop.card"),
          f"model {turn['model']}; {len(turn['calls'])} desktop items so far; status {live.state()['status']!r}")
    live.front()
    ui.key(".", modifiers=["cmd"])
    check("⌘. stops the running reply", wait_stopped(live), f"streaming {live.state()['streaming']}")
    time.sleep(3)

    ask(live, chats)
    live.wait_state("the live card", lambda s: s["phase"] == "live" and not s["folded"], timeout=30)
    ui.wait_for(id="desktop.stop", timeout=10)
    ui.click(id="desktop.takeOver")
    live.wait_state("control", lambda s: s["controlling"], timeout=10)
    stopped = wait_stopped(live)
    s = live.state()
    note = ui.find(id="desktop.note")
    check("Take Over stops the running reply", stopped and s["stoppedReply"], f"streaming {s['streaming']}, stoppedReply {s['stoppedReply']}")
    time.sleep(2)
    live.click(*p1)
    live.type("t1")
    n, line = live.line_with("t1")
    check("in control after a real reply, clicks and keys arrive", n > 0 and line.endswith("t1"), f"read back: {line!r}")
    count = len(ui.chat().get("messages", []))
    ui.click(id="desktop.handBack")
    def followed(u):
        m = u.chat().get("messages", [])
        return len(m) > count and [x for x in m if x["role"] == "user"][-1]["content"] == HAND_BACK
    try:
        ui.wait(followed, timeout=20, interval=1, what="Hand Back's message")
        sent = True
    except AutomationError:
        sent = False
    users = [m["content"] for m in ui.chat().get("messages", []) if m["role"] == "user"]
    check("Hand Back after stopping a reply asks the model to continue", sent and not live.state()["controlling"],
          f"last question: {users[-1][:90]!r}")
    try:
        live.wait_state("the new reply", lambda s: s["streaming"], timeout=20)
        ui.wait_for(id="desktop.stop", timeout=20)
        ui.click(id="desktop.stop")
        check("the card's Stop button stops the reply", wait_stopped(live), f"streaming {live.state()['streaming']}")
    except AutomationError as e:
        check("the card's Stop button stops the reply", False, str(e))
    time.sleep(2)


def part_stopbar(ui, doc, machine, chats):
    """Without the forced live view: this Mac's own desktop gets the Stop bar, and ⌘. from any app stops the reply."""
    live = Live(ui, doc, machine)
    place(live)
    ui.new_chat()
    time.sleep(1)
    ui.call("desktopTurn", machine=machine)
    turn = ask(live, chats)
    s = live.state()
    check("this Mac's own desktop: the Stop bar shows, no live card",
          s["stopBar"] and s["stopBarShortcut"] and not s["session"] and not ui.exists(id="desktop.card"),
          f"stopBar {s['stopBar']}, hot key {s['stopBarShortcut']}, live session {s['session']}; trace {turn['trace'][-2:]}")
    # A real ⌘. on this Mac's keyboard, pressed through Tether, with another app in front.
    doc.activate()
    time.sleep(1)
    if front_app() != "TextEdit":
        raise Abort("TextEdit is not in front: not pressing ⌘.")
    ui.wait(lambda u: u.call("desktopProbe", machine=machine)["phase"] == "live", timeout=40, interval=2, what="the probe's stream")
    for key, down, pause in (("MetaLeft", True, 0.2), ("Period", True, 0.05), ("Period", False, 0.1), ("MetaLeft", False, 0.1)):
        ui.call("desktopProbe", machine=machine, key=key, down=down)
        time.sleep(pause)
    stopped = wait_stopped(live)
    ui.call("desktopProbe", machine=machine, stop=True)
    s = live.state()
    check("⌘. pressed in another app stops the reply and the Stop bar goes",
          stopped and not s["stopBar"] and not s["active"],
          f"streaming {s['streaming']}, stopBar {s['stopBar']}, Linda in front {s['active']}, in front: {front_app()}")
    time.sleep(2)


# MARK: Run

def launch(force_live):
    ui = Linda.launch(env={"LINDA_DESKTOP_FORCE_LIVE": "1"} if force_live else None)
    ui.wait(lambda u: u.state()["phase"] == "signedIn", timeout=40, what="Linda to sign in")
    time.sleep(3)
    return ui


def find_machine(ui):
    import os
    if os.environ.get("LINDA_DESKTOP_MACHINE"):
        return os.environ["LINDA_DESKTOP_MACHINE"]
    devices = ui.wait(lambda u: u.call("desktopProbe", machine="-", stop=True)["devices"], timeout=30, interval=1,
                      what="the server's devices")
    if len(devices) != 1:
        raise Abort(f"need one Tether device (or LINDA_DESKTOP_MACHINE): found {devices}")
    return devices[0].split(" ")[0]


def delete_chats(ui, chats, keep):
    for chat_id in ([] if keep else chats):
        try:
            ui.delete_chat(chat_id)
            print(f"      deleted chat {chat_id}")
        except AutomationError as e:
            print(f"      couldn't delete chat {chat_id}: {e}")
    if chats and not keep:
        time.sleep(3)
        chats.clear()


def run_parts(args, parts, doc, chats, part, holder):
    if any(p in parts for p in ("input", "window", "model", "arrows")):
        ui = holder['ui'] = launch(force_live=True)
        live = Live(ui, doc, find_machine(ui))
        place(live)
        doc.open(DOC)
        print(f"Linda pid {ui.pid} at the left, TextEdit document {doc.name!r} at {DOC}; machine {live.machine}", flush=True)
        if fn_stuck(live):
            if not args.model:
                raise Abort("macOS's Fn state is on for Tether's keys (an arrow key was pressed through Tether before): letters "
                            "would be system shortcuts. Run with --model, which has the model press fn, or press fn yourself")
            ui.new_chat()
            time.sleep(1)
            ui.call("desktopTurn", machine=live.machine)
            live.front()
            press_fn(live, chats)
            if fn_stuck(live):
                raise Abort("macOS's Fn state is still on after the model pressed fn")
            print("      note: macOS's Fn state was on for Tether's keys; the model pressed fn to turn it off", flush=True)
        ui.call("desktopProbe", machine=live.machine, stop=True)
        if "input" in parts:
            part("input", lambda: part_input(live))
        if "window" in parts:
            part("window", lambda: part_window(live))
        if "model" in parts:
            part("model", lambda: part_model(live, chats))
        if "arrows" in parts:
            part("arrows", lambda: part_arrows(live, chats))
        delete_chats(ui, chats, args.keep)
        ui.quit()
        holder['ui'] = None
        time.sleep(2)
    if "stopbar" in parts:
        ui = holder['ui'] = launch(force_live=False)
        machine = find_machine(ui)
        if not doc.name:
            live = Live(ui, doc, machine)
            place(live)
            doc.open(DOC)
        part("stopbar", lambda: part_stopbar(ui, doc, machine, chats))
        delete_chats(ui, chats, args.keep)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--model", action="store_true", help="also the checks that need real model turns (two chats, deleted)")
    parser.add_argument("--only", help="parts to run, comma-separated: input, window, model, arrows, stopbar")
    parser.add_argument("--keep", action="store_true", help="don't delete the chats")
    args = parser.parse_args()
    parts = args.only.split(",") if args.only else ["input", "window"] + (["model", "arrows", "stopbar"] if args.model else [])
    if not args.model and any(p in parts for p in ("model", "arrows", "stopbar")):
        args.model = True
    if not (ROOT / "build/dd/Build/Products/Debug/Linda.app").exists():
        print("Build first: xcodebuild -scheme Linda -destination 'platform=macOS' -derivedDataPath build/dd build")
        return 2

    clipboard = subprocess.run(["pbpaste"], capture_output=True).stdout
    doc = Scratch()
    holder = {}
    chats = []

    def part(name, run):
        try:
            run()
        except Abort as e:
            report("FAIL", f"{name}: stopped", str(e))
        except Exception as e:  # noqa: BLE001
            detail = f"{type(e).__name__}: {e}"
            if not isinstance(e, AutomationError):
                detail += "\n" + traceback.format_exc()
            report("FAIL", f"{name}: stopped", detail)

    try:
        run_parts(args, parts, doc, chats, part, holder)
    except (Abort, AutomationError) as e:
        report("FAIL", "stopped", str(e))
    finally:
        ui = holder.get("ui")
        # Linda first: closing its stream lets go of every key and button held on the machine.
        if ui:
            try:
                delete_chats(ui, chats, args.keep)
            finally:
                ui.quit()
        time.sleep(1)
        try:
            doc.close()
        except Abort as e:
            print(f"      couldn't close the TextEdit document: {e}")
        subprocess.run(["pbcopy"], input=clipboard)
        print("Cleaned up: Linda quit, the TextEdit document closed and deleted, the clipboard's text put back.")
    failed = [r for r in results if r[0] == "FAIL"]
    known = [r for r in results if r[0] == "KNOWN"]
    print(f"\n{len([r for r in results if r[0] == 'PASS'])} passed, {len(failed)} failed"
          + (f", {len(known)} known faults outside Linda" if known else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
