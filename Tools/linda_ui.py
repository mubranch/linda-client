#!/usr/bin/env python3
"""Drives a Debug build of Linda on the Mac through its automation hook (Linda/App/Automation.swift).

Linda, launched with `-LindaAutomation <port>`, long-polls a small broker on 127.0.0.1:<port> for commands.
This file is that broker and its client. Only Debug builds have the hook.

As a module:
    from linda_ui import Linda
    ui = Linda.launch()            # starts a broker in this process and a new Linda instance
    ui.press(id="chat.send"); ui.chat()["messages"]; ui.quit()

As a command (a broker runs in the background between calls):
    Tools/linda_ui.py launch               # build/dd's Debug Linda (LINDA_APP=... for another)
    Tools/linda_ui.py state | tree | find id=chat.field | press label=Send | click contains=Retry
    Tools/linda_ui.py type One line. ; Tools/linda_ui.py key return ; Tools/linda_ui.py key n cmd
    Tools/linda_ui.py quit
"""
import json
import os
import queue
import subprocess
import sys
import threading
import time
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_APP = ROOT / "build/dd/Build/Products/Debug/Linda.app"
DEFAULT_PORT = int(os.environ.get("LINDA_AUTOMATION_PORT", "47811"))


class AutomationError(Exception):
    pass


# MARK: Broker

class Broker:
    """Holds commands for Linda's long poll (/next) and hands its answers (/result) back to callers.
    Clients in other processes post to /call, which waits for the answer."""

    def __init__(self, port=DEFAULT_PORT):
        self.commands = queue.Queue()
        self.waiting = {}
        self.lock = threading.Lock()
        self.app_pid = None
        self.last_poll = 0.0
        broker = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def _send(self, code, body=None):
                data = json.dumps(body).encode() if body is not None else b""
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                if self.path == "/next":
                    pid = self.headers.get("X-Linda-Pid")
                    if pid:
                        broker.app_pid = int(pid)
                    broker.last_poll = time.time()
                    try:
                        cmd = broker.commands.get(timeout=20)
                    except queue.Empty:
                        return self._send(204)
                    return self._send(200, cmd)
                if self.path == "/status":
                    return self._send(200, {"app_pid": broker.app_pid, "last_poll": broker.last_poll,
                                            "connected": time.time() - broker.last_poll < 30})
                self._send(404)

            def do_POST(self):
                length = int(self.headers.get("Content-Length", 0))
                body = json.loads(self.rfile.read(length) or b"{}")
                if self.path == "/result":
                    with broker.lock:
                        slot = broker.waiting.get(body.get("_rid"))
                    if slot:
                        slot.put(body)
                    return self._send(200, {})
                if self.path == "/call":
                    timeout = body.pop("_timeout", 15)
                    return self._send(200, broker.call(body, timeout))
                if self.path == "/shutdown":
                    self._send(200, {})
                    threading.Thread(target=broker.server.shutdown, daemon=True).start()
                    return
                self._send(404)

        self.server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        self.server.daemon_threads = True
        self.port = self.server.server_address[1]

    def serve_in_background(self):
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return self

    def call(self, cmd, timeout=15):
        cmd = dict(cmd)
        cmd["_rid"] = uuid.uuid4().hex
        slot = queue.Queue()
        with self.lock:
            self.waiting[cmd["_rid"]] = slot
        self.commands.put(cmd)
        try:
            return slot.get(timeout=timeout)
        except queue.Empty:
            return {"ok": False, "error": f"no answer to {cmd['cmd']} in {timeout}s"}
        finally:
            with self.lock:
                self.waiting.pop(cmd["_rid"], None)


# MARK: Client

class Linda:
    def __init__(self, broker=None, port=DEFAULT_PORT, app_path=DEFAULT_APP):
        self.broker = broker
        self.port = broker.port if broker else port
        self.app_path = Path(app_path)
        self.pid = None

    @classmethod
    def launch(cls, app_path=DEFAULT_APP, port=0, timeout=60, env=None):
        """Starts a broker in this process and a new instance of the Debug build that polls it."""
        broker = Broker(port).serve_in_background()
        ui = cls(broker=broker, app_path=app_path)
        ui.pid = _open_app(app_path, broker.port, env)
        ui.wait(lambda u: u.call("ping", timeout=5), timeout=timeout, what="Linda to connect")
        return ui

    def quit(self):
        pid = self.pid or (self.broker.app_pid if self.broker else None)
        if pid:
            try:
                os.kill(pid, 15)
            except ProcessLookupError:
                pass
        self.pid = None

    def call(self, cmd, timeout=15, **args):
        payload = {"cmd": cmd, **args}
        if self.broker:
            data = self.broker.call(payload, timeout)
        else:
            payload["_timeout"] = timeout
            req = urllib.request.Request(f"http://127.0.0.1:{self.port}/call", data=json.dumps(payload).encode(),
                                         headers={"Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req, timeout=timeout + 5) as r:
                    data = json.loads(r.read())
            except OSError as e:
                raise AutomationError(f"No broker on port {self.port} ({e}); run `linda_ui.py launch` first")
        if not data.pop("ok", False):
            raise AutomationError(data.get("error", "failed"))
        data.pop("_rid", None)
        return data

    # Commands

    def activate(self): return self.call("activate")
    def state(self): return self.call("state")
    def chat(self): return self.state().get("chat") or {}
    def tree(self, all=False, depth=60): return self.call("tree", all=all, depth=depth)
    def find(self, **q): return self.call("find", **q)["elements"]
    def press(self, **q): return self.call("press", **q)
    def click(self, **q): return self.call("click", **q)
    def focus(self, **q): return self.call("focus", **q)
    def type(self, text): return self.call("type", text=text)
    def key(self, key, modifiers=(), repeat=1): return self.call("key", key=key, modifiers=list(modifiers), repeat=repeat)
    def select_all(self): return self.call("selectAll")
    def replace_text(self, text): return self.call("replaceText", text=text)
    def menu(self, *path): return self.call("menu", path=list(path))
    def transcript(self): return self.call("transcript")
    def scroll(self, to=None, dy=None):
        return self.call("scroll", **({"to": to} if to else {}), **({"dy": dy} if dy is not None else {}))
    def wheel(self, dy, **q): return self.call("wheel", dy=dy, **q)
    def open_menu(self): return self.call("openMenu")["menu"]
    def pick_menu(self, *path): return self.call("pickMenu", path=list(path))
    def snapshot(self, path, window=None, sheet=False):
        """Saves a PNG of the main window (its sheet with `sheet`, or another window by class name) to `path`."""
        import base64
        args = {"window": window} if window else {}
        if sheet: args["sheet"] = True
        if os.environ.get("LINDA_SNAP_REAL"): args["real"] = True
        Path(path).write_bytes(base64.b64decode(self.call("snapshot", **args)["png"]))
        return path

    def new_chat(self): return self.call("newChat")
    def select_chat(self, chat_id): return self.call("selectChat", id=chat_id)
    def delete_chat(self, chat_id): return self.call("deleteChat", id=chat_id)
    def test_chats(self, prefix="UITest", since=0, timeout=120):
        """Chats created since `since` whose first question starts with `prefix`, wherever they are."""
        self.call("testChats", prefix=prefix, since=since)
        def done(u):
            r = u.call("testChats", prefix=prefix, poll=True)
            return r if "chats" in r else None
        return self.wait(done, timeout=timeout, interval=1, what="the test chat search")["chats"]
    def create_chat(self, question, title=None, timeout=30, reply=None):
        """Saves a chat with one question and no reply, or a made-up `reply` (no model call); returns its id."""
        extra = {"reply": reply} if reply is not None else {}
        self.call("createChat", question=question, title=title or question, **extra)
        def done(u):
            r = u.call("createChat", poll=True)
            return r if "id" in r else None
        chat_id = self.wait(done, timeout=timeout, interval=0.3, what="the chat to be saved")["id"]
        if not chat_id: raise AutomationError("the chat wasn't saved")
        return chat_id
    def rename_chat(self, chat_id, title): return self.call("renameChat", id=chat_id, title=title)
    def delete_folder(self, folder_id): return self.call("deleteFolder", id=folder_id)
    def expand_folder(self, folder_id, expanded=True): return self.call("expandFolder", id=folder_id, expanded=expanded)

    def exists(self, **q):
        try:
            return len(self.find(**q)) > 0
        except AutomationError:
            return False

    def wait(self, predicate, timeout=30, interval=0.2, what="condition"):
        """Polls `predicate(ui)` until it returns something truthy, and returns that."""
        start = time.time()
        deadline = start + timeout
        error = None
        next_look = start + 10
        blocked = 0
        while time.time() < deadline:
            try:
                value = predicate(self)
                if value:
                    return value
            except (AutomationError, KeyError, IndexError, TypeError) as e:
                error = e
            # A wait that runs long while a sheet, alert, popover or palette is open is blocked by it, not slow:
            # say what is open rather than waiting out the timeout.
            if time.time() >= next_look:
                next_look = time.time() + 3
                try:
                    open_now = self.call("modals", timeout=5)["open"]
                except AutomationError as e:
                    raise AutomationError(f"Linda stopped answering while waiting for {what}: {e}")
                blocked = blocked + 1 if open_now else 0
                if blocked >= 2:
                    raise AutomationError(f"Blocked waiting for {what}: open {', '.join(open_now)}")
            time.sleep(interval)
        raise AutomationError(f"Timed out after {timeout}s waiting for {what}" + (f" (last error: {error})" if error else ""))

    def wait_for(self, timeout=15, **q):
        return self.wait(lambda ui: ui.find(**q), timeout=timeout, what=f"element {q}")


def _branch():
    try:
        name = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--abbrev-ref", "HEAD"],
                              capture_output=True, text=True).stdout.strip()
    except OSError:
        name = ""
    return name.removeprefix("claude/") or "linda"


def _open_app(app_path, port, env=None):
    # Only this checkout's own Debug build: another checkout's Linda may be under test at the same time.
    app_path = Path(app_path).resolve()
    if app_path != DEFAULT_APP.resolve():
        raise AutomationError(f"not this checkout's Debug build: {app_path} (expected {DEFAULT_APP})")
    before = _pids(app_path)
    args = ["open", "-n", "-g", str(app_path)]
    for k, v in (env or {}).items():
        args += ["--env", f"{k}={v}"]
    # The branch shows in the window's title, to tell this run's window from another checkout's.
    # A saved state of "no windows" would launch Linda without one, and the hook starts with the main window.
    args += ["--args", "-LindaAutomation", str(port), "-LindaBranch", _branch(), "-ApplePersistenceIgnoreState", "YES"]
    subprocess.run(args, check=True)
    for _ in range(100):
        new = _pids(app_path) - before
        if new:
            return max(new)
        time.sleep(0.1)
    return None


def _pids(app_path):
    exe = str(Path(app_path) / "Contents/MacOS/")
    out = subprocess.run(["pgrep", "-f", exe], capture_output=True, text=True).stdout
    return {int(p) for p in out.split()}


def _parse(args):
    q = {}
    for a in args:
        k, _, v = a.partition("=")
        if v.lstrip("-").isdigit():
            v = int(v)
        elif v in ("true", "false"):
            v = v == "true"
        q[k] = v
    return q


def _broker_up(port):
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/status", timeout=2) as r:
            return json.loads(r.read())
    except OSError:
        return None


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    app_path = os.environ.get("LINDA_APP", DEFAULT_APP)
    port = DEFAULT_PORT
    cmd, rest = argv[0], argv[1:]
    if cmd == "serve":
        Broker(port).server.serve_forever()
        return 0
    if cmd == "launch":
        if not _broker_up(port):
            subprocess.Popen([sys.executable, __file__, "serve"], start_new_session=True,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            for _ in range(50):
                if _broker_up(port):
                    break
                time.sleep(0.1)
        ui = Linda(port=port, app_path=app_path)
        pid = _open_app(app_path, port, {k: v for k, v in os.environ.items() if k.startswith("LINDA_") and k != "LINDA_APP"})
        ui.wait(lambda u: u.call("ping", timeout=5), timeout=60, what="Linda to connect")
        print(json.dumps({"pid": pid, "port": port}))
        return 0
    ui = Linda(port=port, app_path=app_path)
    if cmd == "quit":
        status = _broker_up(port) or {}
        if status.get("app_pid"):
            try:
                os.kill(status["app_pid"], 15)
            except ProcessLookupError:
                pass
        try:
            urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}/shutdown", data=b"{}"), timeout=2)
        except OSError:
            pass
        return 0
    if cmd == "type":
        result = ui.type(" ".join(rest))
    elif cmd == "key":
        result = ui.key(rest[0], modifiers=rest[1:])
    elif cmd == "menu":
        result = ui.menu(*rest)
    elif cmd == "pickMenu":
        result = ui.pick_menu(*rest)
    elif cmd == "snapshot":
        result = {"path": ui.snapshot(rest[0] if rest else "linda.png")}
    else:
        result = ui.call(cmd, **_parse(rest))
    print(json.dumps(result, indent=1, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except AutomationError as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)
