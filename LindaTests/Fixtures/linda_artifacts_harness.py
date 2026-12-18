"""Runs the Linda Artifacts tool (LindaArtifacts.py, as Linda fills it in) against a fake Open WebUI chat to check
storage, honest edits, sections, pending sections, deck edits, branches and pages. ArtifactToolTests runs it:
python3 linda_artifacts_harness.py <filled tool source>; it exits 1 when a check fails."""
import asyncio, json, sys, types, contextlib, importlib.util, copy

SRC = sys.argv[1]

class Row:
    def __init__(self, chat): self.chat = chat

class FakeChats:
    def __init__(self): self.rows = {}
    def get_chat_by_id(self, cid):
        row = self.rows.get(cid)
        if not row: return None
        data = copy.deepcopy(row["chat"])
        data["history"] = {"messages": copy.deepcopy(row["messages"]), "currentId": row.get("current")}
        return types.SimpleNamespace(chat=data)
    @contextlib.asynccontextmanager
    async def _chat_transaction(self, cid):
        # As SQLAlchemy does with a JSON column: the row holds the stored object itself, and the commit writes only
        # when what's assigned differs from it (so changes made inside the stored object are lost).
        row = self.rows.get(cid)
        loaded = copy.deepcopy(row["chat"]) if row else None
        r = Row(loaded) if row else None
        yield None, r
        if r and r.chat is not loaded and r.chat != loaded:
            row["chat"] = copy.deepcopy(r.chat)

chats = FakeChats()
class FakeUsers:
    def get_user_by_id(self, uid): return types.SimpleNamespace(settings={"ui": {}})
m = types.ModuleType("open_webui"); sys.modules["open_webui"] = m
mm = types.ModuleType("open_webui.models"); sys.modules["open_webui.models"] = mm
mc = types.ModuleType("open_webui.models.chats"); mc.Chats = chats; sys.modules["open_webui.models.chats"] = mc
mu = types.ModuleType("open_webui.models.users"); mu.Users = FakeUsers(); sys.modules["open_webui.models.users"] = mu
fr = types.ModuleType("fastapi"); sys.modules["fastapi"] = fr
frr = types.ModuleType("fastapi.responses")
class HTMLResponse:
    def __init__(self, content, headers=None): self.body = content.encode(); self.headers = headers or {}
frr.HTMLResponse = HTMLResponse; sys.modules["fastapi.responses"] = frr

spec = importlib.util.spec_from_file_location("tool", SRC); tool = importlib.util.module_from_spec(spec); spec.loader.exec_module(tool)
T = tool.Tools()
events = []
async def emit(e): events.append(e)

def res(r):
    if isinstance(r, tuple): return r[1], r[0].body.decode()
    return r, None

def chat_with(messages, current, chat_extra=None):
    chats.rows["c1"] = {"chat": dict(chat_extra or {}), "messages": messages, "current": current}

async def call(fn, **kw):
    kw.setdefault("__metadata__", {"chat_id": "c1", "message_id": CUR})
    kw.setdefault("__messages__", [{"role": "system", "content": "x"}, {"role": "user", "content": "hi"}])
    kw.setdefault("__event_emitter__", emit)
    kw.setdefault("__user__", {"id": "u1"})
    import inspect
    params = inspect.signature(fn).parameters
    kw = {k: v for k, v in kw.items() if k in params}
    return res(await fn(**kw))

msgs = {
  "u1": {"id": "u1", "role": "user", "parentId": None, "content": "write"},
  "a1": {"id": "a1", "role": "assistant", "parentId": "u1", "content": "Here.\n<document id=\"plan\" kind=\"document\" title=\"Plan\">\n# Plan\n\nIntro text.\n\n## Goals\n\nShip it.\n\n## Risks\n\nTime is short.\n</document>\nDone."},
  "u2": {"id": "u2", "role": "user", "parentId": "a1", "content": "more"},
  "a2": {"id": "a2", "role": "assistant", "parentId": "u2", "content": "", "done": False},
}
CUR = "a2"
chat_with(msgs, "a2")
fail = 0
def check(name, cond, info=""):
    global fail
    print(("PASS " if cond else "FAIL ") + name + ("" if cond else f"  -> {info}"))
    if not cond: fail += 1

async def main():
    t, _ = await call(T.read_document, id="plan")
    check("outline lists sections", "goals" in t and "risks" in t and "[artifact unchanged]" in t, t)
    t, page = await call(T.edit_document, id="plan", old_text="Ship it.", new_text="Ship it in May.")
    check("edit applies", "version 2" in t and "[artifact av-" in t and page and "Ship it in May." in page, t)
    store = chats.rows["c1"]["chat"]["linda_artifacts"]
    check("stored", store["versions"][-1]["content"].count("Ship it in May.") == 1, store)
    check("event", events and events[-1]["type"] == "linda:artifact", events)
    t, _ = await call(T.edit_document, id="plan", old_text="No such words here at all", new_text="x")
    check("missing passage is honest", t.startswith("Not applied") and "isn't in" in t, t)
    t, _ = await call(T.edit_document, id="plan", old_text="Time is shrt", new_text="x")
    check("near miss shows nearest section", "Risks" in t and "Time is short" in t, t)
    t, _ = await call(T.replace_section, id="plan", section="Risks", content="Budget and time.")
    check("replace section keeps heading", "version 3" in t, t)
    latest = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("section content", "## Risks\n\nBudget and time.\n" in latest, latest)
    t, _ = await call(T.insert_section, id="plan", content="## Timeline\n\nQ3.", after="goals")
    latest = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("insert after", latest.index("## Timeline") < latest.index("## Risks") and latest.index("## Goals") < latest.index("## Timeline"), latest)
    t, _ = await call(T.delete_section, id="plan", section="timeline")
    latest = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("delete", "Timeline" not in latest and "## Risks" in latest, latest)
    # Person edit after the model's last version: changes Risks
    vid = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["id"]
    chats.rows["c1"]["chat"]["linda_documents"] = [{"id": "edit-1", "documentId": "plan", "basedOn": vid, "title": "Plan",
        "content": latest.replace("Budget and time.", "Budget, people and time."), "date": 1}]
    t, _ = await call(T.replace_section, id="plan", section="Risks", content="Only budget.")
    check("person wins", t.startswith("Not applied") and "user edited" in t and "Budget, people and time." in t, t)
    t, _ = await call(T.replace_section, id="plan", section="Risks", content="Only budget.")
    check("after reading, edit goes through", "version" in t and not t.startswith("Not applied"), t)
    t, _ = await call(T.replace_section, id="plan", section="Nope", content="x")
    check("unknown section gives outline", t.startswith("Not applied") and "goals" in t, t)
    # Pending doc
    t, page = await call(T.create_document, id="report", title="Report", sections="Summary | the gist\nDetails | the rest")
    check("pending create", "2 pending" in t and page and "Writing" in page, t)
    t, page = await call(T.replace_section, id="report", section="Summary", content="All good.")
    check("fill one, no embed while pending", page is None and "Still to write: Details" in t, (t, page is None))
    t, page = await call(T.replace_section, id="report", section="Details", content="More.")
    check("last fill has embed", page is not None and "Still to write" not in t, t)
    rep = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("no pending left", "pending" not in rep, rep)
    # Deck
    deck = '---\ntitle: D\ntheme: midnight\n---\n<style>\n.x { color: red; }\n</style>\n\n<section class="slide pad">\n  <h1>One</h1>\n  <aside class="notes">n1</aside>\n</section>\n\n<section class="slide pad">\n  <h2>Two</h2>\n</section>\n'
    t, page = await call(T.create_deck, id="deck", title="Deck", html=deck)
    check("deck create", "2 slides" in t and page and "viewer" in page and "One" in page, t)
    if tool.DATA:
        check("deck page has the theme", "--accent:" in page and "--text-base" in page, page[:400])
    t, _ = await call(T.insert_slide, id="deck", html='<section class="slide"><h2>Three</h2></section>')
    t, _ = await call(T.move_slide, id="deck", slide=3, to=1)
    d = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("move", d.index("Three") < d.index("One"), d)
    t, _ = await call(T.set_notes, id="deck", slide=2, notes="hello\nworld")
    d = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("notes", "<aside class=\"notes\">hello<br>\nworld</aside>" in d, d)
    t, _ = await call(T.replace_slide, id="deck", slide=3, html='<section class="slide"><h2>Deux</h2></section>')
    d = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("replace slide", "Deux" in d and "<h2>Two</h2>" not in d, d)
    t, _ = await call(T.delete_slide, id="deck", slide=1)
    d = chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]["content"]
    check("delete slide", "Three" not in d, d)
    t, _ = await call(T.read_document, id="deck")
    check("deck outline", "1. One" in t and "2. Deux" in t, t)
    t, _ = await call(T.read_document, id="deck", section="9")
    check("bad slide number", t.startswith("Not applied"), t)
    t, _ = await call(T.replace_section, id="deck", section="x", content="y")
    check("deck section op refused", "is a deck" in t, t)
    # sanitizer
    html, css = tool._sanitize('<p onclick="x()">Hi<script>alert(1)</script><img src="javascript:x"><a href="javascript:y">l</a><iframe src=x></iframe><style>.a{background:url(http://e/x.png)}</style></p>')
    check("sanitize", "script" not in html and "onclick" not in html and "iframe" not in html and "javascript" not in html and "<img" not in html and 'url("http://e/x.png")' in css, (html, css))
    # missing doc
    t, _ = await call(T.edit_document, id="nope", old_text="a", new_text="b")
    check("missing doc", "no document" in t and "plan" in t, t)
    # A branch: a sibling reply a2b of u2 doesn't see a2's versions
    global CUR
    msgs["a2b"] = {"id": "a2b", "role": "assistant", "parentId": "u2", "content": ""}
    CUR = "a2b"
    t, _ = await call(T.read_document, id="plan", section="risks")
    check("branch isolation", "Time is short." in t, t)
    t, _ = await call(T.read_document, id="report")
    check("branch: other branch's doc absent", t.startswith("Not applied"), t)
    # legacy edit in output items with no marker
    msgs["a3"] = {"id": "a3", "role": "assistant", "parentId": "u2", "content": "", "output": [
        {"type": "function_call", "name": "edit_document", "call_id": "k1", "arguments": json.dumps({"id": "plan", "old_text": "Intro text.", "new_text": "Legacy intro."})},
        {"type": "function_call_output", "call_id": "k1", "output": [{"type": "input_text", "text": "Edited \"plan\"."}]}]}
    CUR = "a4"; msgs["u4"] = {"id": "u4", "role": "user", "parentId": "a3"}; msgs["a4"] = {"id": "a4", "role": "assistant", "parentId": "u4"}
    t, _ = await call(T.read_document, id="plan", section="all")
    check("legacy edit replayed", "Legacy intro." in t and "version 2" in t, t)
    await comments()
    print("FAILURES:", fail)


def latest_version():
    return chats.rows["c1"]["chat"]["linda_artifacts"]["versions"][-1]


def comments_row():
    return chats.rows["c1"]["chat"].setdefault("linda_comments", {})


async def comments():
    comments_row()["plan"] = [
        {"id": "thread-1", "created": 1, "updated": 1, "resolved": True,
         "anchor": {"quote": "Intro text.", "prefix": "", "suffix": "", "block": False},
         "comments": [{"id": "comment-p1", "author": "person", "text": "Say more?", "date": 1}]},
        {"id": "thread-2", "created": 2, "updated": 2, "resolved": False, "deleted": True, "anchor": {"quote": "x"}, "comments": []},
        {"id": "thread-3", "created": 3, "updated": 3, "resolved": False,
         "anchor": {"quote": "Ship it.", "prefix": "", "suffix": "", "block": False},
         "comments": [{"id": "comment-p3", "author": "person", "text": "When?", "date": 3}]}]
    t, _ = await call(T.list_comments, id="plan")
    check("list shows open threads", "thread-3" in t and "When?" in t and "Ship it." in t and "thread-1" not in t
          and "thread-2" not in t and "1 resolved" in t, t)
    t, _ = await call(T.list_comments)
    check("list all documents", "thread-3" in t and '"plan"' in t, t)
    t, _ = await call(T.list_comments, id="web")
    check("no comments", "no open comments" in t, t)
    n = len(events)
    t, _ = await call(T.reply_comment, thread_id="thread-1", text="Added a line on scope.", __model__={"id": "m", "name": "Fable"})
    thread = comments_row()["plan"][0]
    last = thread["comments"][-1]
    check("reply appended", t.startswith("Replied") and last["author"] == "model" and last["name"] == "Fable"
          and last["text"] == "Added a line on scope." and last["id"].startswith("comment-") and thread["comments"][0]["id"] == "comment-p1", (t, thread))
    check("reply reopens and bumps updated", thread["resolved"] is False and thread["updated"] > 1, thread)
    check("reply event", len(events) == n + 1 and events[-1]["type"] == "linda:comment" and events[-1]["data"]["doc"] == "plan"
          and events[-1]["data"]["thread"]["comments"][-1]["id"] == last["id"] and events[-1]["data"]["chat_id"] == "c1", events[-1:])
    t, _ = await call(T.reply_comment, thread_id="thread-3", text="In May.", __metadata__={"chat_id": "c1", "message_id": CUR, "model": {"name": "GPT"}})
    check("name from metadata", comments_row()["plan"][2]["comments"][-1]["name"] == "GPT", comments_row()["plan"][2])
    t, _ = await call(T.reply_comment, thread_id="thread-9", text="Hi")
    check("missing thread is honest", t.startswith("Not applied") and "no comment thread" in t, t)
    t, _ = await call(T.reply_comment, thread_id="thread-2", text="Hi")
    check("deleted thread is honest", t.startswith("Not applied") and "deleted" in t and comments_row()["plan"][1]["comments"] == [], t)
    t, _ = await call(T.reply_comment, thread_id="thread-3", text="   ")
    check("empty reply refused", t.startswith("Not applied"), t)
    # Linda writes (its merged copy, under the server's own update) between the tool's reads: the tool appends to
    # what's there under the chat's lock, so Linda's change and the reply both stay.
    real = chats._chat_transaction
    import contextlib as cl
    @cl.asynccontextmanager
    async def racing(cid):
        # Linda's write lands just before the tool takes the lock.
        row = chats.rows[cid]["chat"]["linda_comments"]["plan"]
        row[2]["resolved"] = True; row[2]["updated"] = 99
        row[2]["comments"].append({"id": "comment-p4", "author": "person", "text": "Also the budget?", "date": 98})
        async with real(cid) as pair:
            yield pair
    chats._chat_transaction = racing
    t, _ = await call(T.reply_comment, thread_id="thread-3", text="Budget is set.")
    chats._chat_transaction = real
    ids = [c["id"] for c in comments_row()["plan"][2]["comments"]]
    check("concurrent Linda write kept", "comment-p4" in ids and comments_row()["plan"][2]["comments"][-1]["text"] == "Budget is set."
          and comments_row()["plan"][2]["resolved"] is False and comments_row()["plan"][2]["updated"] > 99, comments_row()["plan"][2])
    t, _ = await call(T.edit_document, id="plan", old_text="Ship it.", new_text="Ship it in June.", answering="thread-3")
    check("answering is stored with the edit", latest_version().get("answering") == "thread-3", (t, latest_version()))

asyncio.run(main())
sys.exit(1 if fail else 0)
