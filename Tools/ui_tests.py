#!/usr/bin/env python3
"""Conversation UI tests for the Mac app, run against the live server the Debug build is signed in to.

Launches a new instance of build/dd's Debug Linda with the automation hook, drives it as a person would
(clicks on views, typed keys, Return) and checks what the app shows and holds. Chats it makes start with
"UITest" and are deleted at the end (`--keep` leaves them).

    xcodebuild -scheme Linda -destination 'platform=macOS' -derivedDataPath build/dd build
    Tools/ui_tests.py [-k name] [--keep]

Screenshots of failures go to build/ui-test-artifacts/.
"""
import argparse
import json
import subprocess
import sys
import time
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from linda_ui import AutomationError, Linda, ROOT  # noqa: E402

ARTIFACTS = ROOT / "build/ui-test-artifacts"
REPLY_TIMEOUT = 120


class Failed(AssertionError):
    pass


def check(condition, message):
    if not condition:
        raise Failed(message)


class Session:
    def __init__(self, ui):
        self.ui = ui
        self.created = []
        self.chat_id = None  # the chat the tests build on
        self.folders = []  # folders the tests made, deleted at the end

    # Helpers

    def chat(self):
        return self.ui.chat()

    def messages(self):
        return self.chat().get("messages", [])

    def new_chat(self):
        self.ui.click(id="sidebar.newChat")
        try:
            self.ui.wait(lambda u: u.state()["selection"] == "newChat", timeout=2, what="New Chat to open")
        except AutomationError:
            # The sidebar's own buttons (outside the draggable chat rows) don't take synthetic clicks while
            # Linda is in the background, which a test run leaves it in; open it as ⌘N does.
            self.ui.new_chat()
            self.ui.wait(lambda u: u.state()["selection"] == "newChat", what="New Chat to open")
        time.sleep(0.5)

    def type_in_field(self, text):
        self.ui.click(id="chat.field")
        time.sleep(0.3)
        self.ui.type(text)

    def send(self, text):
        """Types into the chat bar and presses Return, as a person does."""
        self.type_in_field(text)
        self.ui.key("return")

    def wait_reply_done(self, after_count, timeout=REPLY_TIMEOUT):
        """Waits until the path has more than `after_count` messages, nothing streams, and the last reply is done."""
        def done(u):
            c = u.chat()
            m = c.get("messages", [])
            return (len(m) > after_count and not c["isStreaming"] and m[-1]["role"] == "assistant"
                    and m[-1]["done"] and not c.get("queued")) and c
        return self.ui.wait(done, timeout=timeout, interval=0.5, what="the reply to finish")

    def remember_chat(self):
        cid = self.chat().get("chatId")
        if cid and cid not in self.created:
            self.created.append(cid)
        return cid

    def ensure_chat(self):
        """A saved chat with one finished turn, shared by the tests that act on a reply."""
        if self.chat_id:
            if self.ui.state()["selection"] != "chat:" + self.chat_id:
                self.ui.select_chat(self.chat_id)
                self.ui.wait(lambda u: u.chat().get("chatId") == self.chat_id and u.chat()["messages"], what="the chat to load")
            return
        self.new_chat()
        self.send("UITest. Reply with one short line.")
        self.wait_reply_done(0)
        self.chat_id = self.remember_chat()

    def new_saved_chat(self, text="UITest. Reply with one short line."):
        """A new chat of its own with one finished turn; returns its id."""
        self.new_chat()
        self.send(text)
        self.wait_reply_done(0)
        return self.remember_chat()

    def open_context_menu(self, marker_id, expect=None, tries=3):
        """Right-clicks a view once it has stopped moving (a sidebar list reloads as chats change) and returns its
        open context menu; tries again when none opens, or when the menu lacks `expect` (another view's menu)."""
        menu = None
        for attempt in range(tries):
            last = None
            for _ in range(20):
                found = self.ui.find(id=marker_id)
                frame = found and found[0]["frame"]
                if frame and frame == last:
                    break
                last = frame
                time.sleep(0.25)
            self.ui.click(id=marker_id, right=True)
            try:
                menu = self.ui.wait(lambda u: u.open_menu(), timeout=3, what=f"the context menu of {marker_id}")
            except AutomationError:
                if attempt == tries - 1: raise
                continue
            if expect is None or any(i["title"] == expect for i in menu):
                return menu
            self.ui.pick_menu()
            time.sleep(0.5)
        raise Failed(f"the context menu of {marker_id} has no {expect}: {[i['title'] for i in menu or []]}")

    def context_menu(self, marker_id, *path):
        """Right-clicks a view and chooses `path` from its context menu."""
        for attempt in range(3):
            menu = self.open_context_menu(marker_id, expect=path[0] if path else None)
            # The menu can close on its own between being read and being picked from (the list reloading under it):
            # pick only from a menu that is still open, and open it again otherwise.
            if not self.ui.open_menu():
                time.sleep(0.5)
                continue
            try:
                self.ui.pick_menu(*path)
            except AutomationError as e:
                if "no menu is open" not in str(e):
                    raise
                time.sleep(0.5)
                continue
            time.sleep(0.5)  # the menu closes before the next right-click can open one
            return menu
        raise Failed(f"the context menu of {marker_id} kept closing before {' › '.join(path)} could be picked")

    def suggest_change(self, text):
        """Retry › suggested change: opens the field, types `text` once the popover's field holds the keys, and
        submits it with one Return once the field shows the whole text. Fails with the field's state otherwise."""
        self.ui.click(id="reply.retry", index=-1)
        self.ui.wait(lambda u: u.find(id="retry.tryAgain"), timeout=5, what="the Retry menu")
        self.ui.click(id="retry.suggestion")
        # The popover's field takes the focus, and SwiftUI then sets its (empty) text once more: keys typed before that
        # are dropped. Type once the field has held the focus, empty, for a moment.
        self.ui.wait(lambda u: "NSPanel" in (u.state().get("eventWindow") or "")
                     and u.state().get("focusedText") == "", timeout=5, what="the suggestion field's focus")
        time.sleep(0.8)
        self.ui.wait(lambda u: "NSPanel" in (u.state().get("eventWindow") or "")
                     and u.state().get("focusedText") == "", timeout=3, what="the suggestion field, still focused and empty")
        # Put in through the field's own editing path (as a paste), which reaches its binding, where keys sent to the
        # popover while Linda is in the background sometimes show in the field without reaching it.
        self.ui.replace_text(text)
        try:
            self.ui.wait(lambda u: u.state().get("focusedText") == text, timeout=3, what="the suggestion in its field")
        except AutomationError:
            st = self.ui.state()
            raise Failed(f"the suggestion field holds {st.get('focusedText')!r} in {st.get('eventWindow')}; "
                         f"last keys {st.get('lastKeys', [])[-4:]}")
        time.sleep(0.5)  # the field's text reaches its binding
        # The field's send button: it's enabled only once the text reached the binding, so a click never sends an empty
        # suggestion (Return would, closing the popover with no new version).
        self.ui.click(id="retry.submitSuggestion")
        try:
            self.ui.wait(lambda u: not u.find(id="retry.suggestion"), timeout=3, what="the suggestion to be sent")
        except AutomationError:
            raise Failed(f"the suggestion's send button didn't send {text!r}: its text never reached the field's value")

    def wait_alert(self, button):
        """Waits for an alert with this button."""
        self.ui.wait(lambda u: u.find(role="AXButton", label=button), timeout=5, what=f"an alert with {button}")
        time.sleep(0.3)

    def folder(self, name):
        return next((f for f in self.ui.state()["folders"] if f["name"] == name), None)

    def create_folder(self, name):
        try:
            self.ui.wait_for(id="sidebar.newFolder", timeout=10)
        except AutomationError:
            raise Failed(f"no New Folder button; folders {self.ui.state()['folders']}, Folders heading "
                         f"{self.ui.find(id='sidebar.heading.Folders')}")
        self.ui.click(id="sidebar.newFolder")
        self.wait_alert("Create")
        self.ui.type(name)
        self.ui.press(role="AXButton", label="Create")
        folder = self.ui.wait(lambda u: self.folder(name), timeout=15, what=f"folder {name!r}")
        self.folders.append(folder["id"])
        return folder

    def select_all_and_type(self, field_id, text):
        self.ui.click(id=field_id)
        time.sleep(0.3)
        # Cmd-A as a key needs Linda to be the active app, which a background test run isn't.
        self.ui.select_all()
        self.ui.type(text)


# MARK: Tests

def test_new_chat_send_reply(s):
    s.new_chat()
    check(s.chat()["messages"] == [], "a new chat should start empty")
    s.send("UITest. Reply with one short line.")
    s.ui.wait(lambda u: u.chat().get("chatId"), timeout=20, what="the new chat to get an id")
    c = s.wait_reply_done(0)
    s.chat_id = s.remember_chat()
    m = c["messages"]
    check([x["role"] for x in m] == ["user", "assistant"], f"expected one question and one reply, got {[x['role'] for x in m]}")
    check(m[0]["content"] == "UITest. Reply with one short line.", f"question text was {m[0]['content']!r}")
    check(m[1]["text"].strip(), "the reply is empty")
    check(c["composerText"] == "", f"the chat bar should be empty after sending, has {c['composerText']!r}")
    check(s.ui.state()["selection"] == "chat:" + s.chat_id, "the window should show the saved chat")
    check(s.ui.find(prefix="message.assistant."), "no reply row on screen")
    # The rows under the question and the reply, their icons beside the reply's caption.
    s.ui.snapshot(ARTIFACTS / "message-actions.png")


def test_sub_agent_thread_opens_from_the_toolbar(s):
    """A chat with a sub-agent thread on the server (faked through the hook, pointing at another test chat)
    shows the Sub-agents toolbar button with its working count; it opens the list, which offers Stop for the
    working thread, and the row opens that thread beside the chat."""
    thread = s.new_saved_chat("UITest sub-agent thread. Reply with one word.")
    parent = s.new_saved_chat("UITest sub-agent parent. Reply with one word.")
    s.ui.call("fakeSubAgentThread", id=thread, title="UITest sub-agent", status="running")
    try:
        s.ui.wait(lambda u: any(t["id"] == thread and t["status"] == "running" for t in u.state()["chat"]["subAgents"]),
                  timeout=5, what="the faked thread among the chat's sub-agents")
        s.ui.wait(lambda u: u.find(id="chat.subAgents"), timeout=10, what="the Sub-agents toolbar button")
        s.ui.click(id="chat.subAgents")
        s.ui.wait(lambda u: (u.state()["panel"].get("subAgents") or {}).get("parentChatId") == parent, timeout=10,
                  what="the sub-agent list beside the chat")
        s.ui.wait(lambda u: u.find(id=f"subagents.thread.{thread}"), timeout=10, what="the thread's row in the list")
        check(s.ui.find(id=f"subagents.stop.{thread}"), "no Stop for a working sub-agent")
        # The panel slides in: click the row once it has stopped moving.
        frames = []
        def settled(u):
            frames.append(u.find(id=f"subagents.thread.{thread}")[0]["frame"])
            return len(frames) > 1 and frames[-1] == frames[-2]
        s.ui.wait(settled, timeout=5, what="the list to stop moving")
        s.ui.click(id=f"subagents.thread.{thread}")
        s.ui.wait(lambda u: (u.state()["panel"].get("subAgents") or {}).get("threadId") == thread, timeout=10,
                  what="the thread to open beside the chat")
    finally:
        s.ui.call("fakeSubAgentThread", clear=True)
        if s.ui.find(id="panel.close"):
            s.ui.click(id="panel.close")


def test_split_view_opens_a_second_chat_beside(s):
    """Open in Split View (square.split.2x1) on a chat in the sidebar opens it beside the current chat, as Open
    WebUI's split screen, with its own chat bar; opening it in the main column (as the panel's Open as Chat does)
    takes it out of the panel, and Close Split View closes it."""
    beside = s.new_saved_chat("UITest split beside. Reply with one word.")
    main = s.new_saved_chat("UITest split main. Reply with one word.")
    s.context_menu(f"sidebar.chat.{beside}", "Open in Split View")
    split = lambda u: (u.state()["panel"].get("subAgents") or {})
    s.ui.wait(lambda u: split(u).get("threadId") == beside and split(u).get("isSplit"), timeout=10,
              what="the chat to open beside the current one")
    check(s.chat()["chatId"] == main, "the main column left its chat")
    check(not s.ui.find(id="subagents.thread." + beside), "a split chat shows the sub-agent list")
    # The panel's transcript and chat bar are the chat's own.
    s.ui.wait(lambda u: len(u.find(id="chat.field")) == 2, timeout=10, what="a chat bar in each column")
    # Opening another page keeps the chat beside it.
    s.ui.select_chat(beside)
    s.ui.wait(lambda u: u.chat()["chatId"] == beside, timeout=10, what="the split chat to open in the main column")
    check(not split(s.ui), "the split chat stayed beside itself once opened in the main column")
    s.ui.select_chat(main)
    s.ui.wait(lambda u: u.chat()["chatId"] == main, timeout=10, what="the main chat")
    s.context_menu(f"sidebar.chat.{beside}", "Open in Split View")
    s.ui.wait(lambda u: split(u).get("threadId") == beside, timeout=10, what="the chat beside again")
    s.context_menu(f"sidebar.chat.{beside}", "Close Split View")
    s.ui.wait(lambda u: not split(u), timeout=10, what="Close Split View to close the panel")


def test_split_view_from_the_toolbar_takes_a_dropped_chat(s):
    """The Split View button (square.split.2x1) in an open chat's toolbar splits the window with an empty pane
    saying "Drop a chat here"; a sidebar chat dropped on it (through the hook, with the drag's payload) opens
    there beside the chat, each column with its own chat bar; the button again closes the pane."""
    beside = s.new_saved_chat("UITest split drop. Reply with one word.")
    main = s.new_saved_chat("UITest split toolbar. Reply with one word.")
    split = lambda u: (u.state()["panel"].get("subAgents") or {})
    s.ui.click(id="chat.split")
    s.ui.wait(lambda u: split(u).get("isSplit") and not split(u).get("threadId"), timeout=10, what="the empty split pane")
    s.ui.wait(lambda u: u.find(id="split.dropPane"), timeout=5, what="the drop pane")
    check(len(s.ui.find(id="chat.field")) == 1, "the empty pane has a chat bar")
    check(s.ui.call("dropOnSplit", ids=[main])["accepted"] is False, "the chat in the main column dropped beside itself")
    check(s.ui.call("dropOnSplit", ids=[beside])["accepted"] is True, "the pane refused a sidebar chat")
    s.ui.wait(lambda u: split(u).get("threadId") == beside, timeout=10, what="the dropped chat to open in the pane")
    s.ui.wait(lambda u: len(u.find(id="chat.field")) == 2, timeout=10, what="a chat bar in each column")
    check(s.chat()["chatId"] == main, "the main column left its chat")
    # Open as Chat moves it into the main column; Split View then works again, from an unpressed button.
    s.ui.click(id="panel.openAsChat.toolbar")
    s.ui.wait(lambda u: u.chat()["chatId"] == beside and not split(u), timeout=10,
              what="Open as Chat to move the chat into the main column")
    s.ui.click(id="chat.split")
    s.ui.wait(lambda u: split(u).get("isSplit") and not split(u).get("threadId"), timeout=10,
              what="Split View to open the empty pane again after Open as Chat")
    s.ui.wait(lambda u: u.find(id="split.dropPane"), timeout=5, what="the drop pane again")
    s.ui.click(id="chat.split")
    s.ui.wait(lambda u: not split(u), timeout=10, what="the Split View button to close the pane")


def test_split_view_on_new_chat_opens_two_new_chats(s):
    """The Split View button on the New chat page opens a second new chat beside it, so two fresh prompts can
    start side by side: two empty chat bars; the button again closes it."""
    s.new_chat()
    split = lambda u: (u.state()["panel"].get("subAgents") or {})
    s.ui.wait(lambda u: u.find(id="chat.split"), timeout=10, what="the Split View button on New chat")
    s.ui.click(id="chat.split")
    s.ui.wait(lambda u: split(u).get("isNew") and split(u).get("isSplit"), timeout=10, what="a new chat beside New chat")
    fields = s.ui.wait(lambda u: len(f := u.find(id="chat.field")) == 2 and f, timeout=10, what="two chat bars")
    check(not s.ui.find(id="split.dropPane"), "the new chat beside shows the drop pane")
    check(s.chat()["chatId"] is None and not s.messages(), "the main side isn't a new chat")
    check(s.chat()["composerText"] == "", "the main chat bar isn't empty")
    s.ui.click(id="chat.split")
    s.ui.wait(lambda u: not split(u), timeout=10, what="the Split View button to close the new chat beside")


def test_title_stays_after_second_turn(s):
    s.ensure_chat()
    # The title is generated after the first reply; let it settle.
    title = s.ui.wait(lambda u: (t := u.chat()["title"]) not in ("New chat", "") and t, timeout=40, what="a title")
    time.sleep(5)
    title = s.chat()["title"]
    count = len(s.messages())
    s.send("One line.")
    s.wait_reply_done(count)
    time.sleep(8)  # a second title generation would land by now
    c = s.chat()
    check(c["title"] == title, f"title changed after the second turn: {title!r} -> {c['title']!r}")
    side = {x["id"]: x["title"] for x in s.ui.state()["sidebarChats"]}
    check(side.get(s.chat_id) == title, f"sidebar title {side.get(s.chat_id)!r}, chat title {title!r}")


def test_followup_typed_right_after_return_is_kept(s):
    s.ensure_chat()
    count = len(s.messages())
    s.type_in_field("One line.")
    s.ui.key("return")
    s.ui.type("Next question")  # straight after Return, no pause
    s.ui.wait(lambda u: len(u.chat()["messages"]) > count, timeout=20, what="the question to be sent")
    c = s.chat()
    check(c["composerText"] == "Next question", f"typed after Return: chat bar holds {c['composerText']!r}")
    users = [m for m in c["messages"] if m["role"] == "user"]
    check(users[-1]["content"] == "One line.", f"sent text was {users[-1]['content']!r}")
    # While the reply streams the text stays (it isn't sent or queued without Return).
    s.wait_reply_done(count)
    c = s.chat()
    check(c["composerText"] == "Next question", f"after the reply the chat bar holds {c['composerText']!r}")
    check(not c["queued"], f"nothing should be queued, found {c['queued']}")
    s.select_all_and_type("chat.field", "x")
    s.ui.key("delete")
    s.ui.wait(lambda u: u.chat()["composerText"] == "", timeout=5, what="the chat bar to clear")


def test_chat_bar_mic_and_voice_mode(s):
    """The chat bar has + alone on the left and, on the right, the mic, the chevron beside it, then Tools; the
    chevron opens the voice menu with Voice Mode in it, and there's no waveform button of its own."""
    s.new_chat()
    s.ui.wait(lambda u: u.find(id="chat.voiceMode"), timeout=10, what="the voice-mode chevron in the chat bar")
    x = {name: s.ui.find(id=f"chat.{name}")[0]["frame"][0] for name in ("add", "field", "mic", "voiceMode", "tools")}
    check(x["add"] < x["field"] < x["mic"] < x["voiceMode"] < x["tools"],
          f"the chat bar isn't +, field, mic, chevron, Tools from the left: {x}")
    # The chevron opens the voice menu with Voice Mode in it (not voice mode itself).
    s.ui.click(id="chat.voiceMode")
    s.ui.wait(lambda u: u.find(id="chat.voiceMode.open"), timeout=5, what="Voice Mode in the voice menu")
    s.ui.click(id="chat.voiceMode")
    s.ui.wait(lambda u: not u.find(id="chat.voiceMode.open"), timeout=5, what="the voice menu to close")


def test_send_while_streaming_queues(s):
    s.ensure_chat()
    count = len(s.messages())
    s.send("Count from 1 to 40, one number per line.")
    s.ui.wait(lambda u: u.chat()["isStreaming"], timeout=30, what="the reply to start streaming")
    s.send("One line.")
    seen = s.ui.wait(lambda u: (c := u.chat()) and (c["queued"] or
                     [m for m in c["messages"][count + 1:] if m["role"] == "user" and m["content"] == "One line."]) and c,
                     timeout=10, what="the second message to be queued")
    check(seen["composerText"] == "", f"the chat bar should empty when queueing, holds {seen['composerText']!r}")
    s.wait_reply_done(count + 2, timeout=REPLY_TIMEOUT * 2)
    c = s.chat()
    users = [m["content"] for m in c["messages"][count:] if m["role"] == "user"]
    check(users == ["Count from 1 to 40, one number per line.", "One line."], f"questions after queueing: {users}")
    check(c["messages"][-1]["role"] == "assistant" and c["messages"][-1]["text"].strip(), "the queued message got no reply")


def test_send_now_stops_the_reply_and_sends(s):
    """Send now on a queued message (as Open WebUI's) stops the running reply and answers that message at once."""
    s.ensure_chat()
    count = len(s.messages())
    s.send("Count from 1 to 300, one number per line.")
    s.ui.wait(lambda u: u.chat()["isStreaming"], timeout=30, what="the reply to start streaming")
    s.send("Say OK.")
    s.ui.wait(lambda u: u.find(id="chat.queued.sendNow"), timeout=10, what="the queued message with Send now")
    s.ui.wait(lambda u: all(q["state"] != "sending" for q in u.chat()["queued"]), timeout=10,
              what="the queued message to settle")
    s.ui.click(id="chat.queued.sendNow")
    c = s.wait_reply_done(count + 2, timeout=REPLY_TIMEOUT * 2)
    users = [m["content"] for m in c["messages"][count:] if m["role"] == "user"]
    check(users == ["Count from 1 to 300, one number per line.", "Say OK."], f"questions after Send now: {users}")
    counted = c["messages"][count + 1]["text"]
    check("300" not in counted.split(), f"the counting reply wasn't stopped: it ends {counted[-40:]!r}")
    check(c["messages"][-1]["text"].strip(), "the message sent now got no reply")
    check(not c["queued"], f"the queue isn't empty: {c['queued']}")


def test_tools_menu_shows_plugin_icons(s):
    """The + menu's Tools submenu shows each plugin and filter with its own icon (the tool's profile image or
    manifest icon, the filter's icon), loaded with the session and cached, or its symbol when it has none."""
    s.ensure_chat()
    s.ui.click(id="chat.add")
    try:
        s.ui.wait(lambda u: u.find(id="add.tools"), timeout=10, what="the Tools row in the + menu")
        s.ui.click(id="add.tools")
        rows = s.ui.wait(lambda u: u.find(prefix="tools.icon."), timeout=10, what="plugin rows in the tools menu")
        def settled(u):
            states = {}
            for row in u.find(prefix="tools.icon."):
                inner = u.find(prefix="pluginIcon.", within=row["id"])
                states[row["id"]] = inner[0]["id"] if inner else None
            return all(states.values()) and states
        states = s.ui.wait(settled, timeout=15, what="every plugin row to show an icon")
        expected = s.ui.call("pluginIconLinks")
        for row, state in states.items():
            pid = row[len("tools.icon."):]
            if expected.get(pid) and expected[pid].startswith("data:"):
                check(state == "pluginIcon.image", f"{pid}'s inline icon didn't show: {state}")
        print(f"      icons: {sum(v == 'pluginIcon.image' for v in states.values())} images, "
              f"{sum(v == 'pluginIcon.symbol' for v in states.values())} symbols of {len(states)}")
    finally:
        s.ui.click(id="chat.add")


def test_image_generation_from_plus_menu(s):
    """The + menu holds the switches the tools button had: with Image generation switched on there, asking for
    a picture gets a reply with a generated image (Open WebUI's generate_image tool, offered only when the
    request turns image_generation on)."""
    s.new_chat()
    s.ui.click(id="chat.add")
    s.ui.wait(lambda u: u.find(id="add.images"), timeout=10, what="the Image generation switch in the + menu")
    # A model whose Default Features include image generation starts with it on already.
    if not s.chat().get("imageGeneration"):
        s.ui.click(id="add.images")
    s.ui.wait(lambda u: u.chat().get("imageGeneration"), timeout=5, what="Image generation to be on")
    s.ui.click(id="chat.add")
    s.send("UITest. Generate an image of a small red circle on white. Use the image tool; no other text needed.")
    c = s.wait_reply_done(0, timeout=240)
    s.remember_chat()
    images = c["messages"][-1].get("imageFiles", 0)
    check(images >= 1, f"the reply has no generated image: {c['messages'][-1]['text'][:200]!r}")
    print(f"      images in the reply: {images}")


def make_test_automation(s, **form):
    """A "UITest" automation through the hook (runs by hand unless given a schedule); returns its id."""
    s.ui.call("createAutomation", **form)
    made = s.ui.wait(lambda u: (r := u.call("createAutomation", poll=True)) and not r.get("pending") and r,
                     timeout=20, what="the automation to be created")
    check("id" in made, f"couldn't create an automation: {made}")
    return made["id"]


def automation(s, aid):
    return next((a for a in s.ui.call("automations")["items"] if a["id"] == aid), None)


def test_automations_list_detail_and_run(s):
    """Automations (alarm) in the sidebar opens the list; an automation opens its detail with what it does,
    Run Now runs it and its run shows in the history with View Chat opening the chat it answered in, and
    Pause and Resume switch it off and on."""
    aid = make_test_automation(s, name="UITest automation", prompt="UITest automation. Reply with one word.")
    try:
        s.ui.click(id="sidebar.automations")
        s.ui.wait(lambda u: u.find(id=f"automations.row.{aid}"), timeout=15, what="the automation in the list")
        s.ui.click(id=f"automations.row.{aid}")
        s.ui.wait(lambda u: u.find(id="automation.overview"), timeout=10, what="the automation's detail")
        s.ui.wait(lambda u: u.find(id="automation.noRuns"), timeout=10, what="its empty run history")
        check(s.ui.find(id="automation.status.active"), "a new automation isn't Active")
        s.ui.click(id="automation.run")
        run = s.ui.wait(lambda u: (a := automation(s, aid)) and a["runs"] and a["runs"][0], timeout=REPLY_TIMEOUT * 2,
                        what="the run to finish and show in the history")
        check(run["succeeded"], f"the run failed: {run}")
        if run.get("chatId"):
            s.created.append(run["chatId"])
        # Linda not in front: the run is told about (the hook keeps the notice instead of showing it).
        st = s.ui.call("automations")
        if not st["frontmost"]:
            notice = s.ui.wait(lambda u: next((n for n in u.call("automations")["notices"] if n["title"] == "UITest automation"), None),
                               timeout=15, what=f"the run's notice ({s.ui.call('automations')['lastCheck']}, {s.ui.call('automations')['notices']})")
            check(notice["body"].startswith("Finished") and notice["chatId"] == run["chatId"], f"not the run's notice: {notice}")
        s.ui.wait(lambda u: u.find(id=f"automation.run.{run['id']}"), timeout=10, what="the run's row")
        s.ui.click(id="automation.run.viewChat")
        s.ui.wait(lambda u: u.chat()["chatId"] == run["chatId"], timeout=10, what="View Chat to open the run's chat")
        s.ui.wait(lambda u: any(m["role"] == "assistant" and m["text"].strip() for m in u.chat()["messages"]),
                  timeout=20, what="the run's reply in its chat")
        # Back to it: Pause, then Resume.
        s.ui.click(id="sidebar.automations")
        s.ui.wait(lambda u: u.find(id=f"automations.row.{aid}"), timeout=10, what="the list again")
        s.ui.click(id=f"automations.row.{aid}")
        s.ui.wait(lambda u: u.find(id="automation.toggle"), timeout=10, what="the detail again")
        s.ui.click(id="automation.toggle")
        s.ui.wait(lambda u: u.find(id="automation.status.paused"), timeout=10, what="Pause to switch it off")
        check(automation(s, aid)["isActive"] is False, "Pause didn't reach the server's answer")
        s.ui.click(id="automation.toggle")
        s.ui.wait(lambda u: u.find(id="automation.status.active"), timeout=10, what="Resume to switch it on")
    finally:
        s.ui.call("deleteAutomation", id=aid)
        s.ui.wait(lambda u: automation(s, aid) is None, timeout=15, what="the test automation to be deleted")


def fill_field(s, marker, text, holds="", tab_from=None, **at):
    """Puts `text` in a field once the field, holding `holds`, has the focus."""
    # A click right after text went into another field can leave the focus there: click again until it moves.
    for attempt in range(4):
        if tab_from and attempt % 2 == 0:
            s.ui.click(id=tab_from)
            s.ui.key("tab")
        else:
            s.ui.click(id=marker, **at)
        try:
            s.ui.wait(lambda u: u.state().get("focusedText") == holds, timeout=1.5, what=f"the focus in {marker}")
            break
        except AutomationError:
            if attempt == 3:
                st = s.ui.state()
                raise Failed(f"{marker} didn't take the focus: {st.get('focusedText')!r} in {st.get('eventWindow')}")
    s.ui.select_all()
    s.ui.replace_text(text)
    s.ui.wait(lambda u: u.state().get("focusedText") == text, timeout=5, what=f"{text!r} in {marker}")


def save_automation_form(s):
    """Save, again if the first click came while a menu was closing; the sheet closes once the server has it."""
    for attempt in range(3):
        time.sleep(0.5)
        s.ui.click(id="automation.form.save")
        try:
            return s.ui.wait(lambda u: not u.find(id="automation.form.name"), timeout=6, what="the editor to close")
        except AutomationError:
            if attempt == 2:
                s.ui.snapshot(str(ARTIFACTS / "automation-form-unsaved.png"), sheet=True)
                raise


def test_automations_create_and_edit(s):
    """New on the Automations page opens the editor: a name, a prompt and Only when run make an automation that opens
    in its detail; Edit there changes its name and makes it weekly on Monday and Friday, which its schedule shows."""
    name = f"UITest automation {int(time.time())}"
    aid = None
    try:
        s.ui.click(id="sidebar.automations")
        s.ui.wait(lambda u: u.find(id="automations.new"), timeout=15, what="the New button")
        s.ui.click(id="automations.new")
        s.ui.wait(lambda u: u.find(id="automation.form.name"), timeout=10, what="the editor")
        check(s.ui.find(id="automation.form.time"), "a new automation doesn't start daily at a time")
        fill_field(s, "automation.form.name", name)
        fill_field(s, "automation.form.prompt", "UITest automation. Reply with one word.",
                   tab_from="automation.form.name")
        s.ui.click(id="automation.form.repeats")
        s.ui.wait(lambda u: u.open_menu(), timeout=3, what="the Repeats menu")
        s.ui.pick_menu("Only when run")
        s.ui.wait(lambda u: not u.find(id="automation.form.time"), timeout=5, what="Only when run to drop the schedule")
        save_automation_form(s)
        made = s.ui.wait(lambda u: next((a for a in u.call("automations")["items"] if a["name"] == name), None),
                         timeout=15, what="the new automation")
        aid = made["id"]
        check(made["schedules"] == [] and made["isActive"] and made["newChat"], f"not as made: {made}")
        s.ui.wait(lambda u: u.find(id="automation.overview") and not u.find(id="automation.form.name"), timeout=10,
                  what="the new automation's detail")
        # Edit: a new name, weekly on Monday and Friday.
        s.ui.click(id="automation.edit")
        s.ui.wait(lambda u: u.find(id="automation.form.name"), timeout=10, what="the editor for the change")
        fill_field(s, "automation.form.name", name + " edited", holds=name)
        s.ui.click(id="automation.form.repeats")
        s.ui.wait(lambda u: u.open_menu(), timeout=3, what="the Repeats menu")
        s.ui.pick_menu("Weekly")
        s.ui.wait(lambda u: u.find(id="automation.form.day.MO"), timeout=5, what="the weekday buttons")
        time.sleep(0.6)  # the menu closing takes a click that comes right after it
        s.ui.click(id="automation.form.day.MO")
        time.sleep(0.3)
        s.ui.click(id="automation.form.day.FR")
        save_automation_form(s)
        edited = s.ui.wait(lambda u: (a := automation(s, aid)) and a["name"] == name + " edited" and a["schedules"] and a,
                           timeout=15, what="the change to be saved")
        check("FREQ=WEEKLY;BYDAY=MO,FR" in edited["schedules"][0], f"not weekly on Monday and Friday: {edited['schedules']}")
    finally:
        if aid:
            s.ui.call("deleteAutomation", id=aid)
            s.ui.wait(lambda u: automation(s, aid) is None, timeout=15, what="the test automation to be deleted")


def test_retry_menu_options(s):
    s.ensure_chat()
    s.ui.click(id="reply.retry", index=-1)
    found = s.ui.wait(lambda u: u.find(prefix="retry."), timeout=5, what="the Retry menu")
    ids = sorted({e["id"] for e in found})
    want = ["retry.addDetails", "retry.moreConcise", "retry.submitSuggestion", "retry.suggestion", "retry.tryAgain"]
    check(ids == want, f"Retry menu has {ids}, expected {want}")
    before = s.messages()
    reply = before[-1]
    s.ui.click(id="retry.tryAgain")
    s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] != reply["id"], timeout=20, what="a new version of the reply")
    c = s.wait_reply_done(len(before) - 1)
    check(len(c["messages"]) == len(before), f"Try Again changed the path length {len(before)} -> {len(c['messages'])}")
    parent = c["messages"][-2]
    check(len(parent["childrenIds"]) >= 2, f"the question should have two versions of its reply, has {parent['childrenIds']}")
    check(s.ui.find(id="version.position"), "no version switcher (n / m) under the reply")
    check(not s.ui.find(prefix="retry."), "the Retry menu stayed open after Try Again")


def test_thumbs_up_toggles(s):
    """Thumbs up rates 1, thumbs down switches to -1 and up again back to 1. A second click on the same
    thumb keeps the rating, as in Open WebUI's web app (it has no way to clear a rating)."""
    s.ensure_chat()
    s.ui.click(id="reply.thumbsUp", index=-1)
    s.ui.wait(lambda u: u.chat()["messages"][-1]["rating"] == 1, timeout=10, what="rating 1 after thumbs up")
    s.ui.click(id="reply.thumbsDown", index=-1)
    s.ui.wait(lambda u: u.chat()["messages"][-1]["rating"] == -1, timeout=10, what="rating -1 after thumbs down")
    s.ui.click(id="reply.thumbsUp", index=-1)
    s.ui.wait(lambda u: u.chat()["messages"][-1]["rating"] == 1, timeout=10, what="rating 1 after thumbs up again")
    s.ui.click(id="reply.thumbsUp", index=-1)
    time.sleep(2)
    check(s.messages()[-1]["rating"] == 1, f"a second thumbs up changed the rating to {s.messages()[-1]['rating']!r}")


def test_rating_form(s):
    """A thumb opens the rating form under the reply; a score, a reason and a comment are saved in the reply's
    annotation as the web app saves them, and are there after reopening; a changed thumb clears the reason."""
    cid = s.new_saved_chat()
    s.ui.click(id="reply.thumbsDown", index=-1)
    s.ui.wait(lambda u: u.find(id="rating.form"), timeout=5, what="the rating form")
    s.ui.wait(lambda u: u.chat()["messages"][-1]["rating"] == -1, timeout=10, what="rating -1")
    reasons = sorted(e["id"] for e in s.ui.find(prefix="rating.reason."))
    check("rating.reason.too_verbose" in reasons and "rating.reason.accurate_information" not in reasons,
          f"thumbs down offers {reasons}")
    s.ui.click(id="rating.score.7")  # not allowed after thumbs down
    s.ui.click(id="rating.score.3")
    s.ui.click(id="rating.reason.too_verbose")
    s.ui.click(id="rating.comment")
    time.sleep(0.3)
    s.ui.type("UITest comment")
    s.ui.wait(lambda u: u.state().get("focusedText") == "UITest comment", timeout=5, what="the comment in its field")
    s.ui.click(id="rating.save")
    try:
        s.ui.wait(lambda u: not u.find(id="rating.form"), timeout=20, what="the form to close after Save")
    except AutomationError:
        st, m = s.ui.state(), s.messages()[-1]
        raise Failed(f"the form stayed open after Save: error {s.ui.chat().get('lastError')!r}, focused "
                     f"{st.get('focusedText')!r}, rating {m['rating']}, score {m['ratingScore']}, reason {m['ratingReason']!r}")
    s.ui.snapshot(ARTIFACTS / "rating-saved.png")
    s.new_chat()
    s.ui.select_chat(cid)
    s.ui.wait(lambda u: u.chat().get("chatId") == cid and len(u.chat()["messages"]) == 2, timeout=10, what="the chat to load")
    # A reopened chat shows its cached copy first and then the server's: wait for the saved details to come in.
    def details(u):
        m = u.chat()["messages"][-1]
        return (m["rating"], m["ratingScore"], m["ratingReason"], m["ratingComment"]) == (-1, 3, "too_verbose", "UITest comment")
    try:
        s.ui.wait(details, timeout=10, what="the saved rating details")
    except AutomationError:
        m = s.messages()[-1]
        raise Failed(f"after reopening: rating {m['rating']}, score {m['ratingScore']}, reason {m['ratingReason']!r}, "
                     f"comment {m['ratingComment']!r}")
    time.sleep(1.5)  # the reopened chat settles
    s.ui.click(id="reply.thumbsUp", index=-1)
    s.ui.wait(lambda u: u.find(id="rating.reason.accurate_information"), timeout=5, what="the thumbs-up reasons")
    s.ui.snapshot(ARTIFACTS / "rating-form-up.png")
    s.ui.wait(lambda u: u.chat()["messages"][-1]["rating"] == 1, timeout=10, what="rating 1")
    s.ui.click(id="rating.close")
    s.ui.wait(lambda u: not u.find(id="rating.form"), timeout=5, what="Close to close the form")
    s.new_chat()
    s.ui.select_chat(cid)
    s.ui.wait(lambda u: u.chat().get("chatId") == cid and len(u.chat()["messages"]) == 2, timeout=10, what="the chat to load")
    try:
        s.ui.wait(lambda u: (m := u.chat()["messages"][-1])["rating"] == 1 and not m["ratingReason"], timeout=10,
                  what="the thumbs up without the reason")
    except AutomationError:
        m = s.messages()[-1]
        raise Failed(f"after thumbs up: rating {m['rating']}, reason {m['ratingReason']!r}")


def test_two_models_answer_side_by_side(s):
    """Ticking a second model in the model menu asks both: one reply per model under the same question, in
    columns side by side, each with its own actions; picking a column goes on from it, and the reopened chat
    shows them side by side again."""
    s.new_chat()
    first = s.chat()["composerModel"]
    s.ui.click(id="model.picker")
    s.ui.wait(lambda u: u.find(prefix="model.check."), timeout=5, what="the model menu's checkboxes")
    others = [e["id"][len("model.check."):] for e in s.ui.find(prefix="model.check.") if e["id"] != "model.check." + first]
    if not others:
        raise Failed("the model menu's Recent list has no second model to tick")
    second = others[0]
    s.ui.click(id="model.check." + second)
    s.ui.wait(lambda u: u.chat()["composerAlso"] == [second], timeout=5, what="the second model to be ticked")
    check(s.ui.find(prefix="model.check."), "ticking a checkbox closed the model menu")
    s.ui.click(id="model.picker")  # the menu's button closes it again
    s.ui.wait(lambda u: not u.find(prefix="model.check."), timeout=5, what="the model menu to close")
    s.send("UITest. Reply with one short line.")
    s.ui.wait(lambda u: u.chat().get("chatId"), timeout=20, what="the new chat to get an id")
    cid = s.remember_chat()

    def answered(u):
        c = u.chat()
        cols = c.get("columns") or []
        return not c["isStreaming"] and len(cols) == 2 and all(x["done"] for x in cols) and c
    c = s.ui.wait(answered, timeout=REPLY_TIMEOUT, what="both models' replies to finish")
    cols = c["columns"]
    check([x["model"] for x in cols] == [first, second], f"columns are {[x['model'] for x in cols]}")
    check(all(x["text"].strip() for x in cols), f"a reply is empty: {[x['text'][:40] for x in cols]}")
    question = c["messages"][-2]
    check(question["models"] == [first, second], f"the question asks {question['models']}")
    check(sorted(question["childrenIds"]) == sorted(x["shown"] for x in cols),
          "the replies aren't both under the question")
    # The conversation goes on from the last model's reply, as in the web app.
    check([x["followed"] for x in cols] == [False, True], f"followed columns {[x['followed'] for x in cols]}")
    for i in (0, 1):
        check(s.ui.find(id="reply.copy", within=f"replies.column.{i}") or s.ui.find(prefix="reply.", within=f"replies.column.{i}"),
              f"column {i} has no actions")
    s.ui.snapshot(ARTIFACTS / "two-models.png")

    s.ui.click(id="replies.pick.0")
    s.ui.wait(lambda u: [x["followed"] for x in u.chat().get("columns", [])] == [True, False], timeout=5,
              what="the first column to be followed")
    check(s.messages()[-1]["model"] == first, f"the conversation goes on from {s.messages()[-1]['model']}")

    s.new_chat()
    check(s.chat()["composerAlso"] == [], f"a new chat still asks {s.chat()['composerAlso']} too")
    s.ui.select_chat(cid)
    c = s.ui.wait(lambda u: u.chat().get("chatId") == cid and len(u.chat().get("columns") or []) == 2 and u.chat(),
                  timeout=10, what="the reopened chat's columns")
    check(c["composerModel"] == first and c["composerAlso"] == [second],
          f"the reopened chat asks {c['composerModel']} + {c['composerAlso']}")


def test_library_row_opens_the_library(s):
    """The sidebar has Library under New; it opens the Library page of the model's documents and decks."""
    rows = [e["id"] for e in s.ui.find(prefix="sidebar.") if e["id"] in ("sidebar.newChat", "sidebar.library")]
    check(rows[:2] == ["sidebar.newChat", "sidebar.library"], f"the rows above the chats are {rows}")
    s.ui.click(id="sidebar.library")
    s.ui.wait(lambda u: u.state()["selection"] == "library", timeout=5, what="the Library page to open")
    time.sleep(1)
    s.ui.snapshot(ARTIFACTS / "library.png")
    s.new_chat()


def test_continue_response(s):
    s.ensure_chat()
    if not s.ui.find(id="reply.continue"):
        raise Failed("no Continue Response button under the latest finished reply")
    before = s.messages()
    old = before[-1]
    s.ui.click(id="reply.continue", index=-1)
    # A short continuation can stream and finish between two looks, and its words may go into the reply's
    # output items rather than `content`: what the reply shows (`text`) is what's compared.
    s.ui.wait(lambda u: u.chat()["isStreaming"] or u.chat()["messages"][-1]["text"] != old["text"],
              timeout=30, what="Continue to start")
    c = s.wait_reply_done(len(before) - 1)
    new = c["messages"][-1]
    check(new["id"] == old["id"], f"Continue should extend the same reply, got a new message {new['id']}")
    check(len(c["messages"]) == len(before), "Continue added messages")
    check(new["text"].startswith(old["text"].rstrip()[:40]), "the continued reply lost its start")


def test_edit_question_save_only(s):
    s.ensure_chat()
    before = s.messages()
    question = [m for m in before if m["role"] == "user"][-1]
    s.ui.click(id="message.edit", within=f"message.user.{question['id']}")
    s.ui.wait(lambda u: u.find(id="edit.field"), timeout=5, what="the question editor")
    s.select_all_and_type("edit.field", "UITest edited. One line.")
    s.ui.click(id="edit.save")
    s.ui.wait(lambda u: [m for m in u.chat()["messages"] if m["id"] == question["id"]][0]["content"] == "UITest edited. One line.",
              timeout=15, what="the question to change in place")
    time.sleep(3)
    c = s.chat()
    check(not c["isStreaming"], "Save started a new reply")
    check([m["id"] for m in c["messages"]] == [m["id"] for m in before], "Save changed which messages are shown")
    check(not s.ui.find(id="edit.field"), "the editor stayed open after Save")


def test_edit_reply_save(s):
    s.ensure_chat()
    before = s.messages()
    reply = before[-1]
    s.ui.click(id="reply.edit", index=-1)
    s.ui.wait(lambda u: u.find(id="replyEdit.field"), timeout=5, what="the reply editor")
    s.select_all_and_type("replyEdit.field", "UITest edited reply.")
    s.ui.click(id="replyEdit.save")
    s.ui.wait(lambda u: u.chat()["messages"][-1]["content"] == "UITest edited reply.", timeout=15,
              what="the reply to change in place")
    c = s.chat()
    check(c["messages"][-1]["id"] == reply["id"], "Save made a new reply instead of changing it")
    check(len(c["messages"]) == len(before), "Save changed the number of messages")


def test_sidebar_folders_chats_dates(s):
    """The sidebar is a list of sections: Folders (its header with + and the chat list's ⋯), then the chats under
    date sections, Today first, with no Chats heading and no sort choices; each title flush with the row's
    leading edge and no dot before it."""
    s.ensure_chat()
    s.ui.wait(lambda u: u.find(id="sidebar.heading.Folders"), timeout=10, what="the Folders heading")
    check(not s.ui.find(id="sidebar.heading.Chats"), "the Chats heading should be gone")
    dates = s.ui.wait(lambda u: u.find(prefix="sidebar.date."), timeout=10, what="date headings")
    check(dates[0]["id"] == "sidebar.date.Today", f"first date heading is {dates[0]['id']}, expected Today")
    try:
        row = s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{s.chat_id}", within="sidebar.section.Chats"), timeout=10,
                        what="the test chat in the chat list")
    except AutomationError:
        raise Failed(f"the test chat isn't in the chat list; pinned {[c['id'] for c in s.ui.state()['pinned']]}, "
                     f"listed {any(c['id'] == s.chat_id for c in s.ui.state()['sidebarChats'])}")
    today, nxt = dates[0]["frame"][1], (dates[1]["frame"][1] if len(dates) > 1 else 10**9)
    check(today < row[0]["frame"][1] < nxt, "the test chat isn't under Today")
    fh = s.ui.find(id="sidebar.heading.Folders")[0]["frame"]
    check(fh[1] < today, "Folders should come before the chats")
    plus = s.ui.find(id="sidebar.newFolder")[0]["frame"]
    check(abs((plus[1] + plus[3] / 2) - (fh[1] + fh[3] / 2)) <= 2, "the Folders + isn't centred on its heading")
    # The ⋯ menu and the date headings' context menu hold which chats show and Mark All as Read, and no sort order.
    menu = s.open_context_menu("sidebar.date.Today", expect="Chats")
    s.ui.pick_menu()
    titles = str(menu)
    check("Archived" in titles and "Mark All as Read" in titles, f"the options lack Archived or Mark All as Read: {menu}")
    check("Last activity" not in titles and "Folders by" not in titles, f"sort choices are still offered: {menu}")
    # Dots sit before the title, at the row's leading edge.
    for dot in s.ui.find(prefix="sidebar.unreadDot") + s.ui.find(prefix="sidebar.approvalDot"):
        x, _, w, _ = dot["frame"]
        check(x < 40, f"a dot sits at x={x}, not before the title")


def test_sidebar_unread_dot_on_the_right(s):
    """A chat whose reply finishes while another chat is open shows the unread dot before its title (a row
    without a dot keeps its title flush left), with the spinner at the row's right end while it replies; opening
    it clears the dot."""
    cid = s.new_saved_chat("UITest unread. Reply with one word.")
    count = len(s.messages())
    s.send("Count from 1 to 60, one number per line.")
    s.ui.wait(lambda u: u.chat()["isStreaming"], timeout=30, what="the reply to start")
    s.new_chat()
    spinner = s.ui.wait(lambda u: u.find(id="sidebar.working", within=f"sidebar.chat.{cid}"), timeout=10,
                        what="the spinner in the replying chat's row")[0]
    row = s.ui.find(id=f"sidebar.chat.{cid}")[0]
    rx, _, rw, _ = row["frame"]
    check(spinner["frame"][0] > rx + rw - 40, f"the spinner at x={spinner['frame'][0]} isn't at the row's right end")
    s.ui.wait(lambda u: any(c["id"] == cid and c["unread"] and not c["working"] for c in u.state()["sidebarChats"]),
              timeout=REPLY_TIMEOUT, what="the chat to finish and be unread")
    dot = s.ui.wait(lambda u: u.find(id="sidebar.unreadDot", within=f"sidebar.chat.{cid}"), timeout=10,
                    what="the unread dot in the chat's row")[0]
    check(not s.ui.find(id="sidebar.working", within=f"sidebar.chat.{cid}"), "the spinner stayed after the reply")
    row = s.ui.find(id=f"sidebar.chat.{cid}")[0]
    rx, _, rw, _ = row["frame"]
    check(dot["frame"][0] < rx + 12, f"the dot at x={dot['frame'][0]} isn't before the title (row from {rx})")
    plain = next((r for r in s.ui.find(prefix="sidebar.chat.") if r["id"] != f"sidebar.chat.{cid}"
                  and not s.ui.find(prefix="sidebar.unreadDot", within=r["id"])), None)
    if plain:
        check(abs(plain["frame"][0] - rx) <= 1, "rows don't start at the same place")
    s.ui.click(id=f"sidebar.chat.{cid}")
    s.ui.wait(lambda u: u.state()["selection"] == "chat:" + cid, timeout=10, what="the chat to open")
    s.ui.wait(lambda u: len(u.chat()["messages"]) > count + 1, timeout=20, what="the chat to load")
    s.ui.wait(lambda u: not u.find(id="sidebar.unreadDot", within=f"sidebar.chat.{cid}"), timeout=10,
              what="the dot to go once the chat is open")


def sidebar_layout_problems(ui):
    """Rows and headers of the sidebar that overlap another, and headers shown more than once."""
    marks = [m for m in ui.find(prefix="sidebar.")
             if m["id"].startswith(("sidebar.chat.", "sidebar.date.", "sidebar.heading.", "sidebar.folderRow."))
             and m["frame"][3] > 0]
    problems = []
    ids = [m["id"] for m in marks]
    for heading in {i for i in ids if not i.startswith("sidebar.chat.")}:
        if ids.count(heading) > 1:
            problems.append(f"{heading} shows {ids.count(heading)} times")
    for i, a in enumerate(marks):
        for b in marks[i + 1:]:
            ay, ah, by, bh = a["frame"][1], a["frame"][3], b["frame"][1], b["frame"][3]
            if ay < by + bh - 1 and by < ay + ah - 1:
                problems.append(f"{a['id']} {a['frame']} overlaps {b['id']} {b['frame']}")
    return problems


def test_sidebar_rows_stay_apart_while_chats_change(s):
    """Chats saved, renamed and deleted in quick succession and a new folder leave every sidebar row and header in a
    place of its own, each header once (no rows drawn over each other, no repeated Today)."""
    made = []
    try:
        for n in range(4):
            made.append(s.ui.create_chat(f"UITest churn {n}", title=f"UITest churn {n}"))
        s.ui.rename_chat(made[0], "UITest churn renamed")
        s.ui.rename_chat(made[2], "UITest churn renamed too")
        s.ui.delete_chat(made[1])
        s.ui.delete_chat(made[3])
        folder = s.create_folder("UITest churn folder")
        s.ui.wait(lambda u: not any(c["id"] in (made[1], made[3]) for c in u.state()["sidebarChats"])
                  and u.find(id=f"sidebar.folderRow.{folder['id']}")
                  and any(c["title"] == "UITest churn renamed too" for c in u.state()["sidebarChats"]),
                  timeout=20, what="the sidebar to catch up")
        time.sleep(1)
        problems = sidebar_layout_problems(s.ui)
        if problems:
            s.ui.snapshot(ARTIFACTS / "sidebar-overlap.png")
        check(not problems, "; ".join(problems[:6]))
        check(s.ui.find(id=f"sidebar.chat.{made[0]}") and s.ui.find(id=f"sidebar.chat.{made[2]}"),
              "a renamed chat is missing from the sidebar")
        check(not s.ui.find(id=f"sidebar.chat.{made[1]}"), "a deleted chat still shows")
    finally:
        # Only the chats still there: deleting one already gone ends in an error alert after the test.
        for cid in [made[0], made[2]] if len(made) == 4 else made:
            s.ui.delete_chat(cid)


def sidebar_row_view_problems(ui):
    """Row views AppKit still draws in the sidebar that belong to no row, or two for one row or one place."""
    views = ui.call("sidebarRowViews")["views"]
    problems = [f"a row view at {v['frame']} belongs to no row" for v in views if v["row"] < 0]
    for key, what in ((lambda v: v["row"], "row"), (lambda v: v["frame"][1], "y")):
        seen = {}
        for v in views:
            if v["row"] >= 0 and seen.setdefault(key(v), v) is not v:
                problems.append(f"two row views at {what} {key(v)}")
    return problems


def test_sidebar_rows_stay_apart_while_sections_fold(s):
    """Sections folded and opened while chats are saved, renamed and moved to the top leave one row view for each
    row, each in its own place (a chat was drawn twice, the upper copy half its old title and half its new)."""
    made = []
    try:
        for n in range(3):
            s.ui.call("createChat", question=f"UITest fold {n}", title=f"UITest fold {n}")
            for keys in (["date.Today"], ["folders", "pinned"]):
                s.ui.call("setSidebarCollapsed", keys=keys)
                time.sleep(0.1)
                s.ui.call("setSidebarCollapsed", keys=[])
            if made:
                s.ui.rename_chat(made[0], f"UITest fold renamed {n}")
            made.append(s.ui.wait(lambda u: u.call("createChat", poll=True).get("id"), timeout=20, what="the new chat"))
        s.ui.wait(lambda u: any(c["title"] == "UITest fold renamed 2" for c in u.state()["sidebarChats"]),
                  timeout=20, what="the sidebar to catch up")
        time.sleep(1)
        problems = sidebar_layout_problems(s.ui) + sidebar_row_view_problems(s.ui)
        if problems:
            s.ui.snapshot(ARTIFACTS / "sidebar-fold-overlap.png")
        check(not problems, "; ".join(problems[:6]))
    finally:
        s.ui.call("setSidebarCollapsed", keys=[])
        for cid in made:
            s.ui.delete_chat(cid)


def clear_sidebar_search(s):
    """Empties the sidebar's search field through its own editor. Never a Delete key: with the focus on the list
    instead, Delete asks to delete the selected chat."""
    s.ui.wait(lambda u: u.call("focusSearchField")["focused"], timeout=5, what="the search field's focus")
    s.ui.replace_text("")
    s.ui.wait(lambda u: u.state()["sidebarQuery"] == "", timeout=5, what="the search field to empty")


def test_sidebar_search_field(s):
    """Typing in the sidebar's search field shows the matching chats in place of the sections (a chat found by
    its title), and clearing it brings the sections back."""
    word = f"needle{int(time.time()) % 100000}"
    cid = s.ui.create_chat(f"UITest search {word}", title=f"UITest {word}")
    s.created.append(cid)
    for attempt in range(3):  # the field takes the focus a moment after it's given it
        s.ui.wait(lambda u: u.call("focusSearchField")["focused"], timeout=5, what="the search field's focus")
        time.sleep(0.3)
        s.ui.type(word)
        try:
            s.ui.wait(lambda u: u.state()["sidebarQuery"] == word, timeout=3, what="the typed search")
            break
        except AutomationError:
            if attempt == 2:
                st = s.ui.state()
                raise Failed(f"the search field holds {st['sidebarQuery']!r} after typing {word!r}; keys went to "
                             f"{st.get('eventWindow')}, the field shows {st.get('searchFieldText')}")
            clear_sidebar_search(s)
    s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{cid}", within="sidebar.results"), timeout=15, what="the chat among the results")
    check(not s.ui.find(prefix="sidebar.date."), "the date sections still show while searching")
    rows = s.ui.find(prefix="sidebar.chat.")
    check(len(rows) == 1, f"other chats show for {word}: {[r['id'] for r in rows]}")
    clear_sidebar_search(s)
    s.ui.wait(lambda u: u.find(prefix="sidebar.date."), timeout=10, what="the date sections back")
    check(not s.ui.find(prefix="sidebar.search"), "the Search row is still in the sidebar")


def test_settings_has_the_plugins_panes(s):
    """Plugins moved from the sidebar into Settings, as Open WebUI places them: Workspace's Prompts, Skills and
    Tools for everyone, and for an admin the Admin Panel's Functions and Integrations (tool servers); Manage
    Skills… in the composer opens the Skills pane."""
    check(not s.ui.find(id="sidebar.plugins"), "Plugins is still in the sidebar")
    try:
        s.ui.call("openSettings", pane="prompts")
        s.ui.wait(lambda u: u.find(id="settings.nav.prompts"), timeout=10, what="Settings")
        admin = s.ui.state().get("user", {}).get("role") == "admin" if isinstance(s.ui.state().get("user"), dict) else True
        for pane in ["prompts", "skills", "tools"] + (["functions", "integrations"] if admin else []):
            s.ui.click(id=f"settings.nav.{pane}")
            s.ui.wait(lambda u: u.find(id=f"settings.pane.{pane}"), timeout=10, what=f"the {pane} pane")
        s.ui.click(id="settings.nav.prompts")
        s.ui.wait(lambda u: u.find(id="workspace.prompts"), timeout=15, what="the prompts list")
        s.ui.click(id="settings.nav.tools")
        s.ui.wait(lambda u: u.find(id="plugins.installed"), timeout=15, what="the installed tools")
    finally:
        s.ui.call("openSettings")
        time.sleep(0.5)


def test_folder_chats_in_recents_and_search(s):
    """A chat in a folder still shows in the new chat's Recents, in Search and in Quick Ask's list, as Open
    WebUI's search finds chats in folders."""
    cid = s.new_saved_chat("UITest recents. Reply with one word.")
    folder = s.create_folder("UITest recents folder")
    s.context_menu(f"sidebar.chat.{cid}", "Move to Folder", "UITest recents folder")
    s.ui.wait(lambda u: not u.find(id=f"sidebar.chat.{cid}", within="sidebar.section.Chats")
              or not any(c["id"] == cid for c in u.state()["sidebarChats"]), timeout=15, what="the chat to leave Chats")
    s.new_chat()
    check(any(c["id"] == cid for c in s.ui.state()["recentChats"]), "the chat in a folder isn't among the recent chats")
    s.ui.wait(lambda u: u.find(id=f"recents.chat.{cid}"), timeout=10, what="the chat in a folder under Recents")
    s.ui.call("showSearch")  # the ⌘K Search palette
    s.ui.wait(lambda u: u.find(id=f"search.row.chat:{cid}"), timeout=10, what="the chat in a folder in Search")
    s.ui.key("escape")
    s.ui.wait(lambda u: not u.find(prefix="search.row."), timeout=5, what="Search to close")
    s.ui.delete_folder(folder["id"])


def test_folders_create_move_rename_delete(s):
    cid = s.new_saved_chat("UITest folder chat. Reply with one word.")
    folder = s.create_folder("UITest folder")
    fid = folder["id"]
    s.ui.wait(lambda u: u.find(id=f"sidebar.folderRow.{fid}", within="sidebar.section.Folders"), timeout=10,
              what="the new folder under Folders")
    menu = s.context_menu(f"sidebar.chat.{cid}", "Move to Folder", "UITest folder")
    move = next((m for m in menu if m["title"] == "Move to Folder"), None)
    check(move and any(i["title"] == "UITest folder" for i in move.get("items", [])), f"Move to Folder doesn't list the folder: {menu}")
    s.ui.wait(lambda u: not any(c["id"] == cid for c in u.state()["sidebarChats"]), timeout=15, what="the chat to leave Chats")
    s.ui.expand_folder(fid, True)
    s.ui.wait(lambda u: any(c["id"] == cid for c in s.folder("UITest folder")["chats"]), timeout=15, what="the chat in the folder")
    s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{cid}", within=f"sidebar.folder.{fid}"), timeout=10,
              what="the chat's row inside the open folder")
    # Its menu now offers Remove from Folder and marks the folder it's in.
    menu = s.open_context_menu(f"sidebar.chat.{cid}", expect="Move to Folder")
    s.ui.pick_menu()
    time.sleep(0.5)
    move = next(m for m in menu if m["title"] == "Move to Folder")
    titles = [i["title"] for i in move["items"]]
    check("Remove from Folder" in titles, f"no Remove from Folder for a chat in a folder: {titles}")
    # Rename.
    s.context_menu(f"sidebar.folderRow.{fid}", "Rename…")
    s.wait_alert("Rename")
    s.ui.select_all()
    s.ui.type("UITest folder renamed")
    s.ui.press(role="AXButton", label="Rename")
    s.ui.wait(lambda u: s.folder("UITest folder renamed"), timeout=15, what="the folder's new name")
    # Delete: the folder goes, its chat moves back to Chats.
    s.context_menu(f"sidebar.folderRow.{fid}", "Delete…")
    s.wait_alert("Delete")
    s.ui.press(role="AXButton", label="Delete")
    s.ui.wait(lambda u: not any(f["id"] == fid for f in u.state()["folders"]), timeout=15, what="the folder to go")
    s.ui.wait(lambda u: any(c["id"] == cid for c in u.state()["sidebarChats"]), timeout=15, what="the chat back under Chats")
    s.folders.remove(fid)


def test_read_only_shared_folder_menu(s):
    """A folder shared with the person read-only shows folder.and.person and offers Mark All as Read but not New
    Subfolder, Rename or Delete, and Move to Folder doesn't list it; their own folder shows folder and offers all of them."""
    cid = s.new_saved_chat("UITest shared folder. Reply with one word.")
    folder = s.create_folder("UITest shared folder")
    fid = folder["id"]
    s.ui.wait(lambda u: u.find(id=f"sidebar.folderRow.{fid}", within="sidebar.section.Folders"), timeout=10,
              what="the new folder under Folders")
    own = str(s.open_context_menu(f"sidebar.folderRow.{fid}", expect="Rename…"))
    s.ui.pick_menu()
    time.sleep(0.5)
    check(all(t in own for t in ("New Subfolder…", "Rename…", "Mark All as Read", "Delete…")), f"own folder's menu: {own}")
    own_state = [f for f in s.ui.state()["folders"] if f["id"] == fid]
    check(own_state and own_state[0].get("symbol") == "folder", f"own folder's icon isn't folder: {own_state}")
    s.ui.call("shareFolderLocally", id=fid, owner="UITest owner", write=False)
    s.ui.wait(lambda u: any(f["id"] == fid and f["shared"] and not f["writeAccess"] and f["symbol"] == "folder.and.person"
                            for f in u.state()["folders"]),
              timeout=5, what="the folder to show as shared read-only, with the shared folder icon")
    s.ui.snapshot(ARTIFACTS / "shared-folder.png")
    menu = str(s.open_context_menu(f"sidebar.folderRow.{fid}", expect="Mark All as Read"))
    s.ui.pick_menu()
    time.sleep(0.5)
    check("Mark All as Read" in menu and not any(t in menu for t in ("New Subfolder…", "Rename…", "Delete…")),
          f"read-only shared folder's menu: {menu}")
    chat_menu = s.open_context_menu(f"sidebar.chat.{cid}", expect="Move to Folder")
    s.ui.pick_menu()
    time.sleep(0.5)
    move = next((m for m in chat_menu if m["title"] == "Move to Folder"), {"items": []})
    check(not any(i["title"] == "UITest shared folder" for i in move.get("items", [])),
          f"Move to Folder lists the read-only folder: {[i['title'] for i in move.get('items', [])]}")


# MARK: Long threads (run with --long)

def test_pin_and_unpin(s):
    """Pin from a chat's context menu moves it to Pinned; Unpin puts it back among the chats."""
    cid = s.new_saved_chat()
    s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{cid}"), timeout=10, what="the chat in the sidebar")
    s.context_menu(f"sidebar.chat.{cid}", "Pin")
    s.ui.wait(lambda u: any(c["id"] == cid for c in u.state()["pinned"]), timeout=10, what="the chat to be pinned")
    s.ui.wait(lambda u: u.find(id="sidebar.heading.Pinned"), timeout=5, what="the Pinned section")
    s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{cid}", within="sidebar.pinned"), timeout=5, what="the chat under Pinned")
    check(not any(c["id"] == cid for c in s.ui.state()["sidebarChats"]), "a pinned chat is still listed among the chats")
    menu = s.context_menu(f"sidebar.chat.{cid}", "Unpin")
    check("Unpin" in str(menu), f"a pinned chat's menu doesn't offer Unpin: {menu}")
    s.ui.wait(lambda u: not any(c["id"] == cid for c in u.state()["pinned"]), timeout=10, what="the chat to be unpinned")
    s.ui.wait(lambda u: any(c["id"] == cid for c in u.state()["sidebarChats"]), timeout=10, what="the chat back among the chats")
    check(not s.ui.find(id="sidebar.heading.Pinned") or not s.ui.find(id=f"sidebar.chat.{cid}", within="sidebar.pinned"),
          "the unpinned chat still shows under Pinned")


def test_regenerate_variants_and_version_arrows(s):
    """A suggested change, More Concise and Add Details each add a version of the reply; the arrows step through
    the versions and stop at both ends."""
    s.new_saved_chat("UITest. Name a colour in one word.")
    question = s.messages()[-2]["id"]

    def regenerate(how):
        before = s.messages()[-1]["id"]
        if how == "suggestion":
            s.suggest_change("UITest answer in French")
        else:
            s.ui.click(id="reply.retry", index=-1)
            s.ui.wait(lambda u: u.find(id="retry.tryAgain"), timeout=5, what="the Retry menu")
            s.ui.click(id=f"retry.{how}")
        try:
            s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] != before, timeout=20, what=f"a new version after {how}")
        except AutomationError:
            if how != "suggestion":
                raise
            st = s.ui.state()
            raise Failed(f"no new version after the suggestion; popover open: {bool(s.ui.find(id='retry.suggestion'))}, "
                         f"keys went to {st.get('eventWindow')} holding {st.get('focusedText')!r}, "
                         f"last keys {st.get('lastKeys', [])[-4:]}")
        # The model may answer Add Details with a question of its own (ask_user); that isn't what's tested.
        def settled(u):
            if u.find(id="askUser.cancel"):
                u.click(id="askUser.cancel")
                return False
            c = u.chat()
            return not c.get("isStreaming") and c["messages"][-1]["role"] == "assistant" and c["messages"][-1]["done"]
        s.ui.wait(settled, timeout=REPLY_TIMEOUT, interval=1, what=f"the version from {how} to finish")

    for how in ["suggestion", "moreConcise", "addDetails"]:
        regenerate(how)
    parent = next(m for m in s.messages() if m["id"] == question)
    versions = parent["childrenIds"]
    check(len(versions) == 4, f"expected 4 versions of the reply, the question has {versions}")
    check(s.messages()[-1]["id"] == versions[-1], "the newest version isn't the one shown")

    def shown():
        return s.messages()[-1]["id"]
    try:  # follow-ups come in under the newest version and move the row about
        s.ui.wait(lambda u: u.chat()["messages"][-1].get("followUps"), timeout=10, what="follow-ups")
    except AutomationError:
        pass
    time.sleep(1)
    def step(arrow, i):
        s.ui.click(id=arrow, index=-1)
        try:
            s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] == versions[i], timeout=5, what=f"version {i + 1}")
        except AutomationError:
            s.ui.snapshot(ARTIFACTS / "versions-stuck.png")
            now = shown()
            at = versions.index(now) + 1 if now in versions else now
            arrows = [(m["id"], m["frame"]) for m in s.ui.find(prefix="version.")]
            raise Failed(f"{arrow} to version {i + 1} left version {at} shown; arrows {arrows}; "
                         f"last message {s.messages()[-1]}")
    for i in range(2, -1, -1):
        step("version.previous", i)
    s.ui.click(id="version.previous", index=-1)
    time.sleep(1)
    check(shown() == versions[0], "Previous went past the first version")
    for i in range(1, 4):
        step("version.next", i)
    s.ui.click(id="version.next", index=-1)
    time.sleep(1)
    check(shown() == versions[-1], "Next went past the last version")


def test_ask_user_waits_and_versions_stay_reachable(s):
    """A new version that asks the person a question (ask_user) reads "Waiting for your answer" without a spinner,
    the earlier version is reachable with the arrows while it waits and the card is back on returning, and Cancel
    leaves nothing pending."""
    cid = s.new_saved_chat("UITest. Name a colour in one word.")
    first = s.messages()[-1]["id"]
    s.suggest_change("Before answering, use the ask_user tool to ask me which shade I prefer, with two options.")
    s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] != first, timeout=20, what="the new version to start")
    try:
        s.ui.wait(lambda u: u.find(id="askUser.card"), timeout=REPLY_TIMEOUT, what="the question card")
    except AutomationError:
        raise Failed("the model didn't ask (no ask_user call); nothing to check")
    time.sleep(1.5)
    s.ui.snapshot(ARTIFACTS / "ask-user-waiting.png")
    waiting = s.messages()[-1]["id"]
    check(waiting != first, "the question isn't on a new version")
    s.ui.click(id="version.previous", index=-1)
    s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] == first, timeout=5, what="the earlier version")
    check(not s.ui.find(id="askUser.card"), "the question card shows on the earlier version")
    s.ui.click(id="version.next", index=-1)
    s.ui.wait(lambda u: u.chat()["messages"][-1]["id"] == waiting, timeout=5, what="back to the waiting version")
    s.ui.wait(lambda u: u.find(id="askUser.card"), timeout=5, what="the question card again")
    s.ui.click(id="askUser.cancel")
    s.ui.wait(lambda u: not u.find(id="askUser.card"), timeout=10, what="Cancel to close the card")
    s.ui.wait(lambda u: not u.chat()["isStreaming"] and u.chat()["messages"][-1]["done"], timeout=REPLY_TIMEOUT,
              what="the version to finish after Cancel")
    time.sleep(1)
    check(not s.ui.find(id="sidebar.approvalDot", within=f"sidebar.chat.{cid}"), "the chat's approval dot is left in the sidebar")


def test_stop_keeps_partial_reply(s):
    """Stop during a stream ends it and keeps what was written, also after the chat is opened again."""
    s.new_chat()
    # A long reply written in the chat itself: an essay is now often written as a document beside the chat, which
    # doesn't stream into the reply.
    s.send("UITest. Count from one to four hundred in words, one number per line, right here in the chat.")
    s.ui.wait(lambda u: (c := u.chat()).get("isStreaming") and c["messages"] and c["messages"][-1]["role"] == "assistant"
              and len(c["messages"][-1]["text"] or "") > 150, timeout=REPLY_TIMEOUT, what="the reply to be under way")
    cid = s.remember_chat()
    s.ui.click(id="chat.stop")
    c = s.ui.wait(lambda u: not (c := u.chat()).get("isStreaming", True) and c, timeout=15, what="the stream to stop")
    partial = c["messages"][-1]["text"]
    check(len(partial) > 100, f"Stop left {len(partial)} characters of the reply")
    time.sleep(3)
    after = s.messages()[-1]["text"]
    check(after.startswith(partial[:100]) and len(after) < len(partial) + 400,
          f"the reply kept growing after Stop ({len(partial)} -> {len(after)} characters)")
    s.new_chat()
    s.ui.select_chat(cid)
    s.ui.wait(lambda u: u.chat().get("chatId") == cid and u.chat()["messages"], timeout=10, what="the chat to load")
    reopened = s.ui.wait(lambda u: len(u.chat()["messages"]) == 2 and u.chat()["messages"][-1]["text"] and u.chat(),
                         timeout=10, what="the reply after reopening")["messages"][-1]["text"]
    check(reopened.strip().startswith(partial[:100].strip()), f"after reopening the reply is {reopened[:120]!r}")


def test_fork_and_delete_message(s):
    """Fork from Here opens a copy of the chat up to that reply; Delete Message removes the reply."""
    cid = s.new_saved_chat()
    s.send("UITest. Name a number in one word.")
    s.wait_reply_done(2)
    s.ui.click(id="reply.more", index=-1)
    s.ui.wait(lambda u: u.find(id="menu.fork"), timeout=5, what="the More menu")
    s.ui.click(id="menu.fork")
    fork = s.ui.wait(lambda u: (sel := u.state()["selection"] or "").startswith("chat:") and sel != "chat:" + cid
                     and u.chat().get("chatId") == sel[5:] and len(u.chat()["messages"]) == 4 and sel[5:],
                     timeout=20, what="the forked chat to open")
    s.created.append(fork)
    s.ui.select_chat(cid)
    s.ui.wait(lambda u: u.chat().get("chatId") == cid and len(u.chat()["messages"]) == 4, timeout=10, what="the chat to load")
    reply = s.messages()[-1]["id"]
    s.ui.click(id="reply.more", index=-1)
    s.ui.wait(lambda u: u.find(id="menu.deleteMessage"), timeout=5, what="the More menu")
    s.ui.click(id="menu.deleteMessage")
    s.wait_alert("Delete")
    s.ui.press(role="AXButton", label="Delete")
    s.ui.wait(lambda u: all(m["id"] != reply for m in u.chat()["messages"]), timeout=10, what="the reply to go")
    check(len(s.messages()) == 3, f"after deleting the reply the path has {len(s.messages())} messages")
    s.new_chat()
    s.ui.select_chat(cid)
    s.ui.wait(lambda u: u.chat().get("chatId") == cid and u.chat()["messages"], timeout=10, what="the chat to load")
    time.sleep(1)
    check(all(m["id"] != reply for m in s.messages()), "the deleted reply is back after reopening the chat")


# Replies the rendering test puts in place with the reply editor, so what's drawn doesn't depend on the model.
RENDER_MARKDOWN = """# Heading one
## Heading two
Plain text with **bold**, *italic*, ~~strike~~, `inline code` and a [link](https://openwebui.com).

---

1. First ordered
   - nested bullet
     - deeper bullet
2. Second with code:

   ```python
   print("inside a list")
   ```

- [ ] open task
- [x] done task

> A quote line
>> A nested quote
>
> Back to the outer quote

Text with a footnote[^1].

| Left | Center | Right | Code |
|:-----|:------:|------:|:---|
| apple | 1 | 1.00 | `let x = 1` |
| banana with a long name | 22 | 22.50 | `array.map { $0 * 2 }.reduce(0, +)` |

```swift
struct Greeting { let name: String }
```"""

RENDER_VISUALS = """Inline math $E = mc^2$ in a sentence.

$$
\\int_0^1 x^2\\,dx = \\frac{1}{3}
$$

```mermaid
graph TD
  A[Start] --> B{Choice}
  B -->|Yes| C[Do it]
  B -->|No| D[Skip]
```

![Open WebUI logo](/static/favicon.png)"""

RENDER_HTML = """```html
<!DOCTYPE html>
<html><body style="font-family: sans-serif">
<h1 style="color: teal">HTML preview</h1>
<p>A paragraph in an HTML artifact.</p>
</body></html>
```"""


def ink_share(path, box=None):
    """The share of an image's pixels (in `box`) that aren't its most common colour."""
    from PIL import Image
    img = Image.open(path).convert("RGB")
    if box:
        img = img.crop(box)
    img = img.resize((max(1, img.width // 4), max(1, img.height // 4)))
    pixels = list(img.getdata())
    bg = max(set(pixels[:: max(1, len(pixels) // 2000)]), key=pixels.count)
    return sum(1 for p in pixels if sum(abs(a - b) for a, b in zip(p, bg)) > 60) / max(1, len(pixels))


def render_reply(s, name, content):
    """A new turn whose reply is replaced by `content` with the reply editor; returns the reply's row id."""
    n = len(s.messages())
    s.send(f"UITest render {name}. Reply with OK only.")
    s.wait_reply_done(n)
    s.remember_chat()
    reply_id = s.messages()[-1]["id"]
    # Follow-up suggestions arrive after the reply and push the rows around; a click must not land on one.
    try:
        s.ui.wait(lambda u: u.chat()["messages"][-1].get("followUps"), timeout=10, what="follow-ups")
    except AutomationError:
        pass
    time.sleep(1)
    for _ in range(4):
        s.ui.click(id="reply.edit", index=-1)
        try:
            s.ui.wait(lambda u: u.find(id="replyEdit.field"), timeout=4, what="the reply editor")
            break
        except AutomationError:
            time.sleep(2)
    s.ui.click(id="replyEdit.field")
    time.sleep(0.3)
    s.ui.replace_text(content)
    s.ui.click(id="replyEdit.save")
    s.ui.wait(lambda u: next((m for m in u.chat()["messages"] if m["id"] == reply_id), {}).get("content", "").strip()
              == content.strip(), timeout=15, what="the reply to save")
    check(s.messages()[-1]["id"] == reply_id, "a message was sent while editing the reply")
    return f"message.assistant.{reply_id}"


def bring_into_view(s, marker, index):
    """Scrolls the conversation with the wheel until the view is in its visible part, above the chat bar."""
    for _ in range(12):
        found = s.ui.find(id=marker)
        if not found:
            raise Failed(f"no {marker} on screen")
        x, y, w, h = found[index]["frame"]
        tx, ty, tw, th = s.ui.transcript()["frame"]
        bar = s.ui.find(id="chat.field")
        bottom = (bar[0]["frame"][1] - 40) if bar else ty + th - 120
        if y < ty + 60:
            s.ui.wheel(y - (ty + 160))
        elif y + h > bottom:
            s.ui.wheel(min(y + h - bottom + 40, y - (ty + 160)))
        else:
            return
        time.sleep(0.6)


def open_full_screen(s, marker, index, what):
    """Opens a full-screen viewer, checks it shows something and closes it; returns the snapshot's path."""
    bring_into_view(s, marker, index)
    s.ui.click(id=marker, index=index)
    try:
        s.ui.wait(lambda u: u.find(id="fullScreen.sheet"), timeout=5, what=f"the full-screen {what}")
    except AutomationError:
        # The click can land while web views above still change height and move the button: look again and click
        # once more where it is now.
        bring_into_view(s, marker, index)
        s.ui.click(id=marker, index=index)
        s.ui.wait(lambda u: u.find(id="fullScreen.sheet"), timeout=8, what=f"the full-screen {what}")
    time.sleep(2.5)  # web views load
    path = ARTIFACTS / f"render-full-{what}.png"
    s.ui.snapshot(path, sheet=True)
    from PIL import Image
    w, h = Image.open(path).size
    share = ink_share(path, (0, int(h * 0.07), w, h))  # below the title bar
    s.ui.click(id="fullScreen.close")
    s.ui.wait(lambda u: not u.find(id="fullScreen.sheet"), timeout=5, what=f"the full-screen {what} to close")
    check(share > 0.0003, f"the full-screen {what} looks empty ({share:.4f}); see {path}")
    return path


def open_new_document(s, prompt, kind):
    """Asks the model for a document or deck in a new chat and opens it in the panel; returns it and its version count."""
    s.new_chat()
    s.send(prompt)
    c = s.wait_reply_done(0, timeout=300)
    s.remember_chat()
    docs = [d for d in c["documents"] if d["kind"] == kind]
    check(docs, f"the model made no {kind}")
    doc = docs[-1]
    s.ui.call("openDocument", id=doc["id"])
    s.ui.wait(lambda u: u.state()["panel"]["documentId"] == doc["id"], what=f"the {kind} in the panel")
    return doc, len(doc["versions"])


def edit_in_place(s, target, field, text):
    """Clicks a text on the slides or page (there's no Edit button), types over it and presses Return."""
    s.ui.wait_for(id=target, timeout=10)
    s.ui.click(id=target)
    s.ui.wait_for(id=field)
    # The field takes the focus a moment after it opens (the empty chat bar has it until then).
    s.ui.wait(lambda u: (u.state().get("textSelection") or {}).get("text"), what="the field to take the focus")
    s.ui.select_all()
    s.ui.type(text)
    s.ui.key("return")


def wait_autosaved(s, doc_id, before):
    """Waits for the edit to save itself (about 2 s after the last change) as one new version of the person's."""
    def saved(u):
        d = next(d for d in u.chat()["documents"] if d["id"] == doc_id)
        return len(d["versions"]) == before + 1 and d["versions"][-1]
    latest = s.ui.wait(saved, timeout=15, what="the edit to save itself as a new version")
    check(latest["byPerson"], "the new version should be the person's")
    time.sleep(3)  # no second version for the same burst
    d = next(d for d in s.ui.chat()["documents"] if d["id"] == doc_id)
    check(len(d["versions"]) == before + 1, f"one edit made {len(d['versions']) - before} versions")
    return latest


def test_deck_edit_title_and_save(s):
    """An HTML deck is always editable: change a slide's speaker notes under it, click away, and it saves itself as a new
    version. (Typing on the slide itself is a WebKit page the hook's clicks don't open; HTMLDeckRenderTests covers it.)"""
    deck, before = open_new_document(
        s, "UITest deck. With the linda_documents tool, make a 2-slide deck titled Wheels, theme midnight, with a short "
           "speaker note on each slide. Reply with one short line.", "slides")
    content = deck["versions"][-1]["content"]
    check('<section class="slide' in content, f"the deck isn't HTML: {content[:200]!r}")
    check(not s.ui.find(id="document.edit"), "the panel still has an Edit button")
    s.ui.wait_for(id="slide.0.canvas", timeout=20)
    s.ui.wait_for(id="slide.0.notes", timeout=10)
    s.ui.click(id="slide.0.notes")
    s.ui.wait(lambda u: (u.state().get("textSelection") or {}).get("text") is not None, what="the notes field's focus")
    s.ui.select_all()
    s.ui.type("UITest notes")
    s.ui.key("return", modifiers=["cmd"])  # Return alone starts a new line of notes
    s.ui.click(id="chat.field")  # the notes are kept, and saved, once their field lets go of the focus
    latest = wait_autosaved(s, deck["id"], before)
    check("UITest notes" in latest["content"] and '<section class="slide' in latest["content"],
          f"the notes weren't written: {latest['content'][:300]!r}")
    check(s.ui.find(id="slide.0.canvas"), "the deck should stay editable after saving")
    check(not s.ui.find(id="document.save") and not s.ui.find(id="document.cancel"), "Done or Cancel showed")
    s.ui.snapshot(ARTIFACTS / "deck-edited.png")


def test_document_edit_paragraph(s):
    """A document is always editable: click a paragraph on the page, type, Return, and it saves itself."""
    doc, before = open_new_document(
        s, "UITest document. With the linda_documents tool, make a document titled Notes with a heading and one "
           "short paragraph, no front matter. Reply with one short line.", "document")
    texts = s.ui.wait(lambda u: [e for e in u.find(prefix="document.text.block") if e["id"] != "document.text.block0"],
                      timeout=10, what="the paragraph on the page")
    edit_in_place(s, texts[0]["id"], "document.field", "UITest paragraph")
    s.ui.wait(lambda u: not u.find(id="document.field"), what="the field to close")
    latest = wait_autosaved(s, doc["id"], before)
    check("UITest paragraph" in latest["content"], f"the paragraph wasn't written: {latest['content'][:200]!r}")
    s.ui.snapshot(ARTIFACTS / "document-edited.png")


def test_document_comment(s):
    """A comment floats beside its passage: select text in a paragraph's field, click the comment button in the
    margin, type and Return; the thread is stored with the selected text, its marker opens its card, Resolve
    resolves it (its marker stays) and Reopen opens it again."""
    doc, _ = open_new_document(
        s, "UITest document. With the linda_documents tool, make a document titled Notes with a heading and two "
           "short paragraphs, no front matter. Reply with one short line.", "document")
    texts = s.ui.wait(lambda u: [e for e in u.find(prefix="document.text.block") if e["id"] != "document.text.block0"],
                      timeout=10, what="the paragraph on the page")
    s.ui.click(id=texts[0]["id"])
    s.ui.wait_for(id="document.field")
    s.ui.wait(lambda u: (u.state().get("textSelection") or {}).get("text"), what="the field to take the focus")
    s.ui.select_all()
    s.ui.wait_for(id="document.comment.selection", timeout=5)
    time.sleep(0.6)  # the button fades in
    s.ui.click(id="document.comment.selection")
    try:
        s.ui.wait_for(id="document.comment.field", timeout=4)
    except AutomationError:
        s.ui.click(id="document.comment.selection")
        s.ui.wait_for(id="document.comment.field")
    s.ui.wait(lambda u: (u.state().get("textSelection") or {}).get("text") is not None, what="the comment field's focus")
    time.sleep(0.5)
    s.ui.type("UITest comment")
    s.ui.key("return")
    threads = s.ui.wait(lambda u: [t for t in u.chat().get("comments", []) if t["documentId"] == doc["id"]],
                        timeout=10, what="the comment to be kept")
    check(len(threads) == 1 and threads[0]["comments"][0]["text"].endswith("UITest comment"), f"unexpected threads {threads}")
    check(not threads[0]["block"] and len(threads[0]["quote"]) > 10, f"not anchored to the selection: {threads[0]}")
    s.ui.wait_for(id="document.comment.marker")
    s.ui.snapshot(ARTIFACTS / "document-comment.png")
    s.ui.click(id="document.comment.marker")
    s.ui.wait_for(id="document.comment.card")
    s.ui.click(id="document.comment.resolve")
    def thread():
        return next(t for t in s.ui.chat()["comments"] if t["id"] == threads[0]["id"])
    s.ui.wait(lambda u: thread()["resolved"], what="the thread to be resolved")
    # A resolved thread keeps its marker (a check), and its card offers Reopen.
    s.ui.wait(lambda u: not u.find(id="document.comment.card"), what="the card to close")
    s.ui.click(id="document.comment.marker")
    s.ui.wait_for(id="document.comment.reopen")
    s.ui.snapshot(ARTIFACTS / "document-comment-resolved.png")
    s.ui.click(id="document.comment.reopen")
    s.ui.wait(lambda u: not thread()["resolved"], what="the thread to be reopened")


def test_rendering_markdown(s):
    """Markdown renders (not as source), and its code opens full screen."""
    s.new_chat()
    row = render_reply(s, "markdown", RENDER_MARKDOWN)
    time.sleep(1)
    s.ui.wheel(-4000, id=row)  # the reply's top in view
    time.sleep(0.5)
    s.ui.snapshot(ARTIFACTS / "render-markdown.png")
    codes = s.ui.find(id="code.copy", within=row)
    check(len(codes) == 2, f"expected the code in the list and the swift block, found {len(codes)} code blocks")
    open_full_screen(s, "code.fullScreen", -1, "code")


def test_rendering_visuals(s):
    """Math, a diagram and an image render, and each opens full screen."""
    s.new_chat()
    row = render_reply(s, "visuals", RENDER_VISUALS)
    try:
        s.ui.wait(lambda u: [f for f in u.find(id="markdown.image", within=row) if f["frame"][3] > 100],
                  timeout=15, what="the image to load")
    except AutomationError:
        raise Failed(f"the image didn't load: {s.ui.find(id='markdown.image', within=row)}")
    time.sleep(3)  # KaTeX and mermaid
    s.ui.snapshot(ARTIFACTS / "render-visuals.png")
    opens = s.ui.find(id="fullScreen.open", within=row)
    check(len(opens) == 3, f"expected full-screen buttons on the math block, the diagram and the image, found {len(opens)}")
    for i, what in enumerate(["math", "diagram", "image"]):
        open_full_screen(s, "fullScreen.open", i - 3, what)


def test_rendering_html(s):
    """An HTML block previews as a page in the side panel."""
    s.new_chat()
    row = render_reply(s, "html", RENDER_HTML)
    s.ui.click(id="code.preview", index=-1)
    s.ui.wait(lambda u: u.find(id="artifact.panel"), timeout=5, what="the HTML preview panel")
    time.sleep(2.5)
    path = ARTIFACTS / "render-html-preview.png"
    s.ui.snapshot(path)
    from PIL import Image
    x, y, w, h = s.ui.find(id="artifact.panel")[0]["frame"]
    img = Image.open(path)
    scale = img.width / (x + w)  # the panel is at the window's right edge
    # The page's white canvas with its heading and paragraph: what isn't white there is the page's text.
    box = (int((x + 20) * scale), int(img.height * 0.08), img.width - 20, img.height - 20)
    region = img.convert("RGB").crop(box)
    pixels = list(region.resize((max(1, region.width // 4), max(1, region.height // 4))).getdata())
    white = sum(1 for p in pixels if min(p) > 235) / max(1, len(pixels))
    share = ink_share(path, box)
    s.ui.click(id="panel.close")
    s.ui.wait(lambda u: not u.find(id="artifact.panel"), timeout=5, what="the preview panel to close")
    check(white > 0.5, f"the HTML preview isn't on a white page ({white:.2f} white); see {path}")
    check(share > 0.002, f"the HTML preview looks empty ({share:.4f}); see {path}")


LONG_TOPICS = [
    ("A", ["lighthouses", "tides", "bees"], ["kinds of trees", "programming languages", "cities in Europe"]),
    ("B", ["volcanoes", "the printing press", "coral reefs"], ["birds", "board games", "rivers"]),
    ("C", ["glaciers", "the history of maps", "honeybees' dances"], ["fruits", "musical instruments", "mountains"]),
]


def long_prompts(letter, essays, lists):
    return [
        f"UITest long {letter}. Reply with one short line.",
        f"Write about 400 words about {essays[0]}.",
        f"List 30 {lists[0]}, one per line, numbered.",
        "One line: what is 2 + 2?",
        f"Write about 400 words about {essays[1]}.",
        f"List 30 {lists[1]}, one per line, numbered.",
        "One short line: say ok.",
        f"Write about 300 words about {essays[2]}.",
        f"List 25 {lists[2]}, one per line.",
        "One short line: name a colour.",
        "Summarize this conversation in 5 bullet points.",
    ]


class LongCheck:
    """Looks at what the window shows of the conversation: message rows laid out in the visible part of the
    transcript, and pixels other than the background in the snapshot."""

    def __init__(self, s, name):
        self.s, self.ui, self.name = s, s.ui, name
        self.problems = []
        self.shots = 0
        self.checks = 0

    def rows(self, t):
        return [r for r in t["rows"] if r["id"].startswith(("message.user.", "message.assistant."))]

    def ink(self):
        """The share of the transcript area's pixels that aren't the background, and the snapshot's path."""
        from PIL import Image
        self.shots += 1
        path = ARTIFACTS / f"long-{self.name}-{self.shots:03d}.png"
        self.ui.snapshot(path)
        t = self.ui.transcript()
        img = Image.open(path).convert("RGB")
        scale = img.width / max(1, t["frame"][2] + t["frame"][0])
        bar = self.ui.find(id="chat.field")
        x, y, w, h = t["frame"]
        bottom = (bar[0]["frame"][1] - 20) if bar else y + h - 120
        box = [int(v * scale) for v in (x + 20, y + 60, x + w - 20, bottom)]
        region = img.crop(box).resize((max(1, (box[2] - box[0]) // 4), max(1, (box[3] - box[1]) // 4)))
        pixels = list(region.getdata())
        bg = max(set(pixels[:: max(1, len(pixels) // 2000)]), key=pixels.count)
        ink = sum(1 for p in pixels if sum(abs(a - b) for a, b in zip(p, bg)) > 60)
        return ink / max(1, len(pixels)), path

    def look(self, when):
        """Checks the window shows the conversation now; notes a problem with its snapshot if not."""
        self.checks += 1
        t = self.ui.transcript()
        visible = [r for r in self.rows(t) if r["visible"]]
        share, path = self.ink()
        if not visible or share < 0.002:
            self.problems.append(f"{when}: {len(visible)} visible rows, ink {share:.4f}, offset {t['offset']} "
                                 f"of {t['contentHeight']} ({path})")
        elif self.shots % 5:
            path.unlink(missing_ok=True)  # keep a sample of good frames, and every bad one
        return visible

    def wheel_to(self, edge):
        """Scrolls with the wheel, as a person does, until the conversation stops moving at its top or bottom
        (moving the scroll view's clip view directly is undone by SwiftUI's scroll position)."""
        last, still = None, 0
        for _ in range(80):
            self.ui.wheel(-1500 if edge == "top" else 1500)
            time.sleep(0.2)
            offset = self.ui.transcript()["offset"]
            still = still + 1 if offset == last else 0
            last = offset
            if still >= 2:
                break
        time.sleep(0.4)

    def scroll_through(self, when):
        """Scrolls from the top to the bottom a screen at a time; every message on the path must show on the way."""
        want = [m["id"] for m in self.s.messages()]
        seen = set()
        self.wheel_to("top")
        self.look(f"{when}, at the top")
        last, still = None, 0
        for step in range(300):
            t = self.ui.transcript()
            for r in self.rows(t):
                if r["visible"]:
                    seen.add(r["id"].split(".", 2)[2])
            if step % 10 == 9:
                self.look(f"{when}, scrolling down, step {step}")
            still = still + 1 if t["offset"] == last else 0
            last = t["offset"]
            if still >= 2:
                break
            self.ui.wheel(int(t["visibleHeight"] * 0.6))
            time.sleep(0.3)
        self.look(f"{when}, back at the bottom")
        missing = [m for m in want if m not in seen]
        if missing:
            self.problems.append(f"{when}: scrolling through showed {len(want) - len(missing)} of {len(want)} messages, "
                                 f"never saw {missing}")
        return len(seen & set(want)), len(want)


def long_thread(s, letter, essays, lists):
    name = f"{letter}"
    c = LongCheck(s, name)
    s.new_chat()
    prompts = long_prompts(letter, essays, lists)
    for turn, prompt in enumerate(prompts, 1):
        count = len(s.messages())
        s.send(prompt)
        s.ui.wait(lambda u: len(u.chat()["messages"]) >= count + 2 or u.chat()["isStreaming"], timeout=30,
                  what=f"turn {turn} to start")
        if turn == 1:
            s.ui.wait(lambda u: u.chat().get("chatId"), timeout=20, what="the chat's id")
            cid = s.remember_chat()
        long_reply = prompt.startswith(("Write", "List"))
        polls, scrolled = 0, False
        deadline = time.time() + REPLY_TIMEOUT * 2
        while time.time() < deadline:
            st = s.chat()
            m = st["messages"]
            if not st["isStreaming"] and len(m) >= count + 2 and m[-1]["role"] == "assistant" and m[-1]["done"]:
                break
            polls += 1
            # Long replies only: one look while it streams, then up to the top and back down mid-stream.
            if long_reply and polls == 2:
                c.look(f"turn {turn} streaming")
            if long_reply and polls == 3 and not scrolled:
                scrolled = True
                c.wheel_to("top")
                c.look(f"turn {turn} streaming, scrolled to the top")
                c.wheel_to("bottom")
                c.look(f"turn {turn} streaming, back at the bottom")
            time.sleep(1.0)
        s.wait_reply_done(count + 1)
        if turn in (3, 6, 9, len(prompts)):
            time.sleep(0.5)
            c.look(f"after turn {turn}")
            c.wheel_to("top")
            c.look(f"after turn {turn}, scrolled to the top")
            c.wheel_to("bottom")
            c.look(f"after turn {turn}, back at the bottom")
    path = len(s.messages())
    if path != 2 * len(prompts):
        c.problems.append(f"the chat holds {path} messages on its path, expected {2 * len(prompts)}")
    seen, total = c.scroll_through("after the last turn")
    s.ui.call("renameChat", id=cid, title=f"UITest long {letter}")
    # Reopen from the sidebar.
    s.new_chat()
    time.sleep(1)
    s.ui.wait(lambda u: u.find(id=f"sidebar.chat.{cid}"), timeout=15, what="the chat in the sidebar")
    s.ui.click(id=f"sidebar.chat.{cid}")
    s.ui.wait(lambda u: u.state()["selection"] == "chat:" + cid and len(u.chat()["messages"]) == path,
              timeout=20, what="the chat to reopen with all its messages")
    time.sleep(1)
    c.look("reopened from the sidebar")
    seen2, total2 = c.scroll_through("reopened")
    print(f"      chat {letter}: {len(prompts)} turns, {c.checks} looks, scrolled through {seen}/{total}, "
          f"reopened {seen2}/{total2}, {len(c.problems)} problems", flush=True)
    return c.problems


def test_long_threads(s):
    """Three chats of 11 turns, several replies long, scrolled to the top and back while streaming and after;
    the window must show the conversation every time, every message must show when scrolled through, and
    each chat must show in full when reopened from the sidebar."""
    problems = []
    for letter, essays, lists in LONG_TOPICS:
        found = long_thread(s, letter, essays, lists)
        problems += [f"chat {letter}: {p}" for p in found]
    check(not problems, "\n      ".join(problems[:40]))


# UI tests by area, with the same group names as Tools/test-groups.sh (which runs them with --group).
UI_GROUPS = {
    # One feature each, a handful of tests at most. Tools/test-groups.sh adds "smoke" to any UI run.
    "smoke": ["test_new_chat_send_reply"],
    "automations": ["test_automations_list_detail_and_run", "test_automations_create_and_edit"],
    "chat-turns": ["test_title_stays_after_second_turn", "test_fork_and_delete_message",
                   "test_sub_agent_thread_opens_from_the_toolbar", "test_split_view_opens_a_second_chat_beside",
                   "test_split_view_from_the_toolbar_takes_a_dropped_chat", "test_split_view_on_new_chat_opens_two_new_chats"],
    "composer": ["test_followup_typed_right_after_return_is_kept", "test_send_while_streaming_queues",
                 "test_chat_bar_mic_and_voice_mode", "test_tools_menu_shows_plugin_icons",
                 "test_image_generation_from_plus_menu"],
    "multi-model": ["test_two_models_answer_side_by_side"],
    "stop": ["test_stop_keeps_partial_reply", "test_continue_response", "test_send_now_stops_the_reply_and_sends"],
    "regenerate": ["test_retry_menu_options", "test_regenerate_variants_and_version_arrows"],
    "edit": ["test_edit_question_save_only", "test_edit_reply_save"],
    "ratings": ["test_thumbs_up_toggles", "test_rating_form"],
    "ask-user": ["test_ask_user_waits_and_versions_stay_reachable"],
    "rendering-markdown": ["test_rendering_markdown"],
    "rendering-visuals": ["test_rendering_visuals", "test_rendering_html"],
    "library": ["test_library_row_opens_the_library"],
    "sidebar-search": ["test_sidebar_search_field", "test_folder_chats_in_recents_and_search"],
    "sidebar-rows": ["test_sidebar_folders_chats_dates", "test_sidebar_unread_dot_on_the_right",
                     "test_sidebar_rows_stay_apart_while_chats_change",
                     "test_sidebar_rows_stay_apart_while_sections_fold", "test_pin_and_unpin"],
    "folders": ["test_folders_create_move_rename_delete", "test_folder_chats_in_recents_and_search",
                "test_read_only_shared_folder_menu"],
    "settings": ["test_settings_has_the_plugins_panes"],
    "documents": ["test_deck_edit_title_and_save", "test_document_edit_paragraph"],
    "comments": ["test_document_comment"],
    "long": ["test_long_threads"],  # opt-in: only by naming the group (or --long)
}

TESTS = [
    test_new_chat_send_reply,
    test_title_stays_after_second_turn,
    test_sub_agent_thread_opens_from_the_toolbar,
    test_split_view_opens_a_second_chat_beside,
    test_split_view_from_the_toolbar_takes_a_dropped_chat,
    test_split_view_on_new_chat_opens_two_new_chats,
    test_followup_typed_right_after_return_is_kept,
    test_send_while_streaming_queues,
    test_chat_bar_mic_and_voice_mode,
    test_two_models_answer_side_by_side,
    test_send_now_stops_the_reply_and_sends,
    test_tools_menu_shows_plugin_icons,
    test_image_generation_from_plus_menu,
    test_automations_list_detail_and_run,
    test_automations_create_and_edit,
    test_retry_menu_options,
    test_thumbs_up_toggles,
    test_rating_form,
    test_continue_response,
    test_edit_question_save_only,
    test_edit_reply_save,
    test_library_row_opens_the_library,
    test_sidebar_folders_chats_dates,
    test_sidebar_unread_dot_on_the_right,
    test_sidebar_rows_stay_apart_while_chats_change,
    test_sidebar_rows_stay_apart_while_sections_fold,
    test_sidebar_search_field,
    test_settings_has_the_plugins_panes,
    test_folder_chats_in_recents_and_search,
    test_folders_create_move_rename_delete,
    test_read_only_shared_folder_menu,
    test_rendering_markdown,
    test_rendering_visuals,
    test_rendering_html,
    test_pin_and_unpin,
    test_regenerate_variants_and_version_arrows,
    test_ask_user_waits_and_versions_stay_reachable,
    test_stop_keeps_partial_reply,
    test_fork_and_delete_message,
    test_deck_edit_title_and_save,
    test_document_edit_paragraph,
    test_document_comment,
]


def build_debug_app():
    """Builds this checkout's Debug app into build/dd, so the tests run what the source says; stops on a failure."""
    started = time.time()
    r = subprocess.run(["xcodebuild", "-scheme", "Linda", "-destination", "platform=macOS", "-derivedDataPath",
                        str(ROOT / "build/dd"), "build"], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0 or "BUILD SUCCEEDED" not in r.stdout:
        errors = [l for l in r.stdout.splitlines() if "error:" in l][:20]
        print("BUILD FAILED: the Debug app didn't build, so no test ran.\n" + "\n".join(errors or r.stdout.splitlines()[-20:]))
        sys.exit(2)
    print(f"Built build/dd in {time.time() - started:.0f}s", flush=True)


def check_build_under_test(ui):
    """Prints which build is under test (HEAD, uncommitted changes, when its binary was built, its pid), and
    stops when a source file is newer than the binary: the run would test an old version."""
    head = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    dirty = subprocess.run(["git", "status", "--porcelain", "--", "Linda"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    build = ui.state().get("build") or {}
    built = build.get("builtAt", 0)
    when = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(built)) if built else "unknown"
    print(f"Testing HEAD {head}{' + uncommitted changes in Linda/' if dirty else ''}; binary built {when}; "
          f"pid {build.get('pid')}; {build.get('executable')}", flush=True)
    exe = Path(build.get("executable") or "")
    expected = (ROOT / "build/dd/Build/Products/Debug/Linda.app/Contents/MacOS").resolve()
    if exe.parent.resolve() != expected:
        raise SystemExit(f"Linda under test isn't this checkout's Debug build: {exe}")
    newest = max((p.stat().st_mtime, p) for p in (ROOT / "Linda").rglob("*.swift"))
    if newest[0] > built + 1:
        raise SystemExit(f"The binary is older than {newest[1].relative_to(ROOT)}: build/dd is out of date, not testing it")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("-k", help="run tests whose name contains this (several, comma-separated)")
    parser.add_argument("--keep", action="store_true", help="don't delete the chats the tests made")
    parser.add_argument("--long", action="store_true", help="also run the long-thread test (about half an hour)")
    parser.add_argument("--group", help="run the tests of these groups (comma-separated; see UI_GROUPS)")
    parser.add_argument("--list", action="store_true", help="list the groups and their tests")
    parser.add_argument("--no-build", action="store_true", help="skip building (the caller just built build/dd)")
    args = parser.parse_args()
    if args.list:
        for name, names in UI_GROUPS.items():
            print(f"{name}: {' '.join(names) or '-'}")
        return
    everything = TESTS + [test_long_threads]
    tests = everything if args.long or (args.group and "long" in args.group.split(",")) else TESTS
    if args.group:
        wanted = {n for g in args.group.split(",") for n in UI_GROUPS.get(g.strip(), [])}
        tests = [t for t in everything if t.__name__ in wanted]
        if not tests:
            print(f"No UI tests for {args.group}.")
            return
    tests = [t for t in tests if not args.k or any(k in t.__name__ for k in args.k.split(","))]
    ARTIFACTS.mkdir(parents=True, exist_ok=True)
    if not args.no_build:
        build_debug_app()
    # LINDA_HOVER shows the hover-only rows (a question's Copy/Edit/More): the hook's pointer moves don't hover.
    ui = Linda.launch(env={"LINDA_HOVER": "1"})
    s = Session(ui)
    results = []
    run_start = int(time.time()) - 5
    try:
        ui.wait(lambda u: u.state()["phase"] == "signedIn", timeout=30, what="Linda to sign in")
        check_build_under_test(ui)
        ui.call("expandSidebarSections")  # a section folded in an earlier session would hide what the tests look for
        run_start = int(time.time()) - 5
        for test in tests:
            start = time.time()
            made = len(s.created)
            left = []
            try:
                # Nothing from an earlier test (a sheet, alert, popover, palette or menu) may block this one.
                ui.call("dismissAll")
                still = ui.call("modals")["open"]
                if still:
                    raise Failed(f"couldn't close what an earlier test left open: {', '.join(still)}")
                test(s)
                results.append((test.__name__, "PASS", ""))
            except Exception as e:  # noqa: BLE001
                detail = f"{type(e).__name__}: {e}"
                if not isinstance(e, (Failed, AutomationError)):
                    detail += "\n" + traceback.format_exc()
                results.append((test.__name__, "FAIL", detail))
                try:
                    ui.snapshot(ARTIFACTS / f"{test.__name__}.png")
                except Exception:  # noqa: BLE001
                    pass
                s.remember_chat()
            finally:
                try:
                    left = ui.call("dismissAll").get("closed", [])
                except AutomationError:
                    left = ["(Linda didn't answer)"]
                # The test's own chats go as soon as it ends (the shared chat stays for the tests after it).
                if not args.keep:
                    for cid in s.created[made:]:
                        if cid != s.chat_id:
                            try:
                                ui.delete_chat(cid)
                            except AutomationError:
                                pass
                    s.created[made:] = [c for c in s.created[made:] if c == s.chat_id]
            print(f"{results[-1][1]}  {test.__name__}  ({time.time() - start:.0f}s)" +
                  (f"  [left open: {', '.join(left)}]" if left else "") +
                  (f"\n      {results[-1][2]}" if results[-1][2] else ""), flush=True)
    finally:
        if not args.keep:
            for fid in s.folders:
                try:
                    ui.delete_folder(fid)
                except AutomationError:
                    pass
            for cid in s.created:
                try:
                    ui.delete_chat(cid)
                except AutomationError:
                    pass
            time.sleep(2)
            # A sweep for chats the run made but didn't record (a follow-up sent by a stray click, a fork):
            # generated titles drop the "UITest" prefix, so it goes by each chat's first question.
            try:
                for c in ui.test_chats(prefix="UITest", since=run_start):
                    print(f"      sweeping a test chat left behind: {c['title']!r}")
                    ui.delete_chat(c["id"])
                time.sleep(2)
            except AutomationError as e:
                print(f"      the sweep for test chats failed: {e}")
        ui.quit()
    failed = [r for r in results if r[1] == "FAIL"]
    print(f"\n{len(results) - len(failed)} passed, {len(failed)} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
