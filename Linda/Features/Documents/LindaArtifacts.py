"""
title: Linda Artifacts
author: Linda
description: Documents and HTML slide decks the model writes and edits, kept with the chat, with the user's comments on them. Every change is checked against the stored text, and shows the artifact inline as a page any browser can open; the Linda app opens it in its side panel.
version: 1.0.0
revision: {{REVISION}}
"""

# Installed and kept up to date by the Linda app (DocumentTool.ensureInstalled), which fills in the DATA
# placeholder (the theme variables, the slide utility stylesheet and the slide page's script, from Linda's own
# Swift sources) and the deck guide in create_deck's description (ArtifactToolSource). Don't edit the copy on
# the server: Linda replaces it when its revision rises.
#
# Storage, all in the chat record (chat.chat), so it syncs with the chat and follows its branches:
#   linda_artifacts   written only by this tool: {"version": 1, "versions": [...], "reads": [...], "comments": {...}}
#                     each version {id, doc, kind, title, content, message, op, based_on, date, summary, answering?}
#   linda_documents   written only by Linda: the person's edits {id, documentId, basedOn, title, content, date, origin?}
#   linda_comments    the person's comment threads by document id (Linda's DocumentCommentStore); this tool only
#                     appends the model's replies, under the chat's lock, and Linda merges before it writes:
#                     {docId: [{id, created, updated, resolved, deleted?, sent?, anchor{quote, prefix, suffix, block},
#                               comments[{id, author: "person"|"model", name?, text, date}]}]}
# Documents written as <document> tags in a reply live in that reply's text. A document's versions on a branch
# are its tag blocks and this tool's versions in reply order (each call's result names its version), with the
# person's edits after the version each was made from: the same rule Linda's DocumentLibrary.build follows.

import base64
import copy
import hashlib
import html as htmllib
import inspect
import json
import re
import time
import unicodedata
import uuid

STORE_KEY = "linda_artifacts"
EDITS_KEY = "linda_documents"
SETTINGS_KEY = "linda_themes"
KINDS = ("document", "slides")
COMMENTS_KEY = "linda_comments"
# A version id in a result: "[artifact av-0123456789]", or "[artifact unchanged]" when nothing changed.
MARKER = re.compile(r"\[artifact (av-[0-9a-f]+|unchanged)\]")
PENDING = re.compile(r"<!--\s*pending\s*:?(.*?)-->", re.S | re.I)
# The functions that write a new version (the rest only read).
WRITE_OPS = (
    "create_document", "create_deck", "edit_document", "rewrite_document", "replace_section", "insert_section",
    "delete_section", "replace_slide", "insert_slide", "delete_slide", "move_slide", "set_notes",
)
READ_OPS = ("read_document", "list_comments", "reply_comment")
MAX_TEXT = 60000


def _data():
    raw = "{{DATA}}"
    if raw.startswith("{{"):
        return {}
    try:
        return json.loads(base64.b64decode(raw).decode("utf-8"))
    except Exception:
        return {}


DATA = _data()


# MARK: - Small helpers


def _clean(value):
    return (value or "").strip().strip("\"'").strip()


def _slug(name):
    text = unicodedata.normalize("NFKD", name or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", text).strip("-")[:40].strip("-")


def _short_hash(text):
    return hashlib.sha1((text or "").encode("utf-8")).hexdigest()[:6]


def _words(text):
    return len(re.findall(r"\w+", text or ""))


async def _maybe(value):
    return await value if inspect.isawaitable(value) else value


def _text(value):
    """A message's or part list's text."""
    if value is None:
        return ""
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return "".join(_text(part.get("text") if isinstance(part, dict) else part) for part in value)
    if isinstance(value, dict):
        return _text(value.get("text") or value.get("content"))
    return str(value)


def _marker(text):
    found = MARKER.findall(text or "")
    return found[-1] if found else None


def _op_name(name):
    """A function name's operation: Open WebUI may prefix it with the tool's id."""
    for op in WRITE_OPS + READ_OPS:
        if name == op or name.endswith("_" + op):
            return op
    return None


def _normalize_newlines(text):
    return (text or "").replace("\r\n", "\n").replace("\r", "\n")


def _front_matter(text):
    """(length of the front matter in characters, its fields) or (0, {})."""
    if not text.startswith("---"):
        return 0, {}
    lines = text.split("\n")
    if lines[0].strip() != "---" or len(lines) < 2:
        return 0, {}
    fields, saw = {}, False
    for i in range(1, len(lines)):
        line = lines[i]
        trimmed = line.strip()
        if trimmed in ("---", "..."):
            if not saw:
                return 0, {}
            return sum(len(l) + 1 for l in lines[: i + 1]), fields
        if not trimmed or (trimmed.startswith("#") and not trimmed.startswith("# ")):
            continue
        if line[:1] in (" ", "\t") or trimmed.startswith("- "):
            continue
        colon = trimmed.find(":")
        if colon <= 0 or not re.fullmatch(r"[\w-]+", trimmed[:colon]):
            return 0, {}
        saw = True
        value = trimmed[colon + 1 :].strip()
        if value[:1] in ("\"", "'"):
            close = value.find(value[0], 1)
            value = value[1:close] if close > 0 else value[1:]
        else:
            for sep in (" # ", "\t# "):
                if sep in value:
                    value = value[: value.find(sep)]
            if value.startswith("# ") or value == "#":
                value = ""
        fields[trimmed[:colon].lower()] = value.strip()
    return 0, {}


# MARK: - <document> tags in replies (as DocumentTags.pieces reads them)


def _tag_attributes(tag):
    out = {}
    for m in re.finditer(r"([A-Za-z_][\w-]*)\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", tag):
        value = m.group(2) if m.group(2) is not None else m.group(3)
        out[m.group(1).lower()] = htmllib.unescape(value)
    return out


def _tag_end(line):
    quote = None
    for i, c in enumerate(line):
        if quote:
            if c == quote:
                quote = None
        elif c in "\"'":
            quote = c
        elif c == ">":
            return i
    return None


def _tag_blocks(text):
    """The document blocks in a reply's text, in order: {attrs, content, closed}."""
    if "<document" not in (text or ""):
        return []
    blocks, fence, block, body = [], None, None, []
    for line in text.split("\n"):
        trimmed = line.lstrip(" \t")
        if block is not None:
            at = trimmed.find("</document>")
            if at >= 0 and not trimmed[:at].strip():
                block["content"], block["closed"] = "\n".join(body), True
                blocks.append(block)
                block, body = None, []
            else:
                body.append(line)
            continue
        if trimmed.startswith("```") or trimmed.startswith("~~~"):
            if fence is not None:
                if trimmed[:3] == fence:
                    fence = None
            else:
                fence = trimmed[:3]
            continue
        if fence is None and trimmed.startswith("<document") and (len(trimmed) == 9 or trimmed[9] in " >\t"):
            end = _tag_end(trimmed)
            if end is not None and trimmed[:end].endswith("/"):
                continue
            tag = trimmed[:end] if end is not None else trimmed
            block = {"attrs": _tag_attributes(tag), "content": "", "closed": False}
            if end is not None:
                rest = trimmed[end + 1 :]
                close = rest.find("</document>")
                if close >= 0:
                    block["content"], block["closed"] = rest[:close], True
                    blocks.append(block)
                    block = None
                    continue
                if rest.strip():
                    body.append(rest)
    if block is not None:
        block["content"] = "\n".join(body)
        blocks.append(block)
    return blocks


# MARK: - Passages (as DocumentEditing.range finds them)


def _find_passage(passage, content):
    """(start, end) of a passage: exact, trimmed, then with its whitespace loosened; None if it isn't there."""
    if not passage:
        return None
    at = content.find(passage)
    if at >= 0:
        return at, at + len(passage)
    trimmed = passage.strip()
    if trimmed:
        at = content.find(trimmed)
        if at >= 0:
            return at, at + len(trimmed)
    words = trimmed.split()
    if not words:
        return None
    match = re.search(r"\s+".join(re.escape(w) for w in words), content)
    return (match.start(), match.end()) if match else None


def _count_passage(passage, content):
    trimmed = passage.strip()
    if not trimmed:
        return 0
    words = trimmed.split()
    return len(re.findall(r"\s+".join(re.escape(w) for w in words), content))


def _replace_front_matter(old, new, content):
    """An edit whose passage is a whole front matter block the document doesn't have as written: the new front
    matter takes the place of the document's (or goes on top). None when the edit isn't one of these."""
    old_t, new_t = old.strip(), new.strip()
    length, _ = _front_matter(old_t)
    if not length or old_t[length:].strip():
        return None
    replacement = ""
    if new_t:
        nlength, _ = _front_matter(new_t)
        if not nlength or new_t[nlength:].strip():
            return None
        replacement = new_t[:nlength].rstrip("\n")
    clength, _ = _front_matter(_normalize_newlines(content))
    body = _normalize_newlines(content)[clength:].lstrip("\n")
    return replacement + "\n\n" + body if replacement else body


# MARK: - Sections of a Markdown document


def _sections(text):
    """Each heading's section: {id, level, title, start, end, heading_end, hash, pending}. A section runs from its
    heading to the next heading of the same or a higher level, so it holds its subsections."""
    text = _normalize_newlines(text)
    fm, _ = _front_matter(text)
    headings = []
    offset, fence = 0, None
    for line in text.split("\n"):
        start = offset
        offset += len(line) + 1
        if start < fm:
            continue
        stripped = line.lstrip(" ")
        if len(line) - len(stripped) < 4 and (stripped.startswith("```") or stripped.startswith("~~~")):
            marker = stripped[:3]
            if fence is None:
                fence = marker
            elif marker == fence:
                fence = None
            continue
        if fence is not None:
            continue
        m = re.match(r"^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$", line)
        if m:
            headings.append((start, min(start + len(line), len(text)), len(m.group(1)), m.group(2).strip()))
    sections, used = [], {}
    for n, (start, heading_end, level, title) in enumerate(headings):
        end = len(text)
        for later in headings[n + 1 :]:
            if later[2] <= level:
                end = later[0]
                break
        plain = re.sub(r"[*_`~]|\[([^\]]*)\]\([^)]*\)", lambda m: m.group(1) or "", title)
        base = _slug(plain) or "section"
        used[base] = used.get(base, 0) + 1
        sid = base if used[base] == 1 else f"{base}-{used[base]}"
        body = text[start:end]
        # Pending is the section's own: not a subsection's.
        own_end = headings[n + 1][0] if n + 1 < len(headings) else len(text)
        pending = PENDING.search(text[start:own_end])
        sections.append({
            "id": sid, "level": level, "title": plain, "start": start, "end": end, "heading_end": heading_end,
            "hash": _short_hash(body.strip()), "pending": pending.group(1).strip() if pending else None,
        })
    return sections


def _match_section(sections, key):
    """The section a model's reference names: its id, its heading (with or without #s), or a number like "3"."""
    key = (key or "").strip()
    if not key:
        return None, []
    plain = re.sub(r"^#+\s*", "", key).strip()
    lowered = plain.lower()
    found = [s for s in sections if s["id"] == key or s["id"] == lowered]
    if not found:
        found = [s for s in sections if s["title"].lower() == lowered]
    if not found:
        found = [s for s in sections if _slug(s["title"]) == _slug(plain) and _slug(plain)]
    if not found and re.fullmatch(r"\d+", plain):
        n = int(plain)
        found = [sections[n - 1]] if 0 < n <= len(sections) else []
    if len(found) == 1:
        return found[0], found
    return None, found


def _outline(text, kind, title, number):
    if kind == "slides" and _is_html_deck(text):
        deck = _parse_deck(text)
        lines = [f'"{title}": an HTML deck, version {number}, {len(deck["slides"])} slides.']
        for s in deck["slides"]:
            classes = " ".join(c for c in s["classes"] if c != "slide")
            note = " · notes" if s["notes"] else ""
            lines.append(f'{s["index"] + 1}. {s["title"] or "(no heading)"}' + (f" [{classes}]" if classes else "") + note)
        lines.append("Read a slide with read_document(section=its number).")
        return "\n".join(lines)
    sections = _sections(text)
    lines = [f'"{title}": version {number}, {_words(text)} words, {len(sections)} sections.']
    if not sections:
        lines.append("It has no headings; read it whole with section=\"all\".")
    for s in sections:
        words = _words(text[s["heading_end"] : s["end"]])
        line = f'{"  " * (s["level"] - 1)}- {"#" * s["level"]} {s["title"]}  (id: {s["id"]}, hash: {s["hash"]}, {words} words'
        line += f', pending: {s["pending"]})' if s["pending"] is not None else ")"
        lines.append(line)
    return "\n".join(lines)


def _nearest_section(text, passage):
    """The section whose own text (subsections aside) best matches a passage that wasn't found: (section, its text)."""
    sections = _sections(text)
    want = set(w.lower() for w in re.findall(r"\w+", passage or "") if len(w) > 2)
    if not sections or not want:
        return None
    best, score = None, 0
    for s in sections:
        own_end = min([o["start"] for o in sections if o["start"] > s["start"]] + [s["end"]])
        body = text[s["start"] : own_end]
        n = len(want & set(w.lower() for w in re.findall(r"\w+", body)))
        if n > score:
            best, score = (s, body), n
    if best and score >= max(1, len(want) // 3):
        return best
    return None


# MARK: - HTML (as HTMLTokenizer, HTMLDeckParser and HTMLSanitizer read it)

RAW_TEXT = ("script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes")


def _tokenize(text, start=0):
    """Tokens of HTML from `start`: (kind, start, end, name, attributes, self_closing). Kinds: text, raw, start,
    end, comment, declaration, incomplete. Never fails."""
    tokens = []
    n = len(text)
    i = start
    text_start = None

    def flush(end):
        nonlocal text_start
        if text_start is not None and text_start < end:
            tokens.append(("text", text_start, end, "", [], False))
        text_start = None

    while i < n:
        if text[i] != "<":
            if text_start is None:
                text_start = i
            i += 1
            continue
        s = i
        if i + 1 >= n:
            flush(s)
            tokens.append(("incomplete", s, n, "", [], False))
            return tokens
        nxt = text[i + 1]
        if nxt == "!":
            flush(s)
            if text.startswith("<!--", i):
                close = text.find("-->", i + 4)
                if close < 0:
                    tokens.append(("incomplete", s, n, "", [], False))
                    return tokens
                tokens.append(("comment", s, close + 3, "", [], False))
                i = close + 3
            else:
                close = text.find(">", i + 2)
                if close < 0:
                    tokens.append(("incomplete", s, n, "", [], False))
                    return tokens
                tokens.append(("declaration", s, close + 1, "", [], False))
                i = close + 1
            continue
        if nxt == "?":
            flush(s)
            close = text.find(">", i + 2)
            if close < 0:
                tokens.append(("incomplete", s, n, "", [], False))
                return tokens
            tokens.append(("declaration", s, close + 1, "", [], False))
            i = close + 1
            continue
        if nxt == "/":
            if i + 2 >= n:
                flush(s)
                tokens.append(("incomplete", s, n, "", [], False))
                return tokens
            if not text[i + 2].isascii() or not text[i + 2].isalpha():
                if text_start is None:
                    text_start = i
                i += 1
                continue
            flush(s)
            j = i + 2
            while j < n and not text[j].isspace() and text[j] not in ">/":
                j += 1
            name = text[i + 2 : j].lower()
            close = text.find(">", j)
            if close < 0:
                tokens.append(("incomplete", s, n, "", [], False))
                return tokens
            tokens.append(("end", s, close + 1, name, [], False))
            i = close + 1
            continue
        if not (nxt.isascii() and nxt.isalpha()):
            if text_start is None:
                text_start = i
            i += 1
            continue
        flush(s)
        j = i + 1
        while j < n and not text[j].isspace() and text[j] not in ">/":
            j += 1
        name = text[i + 1 : j].lower()
        attributes, self_closing, closed = [], False, False
        while j < n:
            while j < n and text[j].isspace():
                j += 1
            if j >= n:
                break
            c = text[j]
            if c == ">":
                closed = True
                j += 1
                break
            if c == "/":
                if j + 1 < n and text[j + 1] == ">":
                    self_closing, closed = True, True
                    j += 2
                    break
                j += 1
                continue
            a = j
            while j < n and not text[j].isspace() and text[j] not in "=>" and not (text[j] == "/" and j + 1 < n and text[j + 1] == ">"):
                j += 1
            if j == a:
                j += 1
                continue
            attr = text[a:j].lower()
            k = j
            while k < n and text[k].isspace():
                k += 1
            value = ""
            if k < n and text[k] == "=":
                k += 1
                while k < n and text[k].isspace():
                    k += 1
                if k >= n:
                    j = n
                    break
                if text[k] in "\"'":
                    end = text.find(text[k], k + 1)
                    if end < 0:
                        j = n
                        break
                    value = htmllib.unescape(text[k + 1 : end])
                    j = end + 1
                else:
                    end = k
                    while end < n and not text[end].isspace() and text[end] != ">":
                        end += 1
                    value = htmllib.unescape(text[k:end])
                    j = end
            if not any(x[0] == attr for x in attributes):
                attributes.append((attr, value))
        if not closed:
            tokens.append(("incomplete", s, n, "", [], False))
            return tokens
        tokens.append(("start", s, j, name, attributes, self_closing))
        i = j
        if name in RAW_TEXT and not self_closing:
            found = re.compile(re.escape("</" + name), re.I).search(text, i)
            end = found.start() if found else -1
            if end < 0:
                if i < n:
                    tokens.append(("raw", i, n, name, [], False))
                return tokens
            if end > i:
                tokens.append(("raw", i, end, name, [], False))
            i = end
    flush(n)
    return tokens


def _classes(attributes):
    for name, value in attributes:
        if name == "class":
            return [c.lower() for c in value.split()]
    return []


def _plain(html_text):
    out = []
    for kind, s, e, name, _, _ in _tokenize(html_text):
        if kind == "text":
            out.append(htmllib.unescape(html_text[s:e]))
        elif kind == "start" and name == "br":
            out.append(" ")
    return " ".join("".join(out).split())


def _notes_text(html_text):
    lines, current = [], [""]

    def brk():
        line = " ".join(current[0].split())
        if line and line != "-":
            lines.append(line)
        current[0] = ""

    for kind, s, e, name, _, _ in _tokenize(html_text):
        if kind == "text":
            for n, para in enumerate(htmllib.unescape(html_text[s:e]).split("\n\n")):
                if n:
                    brk()
                current[0] += para.replace("\n", " ")
        elif (kind == "start" and name in ("br", "p", "div")) or (kind == "end" and name in ("p", "li", "div")):
            brk()
        elif kind == "start" and name == "li":
            brk()
            current[0] = "- "
    brk()
    return "\n".join(lines)


def _is_html_deck(text):
    text = _normalize_newlines(text)
    start, fields = _front_matter(text)
    if (fields.get("format") or "").lower() in ("html", "html-slides"):
        return True
    for kind, s, e, name, _, _ in _tokenize(text, start):
        if kind == "text":
            if text[s:e].strip():
                return False
        elif kind in ("comment", "declaration"):
            continue
        elif kind == "start":
            return name in ("style", "section")
        else:
            return False
    return False


def _parse_deck(text):
    """{source, fields, css, slides: [{index, start, end, inner, classes, notes, notes_inner, title, complete}]}"""
    source = _normalize_newlines(text)
    body_start, fields = _front_matter(source)
    tokens = _tokenize(source, body_start)
    css, slides = [], []
    i = 0
    while i < len(tokens):
        kind, s, e, name, attributes, _ = tokens[i]
        if kind == "start" and name == "style":
            if i + 2 < len(tokens) and tokens[i + 1][0] == "raw" and tokens[i + 2][0] == "end" and tokens[i + 2][3] == "style":
                css.append(source[tokens[i + 1][1] : tokens[i + 1][2]])
                i += 3
                continue
            i += 1
            continue
        if kind == "start" and name == "section":
            depth, j, end = 0, i + 1, None
            notes_start, notes_inner, notes_depth = None, None, 0
            title, title_start = None, None
            while j < len(tokens):
                k, ts, te, tn, ta, _ = tokens[j]
                if k == "start" and tn == "section":
                    depth += 1
                elif k == "end" and tn == "section":
                    if depth == 0:
                        end = j
                        break
                    depth -= 1
                elif k == "start" and tn == "aside" and notes_start is None and notes_inner is None and "notes" in _classes(ta):
                    notes_start, notes_depth = te, 0
                elif k == "start" and tn == "aside" and notes_start is not None:
                    notes_depth += 1
                elif k == "end" and tn == "aside" and notes_start is not None:
                    if notes_depth == 0:
                        notes_inner = (notes_start, ts)
                        notes_start = None
                    else:
                        notes_depth -= 1
                elif k == "start" and title is None and title_start is None and notes_start is None and tn in ("h1", "h2", "h3"):
                    title_start = (tn, te)
                elif k == "end" and title_start is not None and title_start[0] == tn:
                    title = _plain(source[title_start[1] : ts]) or None
                    title_start = None
                j += 1
            if end is not None:
                close = tokens[end]
                slides.append({
                    "index": len(slides), "start": s, "end": close[2], "inner": (e, close[1]), "attributes": attributes,
                    "classes": _classes(attributes), "notes": _notes_text(source[notes_inner[0] : notes_inner[1]]) if notes_inner else "",
                    "notes_inner": notes_inner, "title": title, "complete": True,
                })
                i = end + 1
            else:
                slides.append({
                    "index": len(slides), "start": s, "end": len(source), "inner": (e, len(source)), "attributes": attributes,
                    "classes": _classes(attributes), "notes": "", "notes_inner": notes_inner, "title": title, "complete": False,
                })
                i = len(tokens)
            continue
        i += 1
    return {"source": source, "fields": fields, "css": "\n".join(css), "slides": slides, "body_start": body_start}


# MARK: - Deck edits (as HTMLDeckEdit makes them)


def _deck_replace(source, start, end, replacement):
    return source[:start] + replacement + source[end:]


def _deck_insert(deck, html_text, after):
    """`html_text` as a new slide after slide index `after` (-1: first; past the end: last)."""
    slides, source = deck["slides"], deck["source"]
    if after >= 0 and slides:
        slide = slides[min(after, len(slides) - 1)]
        return _deck_replace(source, slide["end"], slide["end"], "\n\n" + html_text)
    if slides:
        first = slides[0]
        return _deck_replace(source, first["start"], first["start"], html_text + "\n\n")
    gap = "" if not source or source.endswith("\n\n") else ("\n" if source.endswith("\n") else "\n\n")
    return source + gap + html_text + "\n"


def _deck_delete(deck, index):
    slide, source = deck["slides"][index], deck["source"]
    start, end = slide["start"], slide["end"]
    while start > 0 and source[start - 1] in " \t":
        start -= 1
    while end < len(source) and source[end] in "\n \t":
        end += 1
    if end == len(source):
        while start > 0 and source[start - 1] in "\n \t":
            start -= 1
        return _deck_replace(source, start, end, "\n")
    return _deck_replace(source, start, end, "")


def _deck_set_notes(deck, index, notes):
    slide, source = deck["slides"][index], deck["source"]
    trimmed = (notes or "").strip()
    lines = [htmllib.escape(l.strip(), quote=False) for l in trimmed.split("\n") if l.strip()]
    body = "<br>\n".join(lines)
    if slide["notes_inner"]:
        a, b = slide["notes_inner"]
        if trimmed:
            return _deck_replace(source, a, b, body)
        before = source[slide["inner"][0] : a]
        open_at = before.lower().rfind("<aside")
        if open_at < 0:
            return _deck_replace(source, a, b, "")
        start = slide["inner"][0] + open_at
        while start > slide["inner"][0] and source[start - 1] in " \t":
            start -= 1
        if start > slide["inner"][0] and source[start - 1] == "\n":
            start -= 1
        found = re.compile("</aside>", re.I).search(source, b)
        close = found.start() if found else -1
        if close < 0:
            return source
        return _deck_replace(source, start, close + len("</aside>"), "")
    if not trimmed or not slide["complete"]:
        return source
    at = slide["inner"][1]
    while at > slide["inner"][0] and source[at - 1] in " \t":
        at -= 1
    line_start = at > slide["inner"][0] and source[at - 1] == "\n"
    aside = f'  <aside class="notes">{body}</aside>\n'
    return _deck_replace(source, at, at, ("" if line_start else "\n") + aside)


def _slide_html(html_text):
    """The model's slide as one <section class="slide">: as written when it is one, wrapped when it isn't."""
    text = (html_text or "").strip()
    if not text:
        return None
    deck = _parse_deck(text)
    if len(deck["slides"]) == 1 and deck["slides"][0]["complete"] and not text[: deck["slides"][0]["start"]].strip():
        return text
    if len(deck["slides"]) > 1:
        return None
    return f'<section class="slide pad stack">\n{text}\n</section>'


# MARK: - Sanitizing (as HTMLSanitizer and HTMLDeckCSS make the model's HTML safe to show)

DROPPED = {
    "script", "style", "iframe", "frame", "frameset", "object", "embed", "applet", "noscript", "template", "base",
    "meta", "link", "title", "head", "foreignobject", "math", "video", "audio", "source", "track", "canvas",
    "textarea", "select", "option", "button", "input", "dialog", "portal", "xmp", "noembed", "noframes", "param",
    "animate", "set", "animatemotion", "animatetransform", "discard",
}
UNWRAPPED = {"html", "body", "form", "fieldset", "legend", "label", "details", "summary", "font", "center", "marquee",
             "blink", "slot", "datalist", "output", "optgroup"}
VOID = {"area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}
CLOSES_P = {"address", "article", "aside", "blockquote", "details", "div", "dl", "fieldset", "figcaption", "figure",
            "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "main", "menu", "nav", "ol",
            "p", "pre", "section", "table", "ul"}
URL_ATTRIBUTES = {"href", "xlink:href", "src", "action", "formaction", "poster", "background", "ping", "lowsrc",
                  "dynsrc", "srcdoc", "srcset", "codebase", "data", "cite", "longdesc", "manifest", "icon", "usemap"}
RESERVED = {"data-lid", "contenteditable", "autofocus", "data-slide", "data-raster", "data-linda", "is", "nonce"}


def _safe_image(url):
    t = (url or "").strip()
    low = t.lower()
    if not t:
        return None
    if low.startswith("data:"):
        return t if low.startswith("data:image/") and not low.startswith("data:image/svg") else None
    if low.startswith("https://") or low.startswith("http://") or (t.startswith("/") and not t.startswith("//")):
        return t
    return None


def _css_urls(css):
    def repl(m):
        raw = m.group(1).strip().strip("\"'")
        safe = _safe_image(raw)
        return 'url("' + safe.replace('"', "%22").replace("(", "%28").replace(")", "%29") + '")' if safe else "none"

    return re.sub(r"url\(([^)]*)\)", repl, css, flags=re.I)


def _remove_at_rules(css, name):
    out, rest = [], css
    while True:
        m = re.search("@" + name, rest, re.I)
        if not m:
            break
        out.append(rest[: m.start()])
        i, depth, ended = m.end(), 0, False
        while i < len(rest):
            c = rest[i]
            if c == "{":
                depth += 1
            if c == "}":
                depth -= 1
                if depth <= 0:
                    i += 1
                    ended = True
                    break
            if c == ";" and depth == 0:
                i += 1
                ended = True
                break
            i += 1
        rest = rest[i:] if ended else ""
    return "".join(out) + rest


def _safe_css(css):
    text = css or ""
    for name in ("import", "font-face", "charset"):
        text = _remove_at_rules(text, name)
    text = _css_urls(text)
    return text.replace("</", "<\\/").replace("<!--", "")


def _safe_attribute(name, value, element):
    if not name or not name[0].isalpha() or not re.fullmatch(r"[\w:.-]+", name) or name.startswith("on") or name in RESERVED:
        return None
    if name == "style":
        return _css_urls(value).replace("</", "<\\/")
    if name in URL_ATTRIBUTES:
        if (element, name) in (("img", "src"), ("image", "href"), ("image", "xlink:href"), ("feimage", "href")):
            return _safe_image(value)
        if (element, name) == ("a", "href"):
            low = value.strip().lower()
            return value if low.startswith(("https://", "http://", "mailto:")) else None
        if name in ("href", "xlink:href"):
            return value if value.strip().startswith("#") else None
        return None
    if "url(" in value.lower() and not value.replace(" ", "").lower().startswith("url(#"):
        return _css_urls(value)
    if "javascript:" in value.lower():
        return None
    return value


def _start_tag(name, attributes):
    if not re.fullmatch(r"[\w:-]+", name):
        return None
    parts = []
    for attr, value in attributes:
        safe = _safe_attribute(attr, value, name)
        if safe is None:
            continue
        parts.append(attr if safe == "" and attr in ("reversed", "hidden", "open") else f'{attr}="{htmllib.escape(safe, quote=True)}"')
    if name == "img" and not any(a == "src" and _safe_attribute(a, v, name) for a, v in attributes):
        return None
    if name == "a":
        parts += ['target="_blank"', 'rel="noopener noreferrer"']
    return f"<{name}>" if not parts else f"<{name} {' '.join(parts)}>"


def _sanitize(html_text):
    """(safe HTML, CSS of <style> blocks found in it): no scripts, handlers, frames, forms or javascript: links."""
    tokens = _tokenize(html_text)
    out, css, stack, drop = [], [], [], []
    for kind, s, e, name, attributes, self_closing in tokens:
        if drop:
            if kind == "end" and name == drop[-1]:
                drop.pop()
            elif kind == "start" and name == drop[-1] and not self_closing and name not in VOID and name not in RAW_TEXT:
                drop.append(name)
            continue
        if kind == "text":
            out.append(htmllib.escape(htmllib.unescape(html_text[s:e]), quote=False))
        elif kind == "raw":
            if name == "style":
                css.append(_safe_css(html_text[s:e]))
        elif kind == "end":
            if name in stack:
                while stack:
                    top = stack.pop()
                    out.append(f"</{top}>")
                    if top == name:
                        break
        elif kind == "start":
            if name == "style":
                continue
            if name in DROPPED:
                if not self_closing and name not in VOID and name not in RAW_TEXT:
                    drop.append(name)
                continue
            if name in CLOSES_P and "p" in stack:
                while stack:
                    top = stack.pop()
                    out.append(f"</{top}>")
                    if top == "p":
                        break
            if name in UNWRAPPED:
                continue
            tag = _start_tag(name, attributes)
            if tag is None:
                continue
            out.append(tag)
            if not self_closing and name not in VOID:
                stack.append(name)
            elif self_closing and name not in VOID:
                out.append(f"</{name}>")
    while stack:
        out.append(f"</{stack.pop()}>")
    return "".join(out), "\n".join(css)


# MARK: - Themes (mirroring HTMLDeckTheme and the document themes, from DATA)

SLIDE_ALIASES = {
    "default": "linda", "light": "linda", "auto": "linda", "system": "linda", "dark": "slate", "night": "midnight",
    "navy": "midnight", "minimal": "mono", "monochrome": "mono", "bw": "mono", "editorial": "paper", "sepia": "paper",
    "green": "forest", "blue": "ocean", "warm": "sunset", "purple": "lavender", "violet": "lavender", "fire": "ember",
}
DOC_ALIASES = {
    "default": "linda", "light": "linda", "auto": "linda", "system": "linda", "plain": "linda",
    "business": "report", "corporate": "report", "professional": "report",
    "serif": "editorial", "magazine": "editorial", "essay": "editorial", "literary": "editorial",
    "minimal": "memo", "letter": "memo", "monochrome": "memo",
    "docs": "technical", "engineering": "technical", "code": "technical", "spec": "technical",
    "paper": "academic", "scholarly": "academic", "thesis": "academic", "research": "academic",
    "cozy": "warm", "cream": "warm", "friendly": "warm",
    "night": "dark", "midnight": "dark", "black": "dark",
}


def _hex_rgb(value):
    t = _clean(value).lower().lstrip("#")
    if re.fullmatch(r"[0-9a-f]{3}", t):
        t = "".join(c * 2 for c in t)
    if not re.fullmatch(r"[0-9a-f]{6}([0-9a-f]{2})?", t):
        return None
    return tuple(int(t[i : i + 2], 16) / 255 for i in (0, 2, 4))


def _lum(rgb):
    def ch(c):
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (ch(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def _contrast_ratio(a, b):
    la, lb = _lum(a), _lum(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)


def _rgba(value, alpha):
    rgb = _hex_rgb(value)
    if not rgb:
        return value
    return "rgba(%d, %d, %d, %.3f)" % (round(rgb[0] * 255), round(rgb[1] * 255), round(rgb[2] * 255), alpha)


def _saved_theme(settings_ui, kind, name):
    library = (settings_ui or {}).get(SETTINGS_KEY) or {}
    themes = [t for t in (library.get(kind) or []) if isinstance(t, dict)]
    if not name:
        name = (library.get("default") or {}).get(kind) or ""
    if not name:
        return None
    slug = _slug(name)
    return next((t for t in themes if t.get("id") == slug or _slug(t.get("name") or "") == slug), None)


def _slide_theme_css(fields, settings_ui=None):
    """The :root rule with a deck's theme variables: its built-in theme (or saved theme, or default theme), then the
    front matter's own tokens."""
    presets = DATA.get("slide_presets") or {}
    name = _clean(fields.get("theme")).lower()
    tokens = {}
    preset = SLIDE_ALIASES.get(name, name)
    if preset not in presets:
        saved = _saved_theme(settings_ui, "slides", fields.get("theme"))
        if saved:
            tokens.update({k: v for k, v in (saved.get("tokens") or {}).items()})
            preset = SLIDE_ALIASES.get(tokens.get("base", "linda"), tokens.get("base", "linda"))
        else:
            preset = "linda"
    for key in ("background", "text", "muted", "accent", "accent2", "surface", "font", "body-font", "corners", "density"):
        if _clean(fields.get(key)):
            tokens[key] = _clean(fields.get(key))
    variables = dict(presets.get(preset) or presets.get("linda") or {})
    background = tokens.get("background")
    if background:
        low = background.lower()
        if low.startswith("image:") or low.startswith("http"):
            url = background[6:].strip() if low.startswith("image:") else background
            if _safe_image(url):
                variables["--bg-fill"] = 'linear-gradient(rgba(0,0,0,0.55), rgba(0,0,0,0.55)), url("%s") center / cover no-repeat' % url.replace('"', "%22")
                variables["--bg"] = "#3A3A3A"
        elif "gradient" in low:
            colors = re.findall(r"#[0-9a-fA-F]{3,8}", background)
            angle = re.search(r"(-?\d+(?:\.\d+)?)\s*(?:deg)?\s*\)?\s*$", background.replace(")", ""))
            if len(colors) >= 2:
                variables["--bg-fill"] = "linear-gradient(%sdeg, %s)" % (angle.group(1) if angle else "180", ", ".join(colors))
                variables["--bg"] = colors[0]
        elif _hex_rgb(background):
            variables["--bg"] = variables["--bg-fill"] = "#" + _clean(background).lstrip("#")
    for key in ("text", "muted", "accent", "accent2", "surface"):
        if _hex_rgb(tokens.get(key)):
            variables["--" + key] = "#" + _clean(tokens[key]).lstrip("#")
    if background or tokens.get("text"):
        variables["--hairline"] = _rgba(variables.get("--text", "#191919"), 0.14)
    accent = _hex_rgb(variables.get("--accent", ""))
    if accent:
        white, black = (1, 1, 1), (0.067, 0.067, 0.067)
        variables["--on-accent"] = "#FFFFFF" if _contrast_ratio(white, accent) >= _contrast_ratio(black, accent) * 0.82 else "#111111"
        variables["--accent-soft"] = _rgba(variables["--accent"], 0.14)
    fonts = DATA.get("fonts") or {}
    for key, var in (("font", "--font-heading"), ("body-font", "--font-body")):
        face = re.sub(r"[^a-z-]", "", _clean(tokens.get(key)).lower())
        if face in fonts:
            variables[var] = fonts[face]
    corners = (DATA.get("corners") or {}).get(_clean(tokens.get("corners")).lower())
    if corners:
        variables["--radius-sm"], variables["--radius"], variables["--radius-lg"] = corners
    density = (DATA.get("density") or {}).get(_clean(tokens.get("density")).lower())
    if density:
        variables.update(density)
    bg = _hex_rgb(variables.get("--bg", "#FFFFFF")) or (1, 1, 1)
    scheme = "dark" if _lum(bg) < 0.18 else "light"
    return ":root {\n  color-scheme: %s;\n%s\n}" % (scheme, "\n".join(f"  {k}: {v};" for k, v in variables.items()))


def _doc_theme(fields, settings_ui=None):
    presets = DATA.get("doc_presets") or {}
    name = _clean(fields.get("theme")).lower()
    preset = DOC_ALIASES.get(name, name)
    tokens = {}
    if preset not in presets:
        saved = _saved_theme(settings_ui, "docs", fields.get("theme"))
        if saved:
            tokens.update(saved.get("tokens") or {})
            preset = DOC_ALIASES.get(tokens.get("base", "linda"), tokens.get("base", "linda"))
        else:
            preset = "linda"
    for key in ("background", "text", "muted", "accent", "surface", "font", "body-font", "measure", "heading-style"):
        if _clean(fields.get(key)):
            tokens[key] = _clean(fields.get(key))
    theme = dict(presets.get(preset) or presets.get("linda") or {
        "background": "#FFFFFF", "text": "#191919", "muted": "#6B6B6B", "accent": "#2F4B6E", "surface": "#F4F4F2",
        "hairline": "#E3E3E0", "heading_font": "-apple-system, Helvetica, Arial, sans-serif",
        "body_font": "-apple-system, Helvetica, Arial, sans-serif", "measure": 720, "heading_style": "plain",
    })
    for key in ("background", "text", "muted", "accent", "surface"):
        if _hex_rgb(tokens.get(key)):
            theme[key] = "#" + _clean(tokens[key]).lstrip("#")
    if tokens.get("background") or tokens.get("text"):
        theme["hairline"] = _rgba(theme["text"], 0.14)
    fonts = DATA.get("fonts") or {}
    for key, slot in (("font", "heading_font"), ("body-font", "body_font")):
        face = re.sub(r"[^a-z-]", "", _clean(tokens.get(key)).lower())
        if face in fonts:
            theme[slot] = fonts[face]
    measure = _clean(tokens.get("measure")).lower()
    if measure in ("narrow", "normal", "wide"):
        theme["measure"] = {"narrow": 600, "normal": 720, "wide": 880}[measure]
    style = _clean(tokens.get("heading-style")).lower()
    if style in ("plain", "rule", "accent-bar", "caps"):
        theme["heading_style"] = style
    return theme


# MARK: - Pages for any browser (the Rich UI embed Open WebUI shows inline)

EMBED_SCRIPT = """
(function () {
  function post() {
    var h = Math.ceil(document.documentElement.getBoundingClientRect().height);
    try { parent.postMessage({ type: 'iframe:height', height: h }, '*'); } catch (e) {}
  }
  window.lindaPost = post;
  window.addEventListener('load', post);
  window.addEventListener('resize', post);
  if (window.ResizeObserver) new ResizeObserver(post).observe(document.documentElement);
  var deck = document.querySelector('.viewer');
  if (deck) {
    var slides = [].slice.call(deck.querySelectorAll('.deck > .slide')), index = 0;
    var counter = document.getElementById('counter');
    function fit() {
      var f = deck.clientWidth / 1280;
      if (document.fullscreenElement === deck) f = Math.min(window.innerWidth / 1280, window.innerHeight / 720);
      deck.style.setProperty('--fit', String(f));
    }
    function go(n) {
      if (!slides.length) return;
      index = Math.max(0, Math.min(slides.length - 1, n));
      slides.forEach(function (s, k) { s.classList.toggle('current', k === index); });
      counter.textContent = (index + 1) + ' / ' + slides.length;
    }
    document.getElementById('prev').addEventListener('click', function () { go(index - 1); });
    document.getElementById('next').addEventListener('click', function () { go(index + 1); });
    var full = document.getElementById('full');
    if (!document.fullscreenEnabled) { full.style.display = 'none'; }
    full.addEventListener('click', function () { if (deck.requestFullscreen) deck.requestFullscreen(); });
    document.addEventListener('fullscreenchange', fit);
    deck.addEventListener('click', function (e) {
      if (e.target.closest('a')) return;
      var r = deck.getBoundingClientRect();
      go(e.clientX - r.left < r.width / 3 ? index - 1 : index + 1);
    });
    window.addEventListener('keydown', function (e) {
      var k = e.key;
      if (k === 'ArrowRight' || k === ' ' || k === 'PageDown') { go(index + 1); e.preventDefault(); }
      else if (k === 'ArrowLeft' || k === 'PageUp') { go(index - 1); e.preventDefault(); }
    });
    window.addEventListener('resize', fit);
    if (window.ResizeObserver) new ResizeObserver(fit).observe(deck);
    fit(); go(0);
  }
  var more = document.getElementById('more');
  if (more) {
    var page = document.querySelector('.page');
    if (page.scrollHeight <= page.clientHeight + 4) { more.style.display = 'none'; page.classList.add('open'); }
    more.addEventListener('click', function () {
      page.classList.toggle('open');
      more.textContent = page.classList.contains('open') ? 'Show less' : 'Show all';
      post();
    });
  }
  var save = document.getElementById('save');
  if (save) {
    save.addEventListener('click', function () {
      var bin = atob(save.getAttribute('data-page'));
      var bytes = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      var blob = new Blob([bytes], { type: 'text/html' });
      var a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = save.getAttribute('data-name');
      document.body.appendChild(a); a.click(); a.remove();
    });
  }
})();
"""

CHROME_CSS = """
html, body { margin: 0; padding: 0; background: transparent; }
.chrome { font: 13px/1.4 -apple-system, "Segoe UI", "Helvetica Neue", Arial, sans-serif; color: #444;
  display: flex; align-items: center; gap: 8px; padding: 8px 2px 2px; }
.chrome .name { font-weight: 600; color: #222; flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.chrome button { font: inherit; border: 1px solid rgba(0,0,0,0.14); background: rgba(255,255,255,0.9); color: #333;
  border-radius: 8px; padding: 3px 10px; cursor: pointer; }
.chrome button:hover { background: #fff; }
.chrome .count { font-variant-numeric: tabular-nums; color: #777; min-width: 52px; text-align: center; }
@media (prefers-color-scheme: dark) {
  .chrome { color: #bbb; } .chrome .name { color: #eee; }
  .chrome button { background: rgba(255,255,255,0.08); color: #ddd; border-color: rgba(255,255,255,0.18); }
}
"""


def _script_hash(script):
    return "'sha256-" + base64.b64encode(hashlib.sha256(script.encode("utf-8")).digest()).decode() + "'"


def _standalone_deck(deck, title, settings_ui=None):
    """The deck as one page that opens in any browser (HTMLDeckStandalone.template, filled the same way)."""
    template = DATA.get("standalone_template") or ""
    script = DATA.get("standalone_script") or ""
    if not template:
        return ""
    slides_html, slide_css = _slide_sections(deck)
    deck_css = "\n".join([_safe_css(deck["css"])] + [c for c in slide_css if c])
    values = {
        "{{TITLE}}": htmllib.escape(title or "Slides", quote=False), "{{SCRIPT_HASH}}": _script_hash(script),
        "{{THEME_CSS}}": _slide_theme_css(deck["fields"], settings_ui), "{{UTILITIES_CSS}}": DATA.get("utilities") or "",
        "{{DECK_CSS}}": deck_css, "{{SLIDES}}": slides_html,
    }
    return re.sub(r"\{\{[A-Z_]+\}\}", lambda m: values.get(m.group(0), m.group(0)), template)


def _slide_sections(deck, first_current=True):
    out, css = [], []
    for slide in deck["slides"]:
        inner, found_css = _sanitize(deck["source"][slide["inner"][0] : slide["inner"][1]])
        attributes = [(k, v) for k, v in slide["attributes"] if k not in ("class", "data-slide")]
        classes = ["slide"] + [c for c in slide["classes"] if c != "slide" and re.fullmatch(r"[\w-]+", c)]
        if first_current and slide["index"] == 0:
            classes.append("current")
        tag = _start_tag("section", [("class", " ".join(classes))] + attributes) or '<section class="slide">'
        out.append(tag.replace("<section", f'<section data-slide="{slide["index"]}"', 1) + inner + "</section>")
        css.append(found_css)
    return "\n".join(out), css


def _deck_page(text, title, settings_ui=None):
    """The inline page for a deck: its slides scaled to the chat's width, with arrows, a counter, full screen and a
    download of the standalone page."""
    deck = _parse_deck(text)
    slides_html, slide_css = _slide_sections(deck)
    deck_css = "\n".join([_safe_css(deck["css"])] + [c for c in slide_css if c])
    standalone = _standalone_deck(deck, title, settings_ui)
    name = (_slug(title) or "slides") + ".html"
    viewer_css = """
.viewer { position: relative; width: 100%; aspect-ratio: 16 / 9; overflow: hidden; border-radius: 12px;
  background: #0d0d0f; cursor: pointer; }
.viewer:fullscreen { border-radius: 0; aspect-ratio: auto; width: 100vw; height: 100vh; }
.viewer .deck { position: absolute; inset: 0; }
.viewer .deck > .slide { position: absolute; left: 50%; top: 50%; display: none;
  transform: translate(-50%, -50%) scale(var(--fit, 0.5)); transform-origin: center center; }
.viewer .deck > .slide.current { display: block; }
"""
    script = EMBED_SCRIPT
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src * data: blob:; style-src 'unsafe-inline'; script-src {_script_hash(script)}; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
<title>{htmllib.escape(title or "Slides", quote=False)}</title>
<style>{_slide_theme_css(deck["fields"], settings_ui)}</style>
<style>{DATA.get("utilities") or ""}</style>
<style>{deck_css}</style>
<style>{CHROME_CSS}{viewer_css}</style>
</head><body>
<div class="viewer" id="viewer"><main class="deck">
{slides_html}
</main></div>
<div class="chrome"><span class="name">{htmllib.escape(title or "Slides", quote=False)}</span>
<button id="prev" aria-label="Previous slide">&#8249;</button><span class="count" id="counter"></span><button id="next" aria-label="Next slide">&#8250;</button>
<button id="full">Full screen</button><button id="save" data-name="{htmllib.escape(name)}" data-page="{base64.b64encode(standalone.encode("utf-8")).decode()}">Download</button></div>
<script>{script}</script>
</body></html>"""


def _markdown_html(text):
    """A document's Markdown as HTML (Python-Markdown when the server has it), pending sections as quiet blocks."""

    def pending(m):
        intent = htmllib.escape(m.group(1).strip(), quote=False)
        return f'\n\n<div class="pending"><span class="pulse"></span>Writing{": " + intent if intent else ""}…</div>\n\n'

    text = PENDING.sub(pending, text)
    text = re.sub(r"<!--\s*page-?break\s*-->", "", text, flags=re.I)

    def chart(m):
        try:
            spec = json.loads(m.group(1))
        except Exception:
            return m.group(0)
        head = "".join(f"<th>{htmllib.escape(str(s.get('name', '')))}</th>" for s in spec.get("series") or [])
        rows = []
        for n, x in enumerate(spec.get("x") or []):
            cells = "".join(
                f"<td class=\"num\">{htmllib.escape(str((s.get('values') or [None] * (n + 1))[n] if n < len(s.get('values') or []) else ''))}</td>"
                for s in spec.get("series") or [])
            rows.append(f"<tr><td>{htmllib.escape(str(x))}</td>{cells}</tr>")
        caption = htmllib.escape(spec.get("title") or "Chart")
        return f'\n\n<figure class="chart"><figcaption>{caption}</figcaption><table><thead><tr><th></th>{head}</tr></thead><tbody>{"".join(rows)}</tbody></table></figure>\n\n'

    text = re.sub(r"^```chart[ \t]*\n(.*?)\n```[ \t]*$", chart, text, flags=re.S | re.M)
    try:
        import markdown

        body = markdown.markdown(text, extensions=["extra", "sane_lists"], output_format="html")
    except Exception:
        body = _tiny_markdown(text)
    # Callouts: a quote starting with [!NOTE], [!TIP], [!IMPORTANT], [!WARNING] or [!CAUTION].
    body = re.sub(
        r"<blockquote>\s*<p>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*",
        lambda m: f'<blockquote class="callout {m.group(1).lower()}"><p><strong>{m.group(1).title()}</strong><br>',
        body,
    )
    return body


def _tiny_markdown(text):
    out, para = [], []

    def inline(s):
        s = htmllib.escape(s, quote=False)
        s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
        s = re.sub(r"\*(.+?)\*", r"<em>\1</em>", s)
        s = re.sub(r"`(.+?)`", r"<code>\1</code>", s)
        return s

    def flush():
        if para:
            out.append("<p>" + inline(" ".join(para)) + "</p>")
            para.clear()

    for line in text.split("\n"):
        m = re.match(r"^(#{1,6})\s+(.*)$", line)
        if m:
            flush()
            out.append(f"<h{len(m.group(1))}>{inline(m.group(2))}</h{len(m.group(1))}>")
        elif line.strip().startswith("<div class=\"pending\""):
            flush()
            out.append(line)
        elif not line.strip():
            flush()
        else:
            para.append(line.strip())
    flush()
    return "\n".join(out)


def _doc_page(text, title, settings_ui=None):
    """The inline page for a document: its Markdown as a themed article, cut to a preview height with Show all."""
    source = _normalize_newlines(text)
    length, fields = _front_matter(source)
    body_md = source[length:]
    theme = _doc_theme(fields, settings_ui)
    cover = ""
    if (fields.get("cover") or "").lower() in ("true", "yes", "1"):
        cover_title = fields.get("title") or title
        first = re.match(r"\s*#\s+(.+)\n", body_md)
        if first and not fields.get("title"):
            body_md = body_md[first.end() :]
        parts = [f"<h1>{htmllib.escape(cover_title, quote=False)}</h1>"]
        if fields.get("subtitle"):
            parts.append(f'<p class="subtitle">{htmllib.escape(fields["subtitle"], quote=False)}</p>')
        meta = " · ".join(htmllib.escape(fields[k], quote=False) for k in ("author", "date") if fields.get(k))
        if meta:
            parts.append(f'<p class="meta">{meta}</p>')
        cover = '<header class="cover">' + "".join(parts) + "</header>"
    article, found_css = _sanitize(_markdown_html(body_md))
    heading_css = {
        "rule": "h1, h2 { padding-bottom: 0.3em; border-bottom: 1px solid var(--hairline); }",
        "accent-bar": "h1, h2 { border-left: 4px solid var(--accent); padding-left: 0.5em; }",
        "caps": "h2, h3 { text-transform: uppercase; letter-spacing: 0.06em; font-size: 0.95em; }",
    }.get(theme.get("heading_style"), "")
    css = f"""
:root {{ --bg: {theme["background"]}; --text: {theme["text"]}; --muted: {theme["muted"]}; --accent: {theme["accent"]};
  --surface: {theme["surface"]}; --hairline: {theme["hairline"]}; --font-heading: {theme["heading_font"]};
  --font-body: {theme["body_font"]}; --measure: {int(theme.get("measure") or 720)}px; }}
.page {{ background: var(--bg); color: var(--text); font-family: var(--font-body); font-size: 16px; line-height: 1.6;
  border-radius: 12px; border: 1px solid var(--hairline); padding: 40px 48px; max-height: 560px; overflow: hidden;
  position: relative; }}
.page.open {{ max-height: none; }}
.page:not(.open)::after {{ content: ""; position: absolute; left: 0; right: 0; bottom: 0; height: 90px;
  background: linear-gradient(transparent, var(--bg)); }}
.page > .inner {{ max-width: var(--measure); margin: 0 auto; }}
h1, h2, h3, h4, h5, h6 {{ font-family: var(--font-heading); line-height: 1.25; margin: 1.4em 0 0.5em; font-weight: 650; }}
h1 {{ font-size: 2em; margin-top: 0.2em; }} h2 {{ font-size: 1.45em; }} h3 {{ font-size: 1.2em; }}
{heading_css}
p, ul, ol, table, pre, blockquote, figure {{ margin: 0 0 1em; }}
a {{ color: var(--accent); }}
code {{ font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace; font-size: 0.88em; background: var(--surface);
  padding: 0.1em 0.35em; border-radius: 5px; }}
pre {{ background: var(--surface); padding: 14px 18px; border-radius: 10px; overflow-x: auto; }}
pre code {{ background: none; padding: 0; }}
blockquote {{ border-left: 3px solid var(--accent); padding: 0.2em 1em; color: var(--muted); }}
blockquote.callout {{ color: var(--text); background: var(--surface); border-radius: 6px; }}
blockquote.warning, blockquote.caution {{ border-color: #D64545; }} blockquote.tip {{ border-color: #2E9F6B; }}
table {{ border-collapse: collapse; width: 100%; font-size: 0.95em; display: block; overflow-x: auto; }}
th, td {{ text-align: left; padding: 8px 12px; border-bottom: 1px solid var(--hairline); }}
th {{ background: var(--surface); font-weight: 600; }} td.num {{ text-align: right; font-variant-numeric: tabular-nums; }}
img {{ max-width: 100%; height: auto; border-radius: 8px; }}
hr {{ border: 0; border-top: 1px solid var(--hairline); margin: 2em 0; }}
figure.chart figcaption {{ font-weight: 600; margin-bottom: 0.4em; }}
.cover {{ padding: 40px 0 32px; margin-bottom: 28px; border-bottom: 1px solid var(--hairline); }}
.cover h1 {{ font-size: 2.6em; margin: 0 0 0.2em; }} .cover .subtitle {{ font-size: 1.25em; color: var(--muted); }}
.cover .meta {{ color: var(--muted); font-size: 0.95em; }}
.pending {{ display: flex; align-items: center; gap: 10px; color: var(--muted); font-style: italic; padding: 14px 16px;
  margin: 0 0 1em; border: 1px dashed var(--hairline); border-radius: 10px; }}
.pending .pulse {{ width: 8px; height: 8px; border-radius: 50%; background: var(--accent); opacity: 0.6; }}
"""
    script = EMBED_SCRIPT
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src * data: blob:; style-src 'unsafe-inline'; script-src {_script_hash(script)}; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
<title>{htmllib.escape(title or "Document", quote=False)}</title>
<style>{css}{CHROME_CSS}</style>
<style>{_safe_css(found_css)}</style>
</head><body>
<div class="page"><div class="inner">{cover}{article}</div></div>
<div class="chrome"><span class="name">{htmllib.escape(title or "Document", quote=False)}</span><button id="more">Show all</button></div>
<script>{script}</script>
</body></html>"""


def _page(kind, text, title, settings_ui=None):
    if kind == "slides" and _is_html_deck(text):
        return _deck_page(text, title, settings_ui)
    return _doc_page(text, title, settings_ui)


# MARK: - The chat's documents on this branch


def _build(path, current_id, store, edits, live):
    """Each document on the branch ending at `current_id`, with its versions in order: {id, kind, versions:
    [{id, number, title, content, by, message}]}. `live` is the current reply's messages so far (its rounds before
    this call), which the database doesn't have yet."""
    stored = {v.get("id"): v for v in store.get("versions") or [] if isinstance(v, dict) and v.get("id")}
    after = {}
    for e in edits:
        if isinstance(e, dict) and e.get("id") and e.get("basedOn"):
            after.setdefault(e["basedOn"], []).append(e)
    for key in after:
        after[key].sort(key=lambda e: e.get("date") or 0)
    docs, order, used = {}, [], set()

    def append(doc_id, version):
        doc = docs[doc_id]
        version["number"] = len(doc["versions"]) + 1
        doc["versions"].append(version)
        for e in after.get(version["id"], []):
            if e.get("documentId") != doc_id or e["id"] in used:
                continue
            used.add(e["id"])
            by = "converted" if e.get("origin") == "converted" else "person"
            append(doc_id, {"id": e["id"], "title": e.get("title") or version["title"], "content": e.get("content") or "",
                            "by": by, "message": None})

    def start(doc_id, kind):
        if doc_id not in docs:
            docs[doc_id] = {"id": doc_id, "kind": kind if kind in KINDS else "document", "versions": []}
            order.append(doc_id)

    def tag(message_id, index, block):
        attrs = block["attrs"]
        doc_id = (attrs.get("id") or "").strip()
        if not doc_id:
            return
        kind = (attrs.get("kind") or "").lower()
        previous = docs.get(doc_id)
        if previous is None:
            start(doc_id, kind)
        elif kind in KINDS:
            previous["kind"] = kind
        title = (attrs.get("title") or "").strip() or (previous["versions"][-1]["title"] if previous and previous["versions"] else "Untitled")
        append(doc_id, {"id": f"{message_id}-document-{index}", "title": title, "content": block["content"], "by": "model",
                        "message": message_id})

    def from_store(vid):
        version = stored.get(vid)
        if not version or vid in used:
            return
        used.add(vid)
        doc_id = version.get("doc")
        start(doc_id, version.get("kind") or "document")
        if version.get("kind") in KINDS:
            docs[doc_id]["kind"] = version["kind"]
        append(doc_id, {"id": vid, "title": version.get("title") or "Untitled", "content": version.get("content") or "",
                        "by": "model", "message": version.get("message")})

    def legacy(op, args, message_id, call_id):
        doc_id = (args.get("id") or "").strip()
        if not doc_id:
            return
        if op in ("create_document", "rewrite_document"):
            kind = (args.get("kind") or "").lower()
            previous = docs.get(doc_id)
            if previous is None:
                start(doc_id, kind)
            title = (args.get("title") or "").strip() or (previous["versions"][-1]["title"] if previous and previous["versions"] else "Untitled")
            append(doc_id, {"id": call_id, "title": title, "content": args.get("content") or "", "by": "model", "message": message_id})
        elif op == "edit_document" and doc_id in docs and docs[doc_id]["versions"]:
            previous = docs[doc_id]["versions"][-1]
            content = previous["content"]
            old, new = args.get("old_text") or "", args.get("new_text") or ""
            found = _find_passage(old, content)
            if found:
                content = content[: found[0]] + new + content[found[1] :]
            else:
                restyled = _replace_front_matter(old, new, content)
                if restyled is not None:
                    content = restyled
            append(doc_id, {"id": call_id, "title": (args.get("title") or "").strip() or previous["title"], "content": content,
                            "by": "model", "message": message_id})

    def walk(message):
        mid = message.get("id")
        items = message.get("output") if isinstance(message.get("output"), list) and message.get("output") else None
        index = 0
        if items is None:
            for block in _tag_blocks(_text(message.get("content"))):
                tag(mid, index, block)
                index += 1
            return
        outputs = {it.get("call_id"): _text(it.get("output")) for it in items if isinstance(it, dict) and it.get("type") == "function_call_output"}
        for n, item in enumerate(items):
            if not isinstance(item, dict):
                continue
            kind = item.get("type")
            if kind == "message":
                for block in _tag_blocks(_text(item.get("content"))):
                    tag(mid, index, block)
                    index += 1
            elif kind in ("function_call", "tool"):
                op = _op_name(item.get("name") or "")
                if not op:
                    continue
                call_id = item.get("call_id") or item.get("id") or f"{mid}-{n}"
                output = outputs.get(call_id)
                marker = _marker(output)
                if marker is not None:
                    if marker != "unchanged":
                        from_store(marker)
                    continue
                args = item.get("arguments")
                if isinstance(args, str):
                    try:
                        args = json.loads(args)
                    except Exception:
                        args = {}
                legacy(op, args if isinstance(args, dict) else {}, mid, call_id)

    for message in path:
        if message.get("role") == "assistant" and message.get("id") != current_id:
            walk(message)
    current = next((m for m in path if m.get("id") == current_id), None)
    if current is not None and isinstance(current.get("output"), list) and current.get("output"):
        walk(current)
    elif live:
        index = 0
        for message in live:
            role = message.get("role")
            if role == "assistant":
                for block in _tag_blocks(_text(message.get("content"))):
                    tag(current_id, index, block)
                    index += 1
            elif role == "tool":
                marker = _marker(_text(message.get("content")))
                if marker and marker != "unchanged":
                    from_store(marker)
    for version in store.get("versions") or []:
        if isinstance(version, dict) and version.get("message") == current_id:
            from_store(version.get("id"))
    return {doc_id: docs[doc_id] for doc_id in order if docs[doc_id]["versions"]}


def _path(messages, current_id):
    path, seen, mid = [], set(), current_id
    while mid and mid in messages and mid not in seen:
        seen.add(mid)
        path.append(messages[mid])
        mid = messages[mid].get("parentId")
    return list(reversed(path))


def _live_messages(messages):
    """The current reply's earlier rounds: what comes after the last user message."""
    if not isinstance(messages, list):
        return []
    last_user = max((n for n, m in enumerate(messages) if isinstance(m, dict) and m.get("role") == "user"), default=-1)
    return [m for m in messages[last_user + 1 :] if isinstance(m, dict)]


def _context_versions(messages):
    """The version of each document the system prompt showed the model (Linda's context gives each its version_id)."""
    seen = {}
    for message in messages or []:
        if isinstance(message, dict) and message.get("role") == "system":
            for m in re.finditer(r'<(?:current-)?document\s+id="([^"]+)"[^>]*?version_id="([^"]+)"', _text(message.get("content"))):
                seen[m.group(1)] = m.group(2)
    return seen


def _normalize_store(value):
    store = dict(value) if isinstance(value, dict) else {}
    store["version"] = 1
    store["versions"] = [v for v in store.get("versions") or [] if isinstance(v, dict)]
    store["reads"] = [r for r in store.get("reads") or [] if isinstance(r, dict)][-200:]
    store["comments"] = store.get("comments") if isinstance(store.get("comments"), dict) else {}
    return store


class _Context:
    """One call's view of the chat: its documents on this branch and what the model last saw of each."""

    def __init__(self, chat_id, message_id, chat, messages):
        self.chat_id = chat_id
        self.message_id = message_id
        data = chat or {}
        history = data.get("history") or {}
        self.messages_map = history.get("messages") or {}
        current = message_id if message_id in self.messages_map else history.get("currentId")
        self.path = _path(self.messages_map, current)
        self.path_ids = {m.get("id") for m in self.path} | {message_id}
        self.store = _normalize_store(data.get(STORE_KEY))
        self.edits = [e for e in data.get(EDITS_KEY) or [] if isinstance(e, dict)]
        self.docs = _build(self.path, message_id, self.store, self.edits, _live_messages(messages))
        self.context_seen = _context_versions(messages)

    def doc(self, doc_id):
        return self.docs.get((doc_id or "").strip())

    def seen_index(self, doc):
        """The newest version the model has seen: one it made, read through this tool, or was shown at the start."""
        versions = doc["versions"]
        reads = {r.get("version") for r in self.store["reads"] if r.get("doc") == doc["id"] and r.get("message") in self.path_ids}
        shown = self.context_seen.get(doc["id"])
        seen = 0
        for n, v in enumerate(versions):
            if v["by"] == "model" or v["id"] in reads or v["id"] == shown:
                seen = n
        return seen

    def changed_by_person_since(self, doc, seen):
        return any(v["by"] == "person" for v in doc["versions"][seen + 1 :])


async def _load(chat_id):
    from open_webui.models.chats import Chats

    chat = await _maybe(Chats.get_chat_by_id(chat_id))
    if chat is None:
        raise ValueError("this chat isn't saved on the server")
    return chat.chat or {}


async def _save(chat_id, change, key=STORE_KEY, normalize=_normalize_store):
    """Applies `change(value)` to one of the chat's keys (the tool's store by default) under the chat's lock, and
    returns what `change` returned."""
    from open_webui.models.chats import Chats

    transaction = getattr(Chats, "_chat_transaction", None)
    if transaction is not None:
        async with transaction(chat_id) as (_, row):
            if row is None:
                raise ValueError("this chat isn't saved on the server")
            data = dict(row.chat or {})
            # A copy: the row holds the stored object, and a change made inside it compares equal to itself, so
            # the commit wouldn't write it.
            value = normalize(copy.deepcopy(data.get(key)))
            result = change(value)
            data[key] = value
            row.chat = data
        return result
    chat = await _maybe(Chats.get_chat_by_id(chat_id))
    if chat is None:
        raise ValueError("this chat isn't saved on the server")
    value = normalize((chat.chat or {}).get(key))
    result = change(value)
    await _maybe(Chats.update_chat_by_id(chat_id, {key: value}))
    return result


def _normalize_comments(value):
    comments = dict(value) if isinstance(value, dict) else {}
    return {doc: [t for t in threads if isinstance(t, dict)] for doc, threads in comments.items() if isinstance(threads, list)}


def _model_name(model, metadata):
    for source in (model, (metadata or {}).get("model")):
        if isinstance(source, dict):
            name = " ".join(str(source.get("name") or "").split())
            if name:
                return name
    return "Linda"


def _excerpt(text, limit=MAX_TEXT):
    return text if len(text) <= limit else text[:limit] + "\n[…truncated]"


class Tools:
    def __init__(self):
        pass

    # MARK: Plumbing

    async def _context(self, __metadata__, __messages__, __chat_id__=None, __message_id__=None):
        meta = __metadata__ or {}
        chat_id = __chat_id__ or meta.get("chat_id")
        message_id = __message_id__ or meta.get("message_id")
        if not chat_id or str(chat_id).startswith("local:"):
            raise ValueError("artifacts need a saved chat (this one is temporary)")
        chat = await _load(chat_id)
        return _Context(chat_id, message_id, chat, __messages__)

    async def _record(self, ctx, doc, kind, title, content, op, summary, emitter, settings_ui=None, answering="", embed=True):
        """Stores a new version after the document's latest and returns the result for the model (with the page)."""
        previous = doc["versions"][-1] if doc and doc["versions"] else None
        version = {
            "id": "av-" + uuid.uuid4().hex[:10], "doc": doc["id"] if doc else None, "kind": kind, "title": title,
            "content": content, "message": ctx.message_id, "op": op, "based_on": previous["id"] if previous else None,
            "date": time.time(), "summary": summary,
        }
        if answering:
            version["answering"] = answering

        def change(store):
            store["versions"].append(version)

        if doc is None:
            raise ValueError("no document")
        await _save(ctx.chat_id, change)
        if emitter:
            try:
                await emitter({"type": "linda:artifact", "data": {"chat_id": ctx.chat_id, "version": version}})
            except Exception:
                pass
        number = len(doc["versions"]) + 1
        text = f"{summary} \"{doc['id']}\" is now version {number}. The user sees it in the side panel (in Linda) or inline. [artifact {version['id']}]"
        if not embed:
            return text
        try:
            from fastapi.responses import HTMLResponse

            page = _page(kind, content, title, settings_ui)
            return HTMLResponse(content=page, headers={"Content-Disposition": "inline"}), text
        except Exception:
            return text

    async def _read(self, ctx, doc):
        """Notes that the model has now seen the document's latest version."""
        latest = doc["versions"][-1]["id"]

        def change(store):
            store["reads"].append({"doc": doc["id"], "version": latest, "message": ctx.message_id, "date": time.time()})

        try:
            await _save(ctx.chat_id, change)
        except Exception:
            pass

    async def _settings_ui(self, __user__):
        try:
            from open_webui.models.users import Users

            user = await _maybe(Users.get_user_by_id((__user__ or {}).get("id")))
            settings = user.settings
            if hasattr(settings, "model_dump"):
                settings = settings.model_dump()
            return (settings or {}).get("ui") or {}
        except Exception:
            return {}

    @staticmethod
    def _failure(text):
        return f"Not applied: {text} [artifact unchanged]"

    def _missing(self, ctx, doc_id):
        have = ", ".join(f'"{d}"' for d in ctx.docs) or "none"
        return self._failure(f'this conversation has no document "{doc_id}" on this branch (documents: {have}).')

    async def _conflict_or_missing(self, ctx, doc, seen, what, current_text):
        """A failure for a target that isn't in the latest version: the person's change wins when they made it."""
        await self._read(ctx, doc)
        if ctx.changed_by_person_since(doc, seen):
            return self._failure(
                f"the user edited {what} in the panel after you last read it, so their version stands and your change wasn't made. "
                f"Here is the current text; change it only if the user still wants that:\n{current_text}")
        return None

    # MARK: Reading

    async def read_document(
        self, id: str, section: str = "", __metadata__: dict = None, __messages__: list = None,
        __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Read a document or deck as it stands now, the user's edits included. With no section: its outline (each heading with its id, a hash that changes when the section does, its length and whether it's still pending; for a deck, each slide's number and title). With section: that section's full text (a heading, its id, or for a deck a slide number), or "all" for the whole text. Read before editing a document you haven't seen in this conversation.
        :param id: The document's id.
        :param section: Empty for the outline; a section's heading or id, a slide number, or "all".
        """
        try:
            ctx = await self._context(__metadata__, __messages__, __chat_id__, __message_id__)
        except Exception as error:
            return self._failure(str(error))
        doc = ctx.doc(id)
        if doc is None:
            return self._missing(ctx, id)
        latest = doc["versions"][-1]
        text = _normalize_newlines(latest["content"])
        await self._read(ctx, doc)
        key = (section or "").strip()
        who = " (last edited by the user)" if latest["by"] == "person" else ""
        if not key:
            return _outline(text, doc["kind"], latest["title"], latest["number"]) + who + " [artifact unchanged]"
        if key.lower() in ("all", "*", "whole", "full"):
            return f'"{doc["id"]}" version {latest["number"]}{who}:\n{_excerpt(text)}\n[artifact unchanged]'
        if doc["kind"] == "slides" and _is_html_deck(text):
            deck = _parse_deck(text)
            if not re.fullmatch(r"\d+", key) or not 0 < int(key) <= len(deck["slides"]):
                return self._failure(f"slide \"{key}\" isn't a slide number from 1 to {len(deck['slides'])}.")
            s = deck["slides"][int(key) - 1]
            return f"Slide {key} of \"{doc['id']}\":\n{text[s['start']:s['end']]}\n[artifact unchanged]"
        found, matches = _match_section(_sections(text), key)
        if found is None:
            if matches:
                return self._failure(f'"{key}" matches several sections; use an id: ' + ", ".join(m["id"] for m in matches) + ".")
            return self._failure(f'there\'s no section "{key}". ' + _outline(text, doc["kind"], latest["title"], latest["number"]))
        return f"Section {found['id']} of \"{doc['id']}\" (hash {found['hash']}):\n{text[found['start']:found['end']].rstrip()}\n[artifact unchanged]"

    # MARK: Making

    async def create_document(
        self, id: str, title: str, content: str = "", sections: str = "", answering: str = "",
        __user__: dict = None, __metadata__: dict = None, __messages__: list = None, __event_emitter__=None,
        __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Make a document (Markdown) the user reads and edits in Linda's side panel. For a long document, give its title and pending sections first, then write each with replace_section, one call per section, in order: the user watches it fill in. For a short one, give the whole content (or write it between <document> tags in your reply, which streams). Using an id that exists makes a new version of that document.
        :param id: A short unique slug such as "q3-report".
        :param title: The document's title.
        :param content: The whole document in GitHub-flavored Markdown, starting with "# Title"; empty when giving sections.
        :param sections: The sections still to write, one per line as "Heading | what it will cover", each shown as a "writing…" placeholder until you fill it.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        try:
            ctx = await self._context(__metadata__, __messages__, __chat_id__, __message_id__)
        except Exception as error:
            return self._failure(str(error))
        doc_id = _slug(id) or _slug(title)
        if not doc_id:
            return self._failure("the id needs letters or digits.")
        title = " ".join((title or "").split()) or "Untitled"
        text = _normalize_newlines(content or "").strip()
        pending = []
        raw_sections = (sections or "").strip()
        if raw_sections.startswith("["):
            try:
                pending = [(str(s.get("heading") or s.get("title") or ""), str(s.get("intent") or s.get("about") or ""))
                           for s in json.loads(raw_sections) if isinstance(s, dict)]
            except Exception:
                return self._failure('sections isn\'t valid JSON; give one section per line as "Heading | what it covers".')
        else:
            for line in raw_sections.split("\n"):
                line = line.strip().lstrip("-*0123456789. ").strip()
                if line:
                    heading, _, intent = line.partition("|")
                    pending.append((heading.strip().lstrip("#").strip(), intent.strip()))
        pending = [(h, i) for h, i in pending if h]
        if not text and not pending:
            return self._failure("give the document's content, or its sections to write one by one.")
        fm, _ = _front_matter(text)
        if not re.match(r"\s*#\s", text[fm:]):
            text = (text[:fm] + f"# {title}\n\n" + text[fm:].lstrip("\n")).strip()
        for heading, intent in pending:
            text += f"\n\n## {heading}\n\n<!-- pending: {' '.join(intent.split()) or 'to write'} -->"
        text += "\n"
        doc = ctx.doc(doc_id) or {"id": doc_id, "kind": "document", "versions": []}
        verb = "Rewrote" if doc["versions"] else "Created"
        summary = f"{verb} the document" + (f" with {len(pending)} pending sections to fill with replace_section, in order." if pending else ".")
        return await self._record(ctx, doc, "document", title, text, "create_document", summary, __event_emitter__,
                                  await self._settings_ui(__user__), answering)

    async def create_deck(
        self, id: str, title: str, html: str, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Make an HTML slide deck the user presents, edits and exports (PDF, PowerPoint) from Linda's side panel, or replace a deck with the same id as a new version. {{DECK_GUIDE}}
        :param id: A short unique slug such as "series-a".
        :param title: The deck's title.
        :param html: The whole deck: front matter, one <style>, then one <section class="slide"> per slide.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        try:
            ctx = await self._context(__metadata__, __messages__, __chat_id__, __message_id__)
        except Exception as error:
            return self._failure(str(error))
        doc_id = _slug(id) or _slug(title)
        if not doc_id:
            return self._failure("the id needs letters or digits.")
        source = _normalize_newlines(html or "").strip()
        if not _is_html_deck(source):
            return self._failure('a deck is front matter, a <style> block, then <section class="slide"> elements; this has none.')
        deck = _parse_deck(source)
        if not deck["slides"] or not all(s["complete"] for s in deck["slides"]):
            return self._failure("every slide needs its closing </section>.")
        title = " ".join((title or "").split()) or deck["fields"].get("title") or "Slides"
        doc = ctx.doc(doc_id) or {"id": doc_id, "kind": "slides", "versions": []}
        verb = "Rewrote" if doc["versions"] else "Created"
        return await self._record(ctx, doc, "slides", title, source + "\n", "create_deck",
                                  f"{verb} the deck ({len(deck['slides'])} slides).", __event_emitter__,
                                  await self._settings_ui(__user__), answering)

    # MARK: Editing text

    async def edit_document(
        self, id: str, old_text: str, new_text: str, replace_all: bool = False, answering: str = "",
        __user__: dict = None, __metadata__: dict = None, __messages__: list = None, __event_emitter__=None,
        __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Replace a passage in a document or deck (its Markdown or HTML) with new text: to reword a phrase, fix a sentence or change a detail. Quote the passage exactly from the current text. To change a whole section use replace_section; a slide, replace_slide.
        :param id: The document's id.
        :param old_text: The exact text to replace, long enough to occur once.
        :param new_text: The text to put in its place (empty to delete it).
        :param replace_all: Replace every occurrence instead of requiring one.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        try:
            ctx = await self._context(__metadata__, __messages__, __chat_id__, __message_id__)
        except Exception as error:
            return self._failure(str(error))
        doc = ctx.doc(id)
        if doc is None:
            return self._missing(ctx, id)
        latest = doc["versions"][-1]
        content = _normalize_newlines(latest["content"])
        old = _normalize_newlines(old_text or "")
        new = _normalize_newlines(new_text or "")
        if not old.strip():
            return self._failure("old_text is empty; quote the passage to replace.")
        found = _find_passage(old, content)
        if found is None:
            restyled = _replace_front_matter(old, new, content)
            if restyled is not None:
                return await self._record(ctx, doc, doc["kind"], latest["title"], restyled, "edit_document",
                                          "Replaced the front matter.", __event_emitter__, await self._settings_ui(__user__), answering)
            seen = ctx.seen_index(doc)
            base = _normalize_newlines(doc["versions"][seen]["content"])
            near = _nearest_section(content, old)
            current = (near[1].strip() if near else _outline(content, doc["kind"], latest["title"], latest["number"]))
            if _find_passage(old, base) is not None:
                conflict = await self._conflict_or_missing(ctx, doc, seen, "that passage", current)
                if conflict:
                    return conflict
            await self._read(ctx, doc)
            where = f"The nearest section now reads:\n{current}" if near else f"The document's outline:\n{current}"
            return self._failure(f"that passage isn't in \"{doc['id']}\" (version {latest['number']}). {where}")
        count = _count_passage(old, content) if not content.count(old) else content.count(old)
        if count > 1 and not replace_all:
            return self._failure(f"that passage occurs {count} times; quote more of it so it's unique, or set replace_all.")
        if replace_all and count > 1:
            text, n = content, 0
            while True:
                hit = _find_passage(old, text[n:])
                if not hit:
                    break
                a, b = hit[0] + n, hit[1] + n
                text = text[:a] + new + text[b:]
                n = a + len(new)
            summary = f"Replaced {count} occurrences."
        else:
            text = content[: found[0]] + new + content[found[1] :]
            summary = "Edited a passage."
        return await self._record(ctx, doc, doc["kind"], latest["title"], text, "edit_document", summary,
                                  __event_emitter__, await self._settings_ui(__user__), answering)

    # MARK: Editing sections

    async def _section_edit(self, op, id, section, content, after, answering, user, metadata, messages, emitter, chat_id, message_id):
        try:
            ctx = await self._context(metadata, messages, chat_id, message_id)
        except Exception as error:
            return self._failure(str(error))
        doc = ctx.doc(id)
        if doc is None:
            return self._missing(ctx, id)
        latest = doc["versions"][-1]
        text = _normalize_newlines(latest["content"])
        if doc["kind"] == "slides":
            return self._failure(f'"{doc["id"]}" is a deck; use replace_slide, insert_slide or delete_slide.')
        sections = _sections(text)
        seen = ctx.seen_index(doc)
        base_text = _normalize_newlines(doc["versions"][seen]["content"])
        body = _normalize_newlines(content or "").strip()
        filled_pending = False

        def unknown(key, matches):
            if matches:
                return self._failure(f'"{key}" matches several sections; use an id: ' + ", ".join(m["id"] for m in matches) + ".")
            return None

        if op in ("replace_section", "delete_section"):
            target, matches = _match_section(sections, section)
            if target is None:
                ambiguous = unknown(section, matches)
                if ambiguous:
                    return ambiguous
                was, _ = _match_section(_sections(base_text), section)
                if was is not None:
                    conflict = await self._conflict_or_missing(ctx, doc, seen, f'the section "{section}" (it was removed or renamed)',
                                                               _outline(text, "document", latest["title"], latest["number"]))
                    if conflict:
                        return conflict
                await self._read(ctx, doc)
                return self._failure(f'there\'s no section "{section}". ' + _outline(text, "document", latest["title"], latest["number"]))
            current_section = text[target["start"] : target["end"]]
            was, _ = _match_section(_sections(base_text), target["id"])
            if was is not None and base_text[was["start"] : was["end"]].strip() != current_section.strip():
                conflict = await self._conflict_or_missing(ctx, doc, seen, f'the section "{target["title"]}"', current_section.strip())
                if conflict:
                    return conflict
            if op == "delete_section":
                before, rest = text[: target["start"]].rstrip("\n"), text[target["end"] :].lstrip("\n")
                new_text = (before + "\n\n" + rest if rest else before + "\n") if before else rest
                summary = f'Deleted the section "{target["title"]}".'
            else:
                if not body:
                    return self._failure("content is empty; to remove the section use delete_section.")
                filled_pending = target["pending"] is not None
                if not re.match(r"^#{1,6}\s", body):
                    heading = text[target["start"] : target["heading_end"]]
                    body = heading + "\n\n" + body
                tail = text[target["end"] :]
                new_text = text[: target["start"]] + body + ("\n\n" if tail.strip() else "\n") + tail.lstrip("\n")
                summary = (f'Wrote the section "{target["title"]}".' if filled_pending else f'Replaced the section "{target["title"]}".')
        else:  # insert_section
            if not body:
                return self._failure("content is empty.")
            if not re.match(r"^#{1,6}\s", body):
                return self._failure('content must start with its heading, such as "## Risks".')
            key = (after or "").strip()
            if key.lower() in ("start", "top", "beginning"):
                first = next((s for s in sections if s["level"] > 1), None) or (sections[1] if len(sections) > 1 else None)
                at = first["start"] if first else len(text)
                new_text = text[:at].rstrip("\n") + "\n\n" + body + "\n\n" + text[at:].lstrip("\n")
                summary = "Inserted a section at the start."
            elif key:
                target, matches = _match_section(sections, key)
                if target is None:
                    return unknown(key, matches) or self._failure(
                        f'there\'s no section "{key}" to insert after. ' + _outline(text, "document", latest["title"], latest["number"]))
                at = target["end"]
                new_text = text[:at].rstrip("\n") + "\n\n" + body + "\n\n" + text[at:].lstrip("\n")
                summary = f'Inserted a section after "{target["title"]}".'
            else:
                new_text = text.rstrip("\n") + "\n\n" + body + "\n"
                summary = "Added a section at the end."
            new_text = new_text.rstrip("\n") + "\n"
        still_pending = [s for s in _sections(new_text) if s["pending"] is not None]
        if still_pending:
            summary += f" Still to write: {', '.join(s['title'] for s in still_pending)}."
        embed = not (filled_pending and still_pending)
        return await self._record(ctx, doc, "document", latest["title"], new_text, op, summary, emitter,
                                  await self._settings_ui(user), answering, embed=embed)

    async def replace_section(
        self, id: str, section: str, content: str, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Replace a whole section of a document (its heading and everything under it, subsections included), or write a pending section. If the user changed that section since you last read it, their version stands and you get its current text instead.
        :param id: The document's id.
        :param section: The section's heading or id, from the outline.
        :param content: The new section in Markdown. Start with its heading to rename it; without one the heading stays.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._section_edit("replace_section", id, section, content, "", answering, __user__, __metadata__,
                                        __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def insert_section(
        self, id: str, content: str, after: str = "", answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Add a new section to a document: after a section (and its subsections), at the start, or at the end.
        :param id: The document's id.
        :param content: The new section in Markdown, starting with its heading (such as "## Risks").
        :param after: The heading or id of the section it follows; "start" to put it first; empty for the end.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._section_edit("insert_section", id, "", content, after, answering, __user__, __metadata__,
                                        __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def delete_section(
        self, id: str, section: str, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Delete a section of a document: its heading and everything under it.
        :param id: The document's id.
        :param section: The section's heading or id, from the outline.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._section_edit("delete_section", id, section, "", "", answering, __user__, __metadata__,
                                        __messages__, __event_emitter__, __chat_id__, __message_id__)

    # MARK: Editing slides

    async def _slide_edit(self, op, id, slide, html, after, to, notes, answering, user, metadata, messages, emitter, chat_id, message_id):
        try:
            ctx = await self._context(metadata, messages, chat_id, message_id)
        except Exception as error:
            return self._failure(str(error))
        doc = ctx.doc(id)
        if doc is None:
            return self._missing(ctx, id)
        latest = doc["versions"][-1]
        text = _normalize_newlines(latest["content"])
        if doc["kind"] != "slides":
            return self._failure(f'"{doc["id"]}" is a document, not a deck; use the section functions.')
        if not _is_html_deck(text):
            return self._failure(
                f'"{doc["id"]}" is in Linda\'s older Markdown slide format, which Linda turns into HTML when the user opens it. '
                "To change it now, make it again as an HTML deck with create_deck and the same id.")
        deck = _parse_deck(text)
        count = len(deck["slides"])

        def number(value, name, allow_zero=False):
            try:
                n = int(str(value).strip())
            except Exception:
                return None, self._failure(f"{name} must be a slide number from 1 to {count}.")
            if not (0 if allow_zero else 1) <= n <= count:
                return None, self._failure(f"{name} must be a slide number from {0 if allow_zero else 1} to {count}; the deck has {count} slides.")
            return n, None

        seen = ctx.seen_index(doc)
        base_deck = _parse_deck(_normalize_newlines(doc["versions"][seen]["content"]))

        async def check(n):
            """The person's version of slide n stands when they changed it since the model last read the deck."""
            if n - 1 < len(base_deck["slides"]):
                was = base_deck["slides"][n - 1]
                now = deck["slides"][n - 1]
                if base_deck["source"][was["start"] : was["end"]] != text[now["start"] : now["end"]]:
                    return await self._conflict_or_missing(ctx, doc, seen, f"slide {n}", text[now["start"] : now["end"]])
            return None

        if op == "replace_slide":
            n, error = number(slide, "slide")
            if error:
                return error
            conflict = await check(n)
            if conflict:
                return conflict
            new = _slide_html(html)
            if new is None:
                return self._failure('html must be one <section class="slide">…</section>; to add slides use insert_slide.')
            s = deck["slides"][n - 1]
            source = _deck_replace(text, s["start"], s["end"], new)
            summary = f"Replaced slide {n}."
        elif op == "insert_slide":
            new = _slide_html(html)
            if new is None:
                return self._failure('html must be one <section class="slide">…</section>; insert one slide per call.')
            position = count if str(after).strip() in ("", "-1", "end") else None
            if position is None:
                position, error = number(after, "after", allow_zero=True)
                if error:
                    return error
            source = _deck_insert(deck, new, position - 1)
            summary = f"Inserted a slide as slide {position + 1}."
        elif op == "delete_slide":
            n, error = number(slide, "slide")
            if error:
                return error
            if count == 1:
                return self._failure("a deck keeps at least one slide.")
            conflict = await check(n)
            if conflict:
                return conflict
            source = _deck_delete(deck, n - 1)
            summary = f"Deleted slide {n}."
        elif op == "move_slide":
            n, error = number(slide, "slide")
            if error:
                return error
            target, error = number(to, "to")
            if error:
                return error
            if n == target:
                return self._failure(f"slide {n} is already there.")
            s = deck["slides"][n - 1]
            piece = text[s["start"] : s["end"]]
            removed = _parse_deck(_deck_delete(deck, n - 1))
            source = _deck_insert(removed, piece, target - 2)
            summary = f"Moved slide {n} to {target}."
        else:  # set_notes
            n, error = number(slide, "slide")
            if error:
                return error
            source = _deck_set_notes(deck, n - 1, notes)
            summary = f"Set slide {n}'s speaker notes." if (notes or "").strip() else f"Removed slide {n}'s speaker notes."
        if source == text:
            return self._failure("that changes nothing.")
        return await self._record(ctx, doc, "slides", latest["title"], source, op, summary, emitter,
                                  await self._settings_ui(user), answering)

    async def replace_slide(
        self, id: str, slide: int, html: str, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Replace one slide of an HTML deck. If the user changed that slide since you last read the deck, their version stands and you get its current HTML instead.
        :param id: The deck's id.
        :param slide: The slide's number, from 1.
        :param html: The new slide: one <section class="slide …">…</section>.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._slide_edit("replace_slide", id, slide, html, "", "", "", answering, __user__, __metadata__,
                                      __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def insert_slide(
        self, id: str, html: str, after: int = -1, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Add a slide to an HTML deck.
        :param id: The deck's id.
        :param html: The new slide: one <section class="slide …">…</section>.
        :param after: The number of the slide it follows; 0 to make it the first; -1 (the default) for the end.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._slide_edit("insert_slide", id, "", html, after, "", "", answering, __user__, __metadata__,
                                      __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def delete_slide(
        self, id: str, slide: int, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Delete a slide from an HTML deck.
        :param id: The deck's id.
        :param slide: The slide's number, from 1.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._slide_edit("delete_slide", id, slide, "", "", "", "", answering, __user__, __metadata__,
                                      __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def move_slide(
        self, id: str, slide: int, to: int, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Move a slide of an HTML deck to another place.
        :param id: The deck's id.
        :param slide: The slide's number now, from 1.
        :param to: The number it should have afterwards.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._slide_edit("move_slide", id, slide, "", "", to, "", answering, __user__, __metadata__,
                                      __messages__, __event_emitter__, __chat_id__, __message_id__)

    async def set_notes(
        self, id: str, slide: int, notes: str, answering: str = "", __user__: dict = None, __metadata__: dict = None,
        __messages__: list = None, __event_emitter__=None, __chat_id__: str = None, __message_id__: str = None,
    ) -> str:
        """
        Set a slide's speaker notes (plain text, a line per paragraph); empty removes them.
        :param id: The deck's id.
        :param slide: The slide's number, from 1.
        :param notes: The notes.
        :param answering: When this change answers a comment of the user's, that thread's id; otherwise leave it empty.
        """
        return await self._slide_edit("set_notes", id, slide, "", "", "", notes, answering, __user__, __metadata__,
                                      __messages__, __event_emitter__, __chat_id__, __message_id__)

    # MARK: Comments

    def _chat_id(self, metadata, chat_id):
        chat_id = chat_id or (metadata or {}).get("chat_id")
        if not chat_id or str(chat_id).startswith("local:"):
            raise ValueError("comments need a saved chat (this one is temporary)")
        return chat_id

    async def list_comments(self, id: str = "", __metadata__: dict = None, __messages__: list = None, __chat_id__: str = None,
                            __message_id__: str = None) -> str:
        """
        List the user's comments on a document (or, with no id, on every document in this conversation): each open thread's id, the passage it's anchored to and its messages, oldest first, and how many are resolved.
        :param id: The document's id; empty for all of them.
        """
        try:
            chat_id = self._chat_id(__metadata__, __chat_id__)
            chat = await _load(chat_id)
        except Exception as error:
            return self._failure(str(error))
        comments = _normalize_comments(chat.get(COMMENTS_KEY))
        doc_id = (id or "").strip()
        docs = [doc_id] if doc_id else sorted(comments)
        lines, resolved = [], 0
        for doc in docs:
            for thread in sorted(comments.get(doc) or [], key=lambda t: t.get("created") or 0):
                if thread.get("deleted"):
                    continue
                if thread.get("resolved"):
                    resolved += 1
                    continue
                anchor = thread.get("anchor") or {}
                quote = " ".join(str(anchor.get("quote") or "").split())
                quote = quote if len(quote) <= 300 else quote[:300] + "…"
                lines.append(f'Thread {thread.get("id")} on "{doc}", on {"this part" if anchor.get("block") else "the passage"}: "{quote}"')
                for comment in thread.get("comments") or []:
                    if not isinstance(comment, dict):
                        continue
                    who = "User" if comment.get("author") != "model" else (comment.get("name") or "Linda") + " (you)"
                    lines.append(f"  - {who}: {comment.get('text') or ''}")
        where = f'"{doc_id}"' if doc_id else "the documents in this conversation"
        if not lines:
            text = f"There are no open comments on {where}."
        else:
            text = f"Open comments on {where} (answer one with reply_comment(thread_id, text); edit with answering set to its thread id):\n" + "\n".join(lines)
        if resolved:
            text += f"\n({resolved} resolved thread{'' if resolved == 1 else 's'} not shown.)"
        return text + " [artifact unchanged]"

    async def reply_comment(self, thread_id: str, text: str, __model__: dict = None, __metadata__: dict = None,
                            __messages__: list = None, __event_emitter__=None, __chat_id__: str = None,
                            __message_id__: str = None) -> str:
        """
        Answer in one of the user's comment threads on a document; the reply shows under their comment, and reopens the thread if it was resolved. When the comment asks for a change, make it first (with answering set to the thread's id), then reply saying what you did.
        :param thread_id: The thread's id ("thread-…"), from the message that sent you the comment or from list_comments.
        :param text: Your reply: a sentence or two.
        """
        reply = (text or "").strip()
        wanted = (thread_id or "").strip()
        if not wanted:
            return self._failure("give the thread's id (\"thread-…\").")
        if not reply:
            return self._failure("the reply is empty.")
        try:
            chat_id = self._chat_id(__metadata__, __chat_id__)
        except Exception as error:
            return self._failure(str(error))
        now = time.time()
        comment = {"id": "comment-" + str(uuid.uuid4()), "author": "model", "name": _model_name(__model__, __metadata__),
                   "text": reply, "date": now}

        def change(comments):
            for doc, threads in comments.items():
                for thread in threads:
                    if thread.get("id") != wanted:
                        continue
                    if thread.get("deleted"):
                        return "deleted", doc, None
                    thread["comments"] = [c for c in thread.get("comments") or [] if isinstance(c, dict)] + [comment]
                    thread["resolved"] = False
                    thread["updated"] = max(now, float(thread.get("updated") or 0) + 0.001)
                    return "ok", doc, copy.deepcopy(thread)
            return "missing", None, None

        try:
            status, doc, thread = await _save(chat_id, change, COMMENTS_KEY, _normalize_comments)
        except Exception as error:
            return self._failure(f"the reply couldn't be saved ({error}).")
        if status == "deleted":
            return self._failure(f"the user deleted thread {wanted}, so it takes no replies.")
        if status == "missing":
            return self._failure(f"there's no comment thread {wanted} in this conversation; list_comments gives the open ones.")
        if __event_emitter__:
            try:
                await __event_emitter__({"type": "linda:comment", "data": {"chat_id": chat_id, "doc": doc, "thread": thread}})
            except Exception:
                pass
        return f'Replied in thread {wanted} on "{doc}". The user sees your reply under their comment. [artifact unchanged]'

    # MARK: Saved themes

    async def save_theme(
        self, name: str, description: str = "", base: str = "", background: str = "", text: str = "", muted: str = "",
        accent: str = "", accent2: str = "", surface: str = "", font: str = "", body_font: str = "", corners: str = "",
        density: str = "", title_align: str = "", measure: str = "", heading_style: str = "", kind: str = "slides",
        __user__: dict = None,
    ) -> str:
        """
        Save a reusable slide or document theme in the user's Linda settings (they can make it their default in Settings > Slides or Settings > Docs), or replace one you saved before with the same name and kind (give every token again). Use it when the user wants a brand look, a custom palette or a house style to reuse; then put "theme: <its id>" in a deck's or document's front matter. Leave out any token to keep the base theme's.
        :param name: The theme's name, a few words such as "Acme Brand". Not a built-in theme's name.
        :param description: One line on what it's for or looks like.
        :param base: The built-in theme it starts from. Slides: linda, midnight, paper, forest, ocean, sunset, mono, ember, lavender or slate. Documents: linda, report, editorial, memo, technical, academic, warm or dark.
        :param background: A hex color such as "#0B1020"; for slides also "linear-gradient(#0B1020, #312E81, 135deg)" or "image: https://…".
        :param text: Hex color of the text; needs 4.5:1 contrast with the background.
        :param muted: Hex color of secondary text.
        :param accent: Hex color of titles' accent bars, numbers and highlights; needs 3:1 contrast with the background.
        :param accent2: Slides only: hex color of a second accent.
        :param surface: Hex color of cards, code blocks and table headers.
        :param font: Heading font: sans, serif, rounded, mono, avenir, helvetica, futura, gill-sans, optima, georgia, palatino, baskerville, charter or didot.
        :param body_font: Body font, from the same list.
        :param corners: Slides only: sharp, soft or round.
        :param density: Slides only: compact, comfortable or airy.
        :param title_align: Slides only: left or center.
        :param measure: Documents only: how wide the text runs, narrow, normal or wide.
        :param heading_style: Documents only: plain, rule (a line under top headings), accent-bar or caps.
        :param kind: "slides" (the default) for a deck theme, or "docs" for a document theme.
        """
        return await _themes.save(name, description, base, background, text, muted, accent, accent2, surface, font,
                                  body_font, corners, density, title_align, measure, heading_style, kind, __user__)

    async def delete_theme(self, name: str, kind: str = "slides", __user__: dict = None) -> str:
        """
        Delete a slide or document theme saved in the user's Linda settings. Only when the user asks; built-in themes can't be deleted.
        :param name: The saved theme's name or id.
        :param kind: "slides" (the default) or "docs".
        """
        return await _themes.delete(name, kind, __user__)


# MARK: - Saved themes (unchanged from Linda Documents)


class _Themes:
    BUILT_IN = {
        "linda": ("#FFFFFF", "#191919", "#2F4B6E"), "midnight": ("#0B1020", "#E8ECF7", "#7AA2FF"),
        "paper": ("#F6F1E7", "#2B2620", "#B5502D"), "forest": ("#12291F", "#EAF1EA", "#8BD49A"),
        "ocean": ("#F3F8FC", "#0D2436", "#0A6FB8"), "sunset": ("#FFF5EE", "#2D1B16", "#D24A12"),
        "mono": ("#FFFFFF", "#111111", "#111111"), "ember": ("#1B1311", "#F6EEE9", "#FF7A45"),
        "lavender": ("#F7F5FC", "#241E36", "#6A55D0"), "slate": ("#1E252F", "#E6EAF0", "#5CC8B8"),
    }
    DOC_BUILT_IN = {
        "linda": ("#FFFFFF", "#191919", "#2F4B6E"), "report": ("#FFFFFF", "#1B2430", "#1F5AA6"),
        "editorial": ("#FBF8F2", "#22201C", "#9E2B25"), "memo": ("#FFFFFF", "#111111", "#111111"),
        "technical": ("#FCFCFD", "#0F172A", "#0E7490"), "academic": ("#FFFFFF", "#1A1A1A", "#1D3A6E"),
        "warm": ("#FFF8F0", "#3A2A20", "#C2410C"), "dark": ("#16181D", "#E6E8EC", "#7DD3FC"),
    }
    SLIDE_ONLY = ("accent2", "corners", "density", "title_align")
    DOC_ONLY = ("measure", "heading_style")
    FONTS = ["sans", "serif", "rounded", "mono", "avenir", "helvetica", "futura", "gill-sans", "optima", "georgia",
             "palatino", "baskerville", "charter", "didot"]
    NAMED = {
        "white": "#FFFFFF", "black": "#000000", "gray": "#808080", "grey": "#808080", "red": "#E5484D",
        "orange": "#F76B15", "yellow": "#FFC53D", "green": "#30A46C", "teal": "#12A594", "blue": "#0090FF",
        "navy": "#1B2A4A", "indigo": "#3E63DD", "purple": "#8E4EC6", "pink": "#D6409F", "brown": "#8D6B4F",
    }

    def rgb(self, value):
        text = self.NAMED.get(_clean(value).lower(), _clean(value).lower())
        match = re.fullmatch(r"rgba?\(([^)]*)\)", text)
        if match:
            parts = [p for p in re.split(r"[\s,/]+", match.group(1)) if p]
            try:
                numbers = [float(p.rstrip("%")) for p in parts[:3]]
            except ValueError:
                return None
            return tuple(min(max(n / 255, 0), 1) for n in numbers) if len(numbers) == 3 else None
        return _hex_rgb(text)

    @staticmethod
    def hex(rgb):
        return "#" + "".join(f"{round(c * 255):02X}" for c in rgb)

    def background(self, value):
        text = _clean(value)
        lower = text.lower()
        if lower.startswith("image:") or lower.startswith("http://") or lower.startswith("https://"):
            url = text[6:].strip() if lower.startswith("image:") else text
            return ("image: " + url, []) if re.fullmatch(r"https?://\S+", url) else None
        if "gradient" in lower:
            inner = text[text.find("(") + 1 : text.rfind(")")] if "(" in text and ")" in text else ""
            colors, angle = [], None
            for part in [p.strip() for p in re.split(r",(?![^(]*\))", inner) if p.strip()]:
                rgb = self.rgb(part.split(" ")[0]) if not part.startswith("rgb") else self.rgb(part)
                if rgb:
                    colors.append(rgb)
                elif re.fullmatch(r"-?\d+(\.\d+)?(deg)?|to [a-z ]+", part.lower()):
                    angle = part
                else:
                    return None
            if len(colors) < 2:
                return None
            return "linear-gradient(" + ", ".join(self.hex(c) for c in colors) + (f", {angle}" if angle else "") + ")", colors
        rgb = self.rgb(text)
        return (self.hex(rgb), [rgb]) if rgb else None

    def font(self, value):
        key = re.sub(r"[^a-z]", "", _clean(value).lower())
        for font in self.FONTS:
            if key == font.replace("-", ""):
                return font
        return {"system": "sans", "newyork": "serif", "monospace": "mono", "avenirnext": "avenir",
                "helveticaneue": "helvetica", "gill": "gill-sans", "sfrounded": "rounded"}.get(key)

    async def load(self, user_id):
        from open_webui.models.users import Users

        user = await _maybe(Users.get_user_by_id(user_id))
        if user is None:
            raise ValueError("no such user")
        settings = user.settings
        if hasattr(settings, "model_dump"):
            settings = settings.model_dump()
        ui = dict((settings or {}).get("ui") or {})
        library = dict(ui.get(SETTINGS_KEY) or {})
        library.setdefault("version", 1)
        library["slides"] = [t for t in (library.get("slides") or []) if isinstance(t, dict)]
        library["docs"] = [t for t in (library.get("docs") or []) if isinstance(t, dict)]
        library["default"] = dict(library.get("default") or {})
        return ui, library

    async def store(self, user_id, ui, library):
        from open_webui.models.users import Users

        ui[SETTINGS_KEY] = library
        await _maybe(Users.update_user_settings_by_id(user_id, {"ui": ui}))

    @staticmethod
    def kind_key(kind):
        key = _clean(kind).lower() or "slides"
        return {"slide": "slides", "deck": "slides", "decks": "slides", "doc": "docs", "document": "docs",
                "documents": "docs"}.get(key, key)

    async def save(self, name, description, base, background, text, muted, accent, accent2, surface, font, body_font,
                   corners, density, title_align, measure, heading_style, kind, user):
        user_id = (user or {}).get("id")
        if not user_id:
            return "Not saved: the theme couldn't be tied to a user."
        shown = " ".join((name or "").split())[:60]
        slug = _slug(shown)
        errors, notes = [], []
        kind_key = self.kind_key(kind)
        if kind_key not in ("slides", "docs"):
            return f'Not saved: kind "{kind}" isn\'t "slides" or "docs".'
        docs = kind_key == "docs"
        built_in, aliases = (self.DOC_BUILT_IN, DOC_ALIASES) if docs else (self.BUILT_IN, SLIDE_ALIASES)
        what = "document" if docs else "slide"
        given = {"accent2": accent2, "corners": corners, "density": density, "title_align": title_align,
                 "measure": measure, "heading_style": heading_style}
        for key in self.DOC_ONLY if not docs else self.SLIDE_ONLY:
            if _clean(given[key]):
                errors.append(f'{key} is only for {"document" if not docs else "slide"} themes')
        if not slug:
            errors.append("the name needs letters or digits")
        elif slug in built_in or slug in aliases or shown.lower() in built_in or shown.lower() in aliases:
            errors.append(f'"{shown}" is a built-in {what} theme\'s name; pick another')
        tokens = {}
        base_key = _clean(base).lower() or "linda"
        base_key = aliases.get(base_key, base_key)
        if base_key not in built_in:
            errors.append(f'base "{base}" isn\'t a built-in {what} theme ({", ".join(built_in)})')
            base_key = "linda"
        tokens["base"] = base_key
        behind = [self.rgb(built_in[base_key][0])]
        if _clean(background):
            parsed = self.background(background)
            if parsed is None or (docs and not parsed[0].startswith("#")):
                errors.append(f'background "{background}" isn\'t a color' + ("" if docs else ", linear-gradient(...) or image: https URL"))
            else:
                tokens["background"], behind = parsed
        for key, value in (("text", text), ("muted", muted), ("accent", accent), ("accent2", "" if docs else accent2), ("surface", surface)):
            if not _clean(value):
                continue
            rgb = self.rgb(value)
            if rgb is None:
                errors.append(f'{key} "{value}" isn\'t a color (use hex such as "#1A2B3C")')
            else:
                tokens[key] = self.hex(rgb)
        for key, value in (("font", font), ("body-font", body_font)):
            if _clean(value):
                found = self.font(value)
                if found is None:
                    errors.append(f'{key.replace("-", "_")} "{value}" isn\'t one of: {", ".join(self.FONTS)}')
                else:
                    tokens[key] = found
        shapes = ((("measure", measure, ("narrow", "normal", "wide")), ("heading-style", heading_style, ("plain", "rule", "accent-bar", "caps")))
                  if docs else (("corners", corners, ("sharp", "soft", "round")), ("density", density, ("compact", "comfortable", "airy")),
                                ("title-align", title_align, ("left", "center"))))
        for key, value, allowed in shapes:
            if _clean(value):
                if _clean(value).lower() in allowed:
                    tokens[key] = _clean(value).lower()
                else:
                    errors.append(f'{key.replace("-", "_")} "{value}" isn\'t one of: {", ".join(allowed)}')
        text_rgb = self.rgb(tokens.get("text") or built_in[base_key][1])
        accent_rgb = self.rgb(tokens.get("accent") or built_in[base_key][2])
        if behind and not errors:
            low = min(_contrast_ratio(text_rgb, b) for b in behind)
            if low < 4.5:
                errors.append(f"text {self.hex(text_rgb)} has {low:.1f}:1 contrast with the background; it needs at least 4.5:1")
            low = min(_contrast_ratio(accent_rgb, b) for b in behind)
            if low < 3:
                notes.append(f"the accent {self.hex(accent_rgb)} has only {low:.1f}:1 contrast with the background, so Linda will lighten or darken it; 3:1 or more keeps it as chosen")
        if errors:
            return "Not saved: " + "; ".join(errors) + "."
        try:
            ui, library = await self.load(user_id)
            now = int(time.time())
            themes = library[kind_key]
            existing = next((t for t in themes if t.get("id") == slug), None)
            theme = {"id": slug, "name": shown, "description": " ".join((description or "").split())[:200], "tokens": tokens,
                     "created_by": "model", "created_at": (existing or {}).get("created_at") or now, "updated_at": now}
            library[kind_key] = [theme if t.get("id") == slug else t for t in themes] if existing else themes + [theme]
            await self.store(user_id, ui, library)
        except Exception as error:
            return f"Not saved: the server couldn't store it ({error})."
        verb = "Updated" if existing else "Saved"
        where = "a document's" if docs else "a deck's"
        result = f'{verb} the {what} theme "{shown}". Use it with "theme: {slug}" in {where} front matter.'
        if notes:
            result += " Note: " + "; ".join(notes) + "."
        return result

    async def delete(self, name, kind, user):
        user_id = (user or {}).get("id")
        if not user_id:
            return "Not deleted: the theme couldn't be tied to a user."
        kind_key = self.kind_key(kind)
        if kind_key not in ("slides", "docs"):
            return f'Not deleted: kind "{kind}" isn\'t "slides" or "docs".'
        built_in, aliases = (self.DOC_BUILT_IN, DOC_ALIASES) if kind_key == "docs" else (self.BUILT_IN, SLIDE_ALIASES)
        what = "document" if kind_key == "docs" else "slide"
        slug = _slug(name)
        if slug in built_in or slug in aliases:
            return f'"{name}" is a built-in theme; those can\'t be deleted.'
        try:
            ui, library = await self.load(user_id)
            themes = library[kind_key]
            match = next((t for t in themes if t.get("id") == slug or _slug(t.get("name") or "") == slug), None)
            if match is None:
                saved = ", ".join(t.get("id", "") for t in themes) or "none"
                return f'There\'s no saved {what} theme called "{name}" (saved: {saved}).'
            library[kind_key] = [t for t in themes if t is not match]
            if _slug(library["default"].get(kind_key) or "") == match.get("id"):
                library["default"].pop(kind_key, None)
            await self.store(user_id, ui, library)
        except Exception as error:
            return f"Not deleted: the server couldn't change it ({error})."
        things = "Documents" if kind_key == "docs" else "Decks"
        return f'Deleted the {what} theme "{match.get("name") or slug}". {things} that use it fall back to the default theme.'


_themes = _Themes()
