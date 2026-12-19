import Foundation

/// Linda Artifacts: the Open WebUI workspace tool that lets the model write and edit documents (Markdown) and slide
/// decks (HTML) that open in Linda's side panel, as the Claude app's artifacts do. Linda installs it on the server
/// (Python, LindaArtifacts.py) and adds it to every turn. New documents and full rewrites stream in as reply text
/// between `<document>` tags (DocumentTags); the tool's functions read and change them on the server, where it
/// keeps every version it makes in the chat (`chat.linda_artifacts`, ArtifactStore) and checks each change against
/// the real current text, the person's edits included. Each call's result names its version, so versions follow
/// the chat's branches; the person's edits stay in `chat.linda_documents`, which only Linda writes.
enum DocumentTool {
    /// The tool's id on the server (Workspace › Tools). Still the id the first version (Linda Documents) had, so
    /// servers that have it are upgraded in place: one tool, under its new name, with nothing to migrate.
    static let id = "linda_documents"
    static let name = "Linda Artifacts"
    /// Bumped whenever the tool's source changes, so servers with an older copy are updated.
    static let revision = 12

    /// The functions that make a new version (a card in the reply, a version in the panel).
    enum Operation: String, Sendable, CaseIterable {
        /// Also what a `<document>` block in a reply is read as.
        case create = "create_document"
        /// A passage replaced (find and reword).
        case edit = "edit_document"
        /// Only the oldest replies have it: a whole document written again by the first tool.
        case rewrite = "rewrite_document"
        case createDeck = "create_deck"
        case replaceSection = "replace_section"
        case insertSection = "insert_section"
        case deleteSection = "delete_section"
        case replaceSlide = "replace_slide"
        case insertSlide = "insert_slide"
        case deleteSlide = "delete_slide"
        case moveSlide = "move_slide"
        case setNotes = "set_notes"

        /// The names the old Linda Documents tool and reply tags used, whose calls Linda applies itself when they
        /// carry no result from the new tool.
        var isLegacy: Bool { self == .create || self == .edit || self == .rewrite }

        /// It makes a whole new document (or a whole new version of one) rather than changing part of one.
        var makesWhole: Bool { self == .create || self == .rewrite || self == .createDeck }

        /// What a version it made says it is, in a few words ("section replaced").
        var label: String {
            switch self {
            case .create, .createDeck: "created"
            case .edit: "edited"
            case .rewrite: "rewritten"
            case .replaceSection: "section replaced"
            case .insertSection: "section added"
            case .deleteSection: "section deleted"
            case .replaceSlide: "slide replaced"
            case .insertSlide: "slide added"
            case .deleteSlide: "slide deleted"
            case .moveSlide: "slide moved"
            case .setNotes: "notes changed"
            }
        }

        /// What the card says while the call runs.
        func working(kind: DocumentKind) -> String {
            switch self {
            case .create: kind == .slides ? "Making slides…" : "Writing…"
            case .createDeck: "Making slides…"
            case .rewrite: "Rewriting…"
            case .replaceSection, .insertSection: "Writing…"
            default: "Editing…"
            }
        }
    }

    /// The functions that only read (or, for comments, reply): steps in the reply, not cards.
    enum ReadOperation: String, Sendable, CaseIterable {
        case read = "read_document"
        case listComments = "list_comments"
        case replyComment = "reply_comment"
    }

    /// The call's operation, by its function name (which Open WebUI prefixes with the tool id when two
    /// tools share a name).
    static func operation(of name: String) -> Operation? {
        Operation.allCases.first { name == $0.rawValue || name.hasSuffix("_" + $0.rawValue) }
    }

    static func readOperation(of name: String) -> ReadOperation? {
        ReadOperation.allCases.first { name == $0.rawValue || name.hasSuffix("_" + $0.rawValue) }
    }

    static func isCall(_ item: JSONValue) -> Bool {
        ["function_call", "tool"].contains(item["type"]?.string ?? "") && operation(of: item["name"]?.string ?? "") != nil
    }

    /// The document a call names: as the model wrote it, except that the tool makes a new document's id a slug
    /// ("Q3 Deck" → "q3-deck"); a `<document>` block's id is kept as written.
    static func documentId(_ raw: String, of item: JSONValue) -> String {
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard item["document"] == nil, let op = operation(of: item["name"]?.string ?? ""), op == .create || op == .createDeck
        else { return id }
        return DocumentLibrary.slug(id)
    }

    /// The functions that change the person's saved slide themes (their Open WebUI settings, which Linda
    /// reloads when a reply that called one finishes).
    enum ThemeOperation: String, Sendable, CaseIterable {
        case save = "save_theme"
        case delete = "delete_theme"
    }

    static func themeOperation(of name: String) -> ThemeOperation? {
        ThemeOperation.allCases.first { name == $0.rawValue || name.hasSuffix("_" + $0.rawValue) }
    }

    /// A call of save_theme or delete_theme in a reply's output.
    static func isThemeCall(_ item: JSONValue) -> Bool {
        ["function_call", "tool"].contains(item["type"]?.string ?? "") && themeOperation(of: item["name"]?.string ?? "") != nil
    }

    /// Whether a tool name is one of this tool's functions; they change nothing outside the chat but the
    /// person's own saved themes, so their calls are approved without asking.
    static func isToolName(_ name: String) -> Bool {
        operation(of: name) != nil || readOperation(of: name) != nil || themeOperation(of: name) != nil
    }

    // MARK: Installing

    /// Makes sure the server has the current tool: creates it, or updates an older copy. Returns whether
    /// it's there to use.
    static func ensureInstalled(_ api: APIClient) async -> Bool {
        guard let source else {
            print("LINDA artifacts tool: LindaArtifacts.py is missing from the app")
            return false
        }
        let body: JSONValue = [
            "id": .string(id),
            "name": .string(name),
            "content": .string(source),
            "meta": ["description": "Documents and HTML slide decks the model writes and edits, kept with the chat and shown inline in any browser; Linda opens them in its side panel.",
                     "manifest": ["revision": .number(Double(revision))]],
        ]
        do {
            if let existing = try await api.tool(id) {
                // Open WebUI replaces meta.manifest with the source's front matter, whose revision is a string.
                let stored = existing["meta"]?["manifest"]?["revision"]
                let have = stored?.int ?? stored?.string.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
                if have >= revision { return true }
                try await api.updateTool(id, body: body)
                return true
            }
            try await api.createTool(body)
            return true
        } catch {
            print("LINDA artifacts tool", error)
            return false
        }
    }

    // MARK: What the model is told

    /// How to write documents and decks, for the system prompt of every turn (with the chat's documents after it).
    static func instructions(canEdit: Bool) -> String {
        var text = """
        # Documents and slides
        You can write documents and slide decks that open in a panel beside the chat (the Linda app), where the user reads them, edits them, presents them and exports them as PDF, Word, PowerPoint or Markdown.
        Make one for substantial, self-contained writing the user is likely to keep, reuse, share or keep editing: reports, articles, essays, plans, proposals, specs, memos, letters, guides, stories, lesson plans and presentations, and whenever the user asks for a document, doc, write-up, draft, deck, slides or presentation. Don't make one for short answers, conversational replies or quick explanations.
        To make one, write it in your reply between an opening tag and a closing tag, each on a line of its own:
        <document id="short-slug" kind="document" title="Its Title">
        # Its Title
        …the full content…
        </document>
        - id: a short unique slug such as "q3-report"; kind: "document" (GitHub-flavored Markdown) or "slides" (an HTML deck); title: a few words.
        - Put the whole document between the tags and nothing of it outside them. Before the tags write at most one short sentence; after them reply in one or two sentences (what you made, an offer to adjust it) without repeating its content.
        - Slides are HTML. \(HTMLDeckExamples.guide) Aim for 6 to 12 slides unless asked otherwise, vary the layouts, and give each slide one idea. A short example:
        \(HTMLDeckExamples.sample)
        - Slide design: the front matter's theme: sets the deck's colors and fonts (linda, midnight, paper, forest, ocean, sunset, mono, ember, lavender, slate, or a saved theme), and accent:, accent2:, background:, text:, font: and body-font: (\(SlideFont.allCases.map(\.rawValue).joined(separator: ", "))) override it; the CSS variables follow. Pick a look that fits the topic.
        - Document design: a document looks like Linda's own page unless its front matter at the very top gives it a look that fits (only when the topic or the user calls for one; otherwise leave it out):
        ---
        theme: editorial
        cover: true
        title: The Long Game
        subtitle: Notes on patient strategy
        author: Ada Park
        date: March 2026
        ---
        Document themes: \(DocThemePreset.allCases.map { "\($0.rawValue) (\($0.blurb.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))))" }.joined(separator: ", ")). Override any token: background, text, muted, accent, surface (quoted hex colors), font and body-font (the slide fonts), measure: narrow, normal or wide, heading-style: plain, rule, accent-bar or caps. cover: true draws a cover page from title, subtitle, author and date (the first # heading when there's no title). In the text, callouts are quotes that start with [!NOTE], [!TIP], [!IMPORTANT], [!WARNING] or [!CAUTION] (e.g. "> [!TIP]" then "> text"), and a line <!-- page-break --> starts a new page in PDF and Word exports.
        - In documents, charts, diagrams, tables and figures are drawn in the theme's colors and fonts (never style them yourself). Prefer a chart to a table of numbers when a trend, comparison or share is the point; keep the data honest (real numbers from the conversation or sources, bars from zero unless there's a reason, no invented precision) and say where it came from. In decks, draw charts, diagrams, data tables and formulas with HTML, CSS and inline SVG (the ```chart, ```mermaid, ```latex and ```csv blocks below are for documents).
        - Chart: a fenced block with the language chart holding JSON: type (bar, stacked-bar, horizontal-bar, line, area, pie, donut, scatter), title, subtitle, x (the categories), series (each a name and values, one per x; null for a gap), unit ("%", "$", "€", "k", "users"…) or format ("percent", "currency", "compact"), y_min, y_max, legend (true/false), caption, source. A pie or donut takes one series; a scatter takes points: [[x, y], …]. For example:
        ```chart
        {"type": "line", "title": "Monthly active users", "x": ["Jan", "Feb", "Mar"], "series": [{"name": "iOS", "values": [42, 48, 55]}, {"name": "Mac", "values": [18, 21, 24]}], "unit": "k", "source": "Analytics"}
        ```
        - Diagram: a ```mermaid block (flowchart, sequenceDiagram, classDiagram, stateDiagram-v2, erDiagram, gantt, pie, mindmap, timeline). Keep labels short.
        \(DocumentBlocksGuide.text)
        - Tables: align columns with the separator row (|:--| left, |--:| right for numbers, |:-:| center); numbers line up on the right on their own. A caption goes on the line after the table: Table: Revenue by region, FY2025.
        - Figures: an image alone in its paragraph is a figure; its title is the caption and {width=50%} after it sizes it: ![Alt text](url "Caption"){width=60%}. Two or three images in one paragraph sit side by side, each with its own caption. Image URLs can be https links or the server's files, including images you generated in this chat (/api/v1/files/<id>/content).
        """
        if canEdit {
            text += """

            - Changing documents (the \(name) tools; never paste a document's text to change it):
              - read_document(id) gives the outline: each heading with its id and hash, or each slide's number and title; read_document(id, section) gives one section (a heading or id), one slide (its number) or "all".
              - Documents: replace_section(id, section, content) replaces a heading's whole section (or writes a pending one), insert_section(id, content, after) adds one after a section, at "start" or at the end, delete_section(id, section) removes one, edit_document(id, old_text, new_text) rewords a passage quoted exactly.
              - Decks: replace_slide(id, slide, html), insert_slide(id, html, after), delete_slide(id, slide), move_slide(id, slide, to), set_notes(id, slide, notes), with slide numbers from 1; edit_document for a word or a style rule.
              - One call per change. To change most of a document, write it again in full between tags with the same id.
              - Every change is checked against the stored text. A result that starts "Not applied" changed nothing and says why, with the current text: retry against that, or tell the user. When the user edited that part after you last read it, their version stands; change it only if they still want that.
              - Long documents (more than about 4 sections or 1,500 words): call create_document(id, title, sections) with one line per section, "Heading | what it covers", which the user sees as placeholders, then fill each with replace_section in order, one call per section.
            - Saved themes: the user's own slide and document themes (listed below when there are any) work like the built-in ones, as theme: their-id, and a deck or document without theme: gets the user's default theme for its kind. When the user asks for a brand look, a custom palette or a house style to reuse, create a theme with the save_theme tool (kind "slides" or "docs"; a base theme plus colors, fonts and the kind's own shape tokens; follow the Theme designer skill when it's available), then use its id in the front matter instead of repeating overrides every time. Built-in names can't be reused; saving the same name and kind again replaces that theme. Delete one with delete_theme only when the user asks.
            """
        } else {
            text += "\n- To change an existing document, write it again in full between tags with the same id; that makes a new version."
        }
        return text
    }

    /// The chat's documents for the system prompt: each one's id, kind, title and version (with its version_id, which
    /// tells the tool what the model was shown), a document's outline, and its current text whenever the model's own
    /// messages don't already show it exactly (it was edited, by the model or the person). Nil when there are none.
    static func context(_ documents: [ChatDocument], viewing: String?) -> String? {
        guard !documents.isEmpty else { return nil }
        var lines = ["Documents in this conversation (the user sees them in the side panel and can edit them there; never paste a document's full text into the chat outside its tags):"]
        for doc in documents {
            let latest = doc.latest
            var attributes = "id=\"\(doc.id)\" kind=\"\(doc.kind.rawValue)\" title=\"\(latest.title.htmlEscaped)\" version=\"\(latest.number)\" version_id=\"\(latest.id)\""
            if latest.byPerson { attributes += " last_edited_by=\"user\"" }
            if doc.id == viewing { attributes += " open_in_panel=\"true\"" }
            let html = doc.kind == .slides && HTMLDeckParser.isHTMLDeck(latest.content)
            if doc.kind == .slides && !html {
                attributes += " format=\"markdown\""
            }
            let wholeInHistory = latest.source == .model(.create) || latest.source == .model(.rewrite)
            if wholeInHistory && latest.failure == nil && latest.callId == nil {
                // The model quotes front matter from memory when restyling, so say exactly what it is.
                let frontMatter = DocumentEditing.frontMatterBlock(of: latest.content)
                    .map { "its front matter is exactly:\n\($0.block)" }
                    ?? "it has no front matter, so it uses the user's default theme; to restyle it, add front matter at the top by rewriting it or with edit_document, quoting its first line as old_text and putting the front matter before it in new_text"
                lines.append("<document \(attributes) /> (its current text is the latest one you wrote; \(frontMatter))")
            } else {
                let text = latest.content.count > 60_000 ? String(latest.content.prefix(60_000)) + "\n[…truncated; read the rest with read_document]" : latest.content
                let why: String
                switch latest.source {
                case .person:
                    why = "The user edited \"\(doc.id)\" in the panel after your last version, so what you wrote earlier in this conversation is out of date. This is its current text; it takes precedence over anything above, and answers about the document must use it:"
                case .converted:
                    why = "Linda turned the deck \"\(doc.id)\" from its older Markdown format into an HTML deck that looks the same. This is its current text; change it as an HTML deck:"
                default:
                    why = "Current text of \"\(doc.id)\" (after your edits; it takes precedence over the earlier versions above):"
                }
                lines.append("\(why)\n<current-document \(attributes)>\n\(text)\n</current-document>")
            }
            let pending = DocumentSections.pending(in: latest.content)
            if !pending.isEmpty, !html {
                lines.append("\"\(doc.id)\" still has pending sections to fill with replace_section, in order: \(pending.joined(separator: ", ")).")
            }
            let failed = doc.versions.filter { $0.failure != nil }.suffix(3)
            for version in failed where version.number > doc.versions.count - 3 {
                lines.append("Note: edit \(version.number) of \"\(doc.id)\" was not applied (\(version.failure!)). Check the current text above.")
            }
        }
        if let viewing, documents.contains(where: { $0.id == viewing }) {
            lines.append("The user has \"\(viewing)\" open, so a request to change \"the document\", \"the deck\" or \"this\" most likely means it.")
        }
        return lines.joined(separator: "\n")
    }

    /// The person's saved slide and document themes and their default themes for the system prompt, one line
    /// each. Nil when they have none and no defaults.
    static func themesContext(_ library: ThemeLibrary) -> String? {
        let defaultSlides = library.defaultSlideChoice
        let defaultDocs = library.defaultDocChoice
        guard !library.slides.isEmpty || !library.docs.isEmpty || defaultSlides != nil || defaultDocs != nil else { return nil }
        var lines: [String] = []
        func list(_ themes: [SavedTheme], heading: String, base: (SavedTheme) -> String) {
            guard !themes.isEmpty else { return }
            lines.append(heading)
            for theme in themes {
                var about = theme.description.isEmpty ? summary(of: theme, base: base(theme)) : theme.description
                about += theme.createdBy == .model ? " (made with save_theme)" : " (made by the user)"
                lines.append("- \(theme.id) \"\(theme.name)\": \(about)")
            }
        }
        list(library.slides, heading: "The user's saved slide themes (use one with theme: its-id):") { $0.base.rawValue }
        list(library.docs, heading: "The user's saved document themes (use one with theme: its-id in a document):") { $0.docBase.rawValue }
        if let defaultSlides {
            lines.append("The user's default slide theme is \(defaultSlides.id): decks without theme: use it, so leave theme: out unless the deck needs a different look.")
        }
        if let defaultDocs {
            lines.append("The user's default document theme is \(defaultDocs.id): documents without theme: use it, so leave theme: out unless the document needs a different look.")
        }
        return lines.joined(separator: "\n")
    }

    /// A theme's tokens in a few words, for a theme saved without a description.
    private static func summary(of theme: SavedTheme, base: String) -> String {
        let keys = ["background", "text", "accent", "font"]
        let parts = keys.compactMap { key in theme.tokens[key].map { "\(key) \($0)" } }
        return (["based on \(base)"] + parts).joined(separator: ", ")
    }

    // MARK: The tool's Python source

    /// The tool's source: LindaArtifacts.py from the app's resources, filled in (ArtifactToolSource).
    static var source: String? { ArtifactToolSource.source }
}
