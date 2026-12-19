import Foundation
import SwiftUI
import Testing
@testable import Linda

/// Comments on documents: the stored shape in `chat.linda_comments`, merging with the server's copy, replies
/// (the model's included), anchors made from a selection or a block and found again after edits, detached
/// threads, highlights, and the message that sends a thread to the model.
@MainActor
struct DocumentCommentTests {
    static let doc = """
    # Orbits

    Orbital mechanics describes how **bodies** move under gravity.

    The period depends on the distance, by Kepler's third law.

    - First item
    - Second item

    ```latex
    T^2 = a^3
    ```
    """

    static func thread(_ id: String = "thread-1", quote: String = "Kepler's third law", prefix: String = "distance, by ",
                       suffix: String = ".", updated: Double = 10, comments: [DocComment]? = nil) -> DocCommentThread {
        DocCommentThread(id: id, documentId: "orbits", anchor: DocCommentAnchor(quote: quote, prefix: prefix, suffix: suffix),
                         comments: comments ?? [DocComment(id: "c1", author: .person, text: "Source?", date: 1)],
                         created: 1, updated: updated)
    }

    // MARK: Storage

    @Test func storesThreadsByDocument() throws {
        var t = Self.thread(comments: [DocComment(id: "c1", author: .person, text: "Source?", date: 1),
                                       DocComment(id: "c2", author: .model("GPT-5"), text: "Added it.", date: 2)])
        t.sent = 1.5
        let json = DocumentCommentStore.json([t])
        let doc = try #require(json["orbits"]?.array?.first)
        #expect(doc["id"]?.string == "thread-1")
        #expect(doc["anchor"]?["quote"]?.string == "Kepler's third law")
        #expect(doc["anchor"]?["block"]?.bool == false)
        #expect(doc["comments"]?.array?[1]["author"]?.string == "model")
        #expect(doc["comments"]?.array?[1]["name"]?.string == "GPT-5")
        #expect(doc["comments"]?.array?[0]["author"]?.string == "person")
        #expect(doc["deleted"] == nil)
        #expect(DocumentCommentStore.threads(from: json) == [t])
        // What the tool may write: a model reply without a name, missing fields.
        let loose: JSONValue = ["d": .array([["id": "t", "comments": .array([["author": "model", "text": "Hi"]])]])]
        let read = try #require(DocumentCommentStore.threads(from: loose).first)
        #expect(read.documentId == "d")
        #expect(read.comments.first?.author == .model("Linda"))
        #expect(DocumentCommentStore.threads(from: nil).isEmpty)
    }

    @Test func mergesWithTheServersCopy() {
        let mine = Self.thread(updated: 10, comments: [DocComment(id: "c1", author: .person, text: "Source?", date: 1),
                                                       DocComment(id: "c3", author: .person, text: "Also this", date: 3)])
        var theirs = Self.thread(updated: 12, comments: [DocComment(id: "c1", author: .person, text: "Source?", date: 1),
                                                         DocComment(id: "c2", author: .model("M"), text: "Done", date: 2)])
        theirs.resolved = true
        let other = Self.thread("thread-2", updated: 5)
        let merged = DocumentCommentStore.merge([mine], [theirs, other])
        #expect(merged.count == 2)
        #expect(merged[0].comments.map(\.id) == ["c1", "c2", "c3"])
        #expect(merged[0].resolved, "the newer copy's state wins")
        #expect(merged[0].updated == 12)
        // A deletion sticks, whichever copy is newer.
        var deleted = Self.thread(updated: 1)
        deleted.deleted = true
        let back = DocumentCommentStore.merge([deleted], [Self.thread(updated: 20)])
        #expect(back[0].deleted && back[0].comments.isEmpty)
    }

    @Test func repliesResolvesAndDeletes() throws {
        let store = DocumentComments()
        let thread = store.add(documentId: "orbits", anchor: DocCommentAnchor(quote: "x", prefix: "", suffix: ""), text: "Why?")
        try store.reply(threadID: thread.id, text: "Because.", author: .model("GPT-5"), id: "call-1")
        try store.reply(threadID: thread.id, text: "Because.", author: .model("GPT-5"), id: "call-1")
        #expect(store.thread(thread.id)?.comments.map(\.text) == ["Why?", "Because."], "the same reply isn't added twice")
        #expect(store.thread(thread.id)?.comments.last?.author == .model("GPT-5"))
        store.setResolved(thread.id, true)
        #expect(store.thread(thread.id)?.resolved == true)
        try store.reply(threadID: thread.id, text: "One more", author: .person)
        #expect(store.thread(thread.id)?.resolved == false, "a reply reopens it")
        store.delete(thread.id)
        #expect(store.threads(for: "orbits").isEmpty)
        #expect(throws: DocumentComments.CommentError.self) { try store.reply(threadID: thread.id, text: "x", author: .person) }
        #expect(throws: DocumentComments.CommentError.self) { try store.reply(threadID: "nope", text: "x", author: .person) }
    }

    @Test func loadKeepsChangesNotSavedYet() {
        let store = DocumentComments()
        let thread = store.add(documentId: "orbits", anchor: DocCommentAnchor(quote: "x", prefix: "", suffix: ""), text: "Mine")
        store.load(from: DocumentCommentStore.json([Self.thread("thread-server")]))
        #expect(Set(store.threads(for: "orbits").map(\.id)) == [thread.id, "thread-server"])
    }

    /// The tool's reply_comment event: the reply shows in the thread at once, for this chat only.
    @Test func theToolsReplyEventShowsInTheThread() throws {
        let app = AppModel()
        let chat = ChatController(app: app)
        chat.seed([ChatMessage(id: "u1", parentId: nil, role: "user", content: "hi", done: true)], chatId: "c")
        chat.documentComments.load(from: DocumentCommentStore.json([Self.thread(updated: 10)]))
        var replied = Self.thread(updated: 20, comments: [DocComment(id: "c1", author: .person, text: "Source?", date: 1),
                                                          DocComment(id: "comment-m", author: .model("Fable"), text: "Added one.", date: 20)])
        replied.resolved = false
        func event(_ chatId: String) -> JSONValue {
            ["chat_id": .string(chatId), "message_id": "u1",
             "data": ["type": "linda:comment", "data": ["chat_id": .string(chatId), "doc": "orbits",
                                                         "thread": DocumentCommentStore.json(replied)]]]
        }
        chat.handle(event("other"))
        #expect(chat.documentComments.thread("thread-1")?.comments.count == 1, "another chat's event is left alone")
        chat.handle(event("c"))
        let thread = try #require(chat.documentComments.thread("thread-1"))
        #expect(thread.comments.map(\.id) == ["c1", "comment-m"])
        #expect(thread.comments.last?.author == .model("Fable"))
        #expect(thread.updated == 20)
    }

    /// A card never covers its passage: beside it in a wide margin, else under it however tall it grows, else above.
    @Test func cardsNeverCoverTheirPassage() {
        let column = CGRect(x: 20, y: 0, width: 460, height: 3000)
        let card = CGSize(width: 300, height: 180)
        for height in [40.0, 160, 400, 900] {
            let passage = CGRect(x: 20, y: 200, width: 460, height: height)
            let origin = DocCommentFloat.card(passage: passage, column: column, container: CGSize(width: 500, height: 3000), card: card)
            let frame = CGRect(origin: origin, size: card)
            #expect(!frame.intersects(passage), "a \(height)-point passage")
            #expect(origin.y >= passage.maxY, "under the passage")
        }
        // Near the page's end: above it.
        let last = CGRect(x: 20, y: 2700, width: 460, height: 250)
        let above = DocCommentFloat.card(passage: last, column: column, container: CGSize(width: 500, height: 3000), card: card)
        #expect(!CGRect(origin: above, size: card).intersects(last) && above.y < last.minY)
        // A wide window: in the margin, level with the marker.
        let side = DocCommentFloat.card(passage: CGRect(x: 20, y: 200, width: 460, height: 900), column: column,
                                        container: CGSize(width: 900, height: 3000), card: card)
        #expect(side.x > column.maxX && abs(side.y - 196) < 1)
        // iPhone: under, else above, else under all the same.
        let visible = CGRect(x: 0, y: 0, width: 390, height: 700)
        for passage in [CGRect(x: 0, y: 100, width: 390, height: 80), CGRect(x: 0, y: 500, width: 390, height: 120),
                        CGRect(x: 0, y: 40, width: 390, height: 640)] {
            let frame = DocCommentFloat.touchCard(passage: passage, visible: visible, cardHeight: 200)
            #expect(!frame.intersects(passage), "\(passage)")
        }
    }

    // MARK: Anchors

    @Test func readsThePageAsDrawn() {
        let text = DocCommentText(page: DocumentPage.parse(Self.doc))
        #expect(text.units.map(\.text) == ["Orbits", "Orbital mechanics describes how bodies move under gravity.",
                                           "The period depends on the distance, by Kepler's third law.", "First item", "Second item",
                                           "T^2 = a^3"])
        #expect(text.units.last?.isWhole == true)
    }

    @Test func anchorsASelectionMadeInTheSource() throws {
        let page = DocumentPage.parse(Self.doc)
        let text = DocCommentText(page: page)
        // "**bodies** move" selected in the field, whose text keeps the Markdown.
        let range = try #require(text.range(in: .block(1), before: "Orbital mechanics describes how ", selected: "**bodies** move", isCode: false))
        let anchor = try #require(text.anchor(.block(1), range: range))
        #expect(anchor.quote == "bodies move")
        #expect(anchor.prefix.hasSuffix("describes how "))
        #expect(anchor.suffix.hasPrefix(" under gravity."))
        #expect(!anchor.isBlock)
        #expect(text.resolve(anchor).map { String(text.text[$0]) } == "bodies move")
    }

    @Test func anchorsAWholeBlock() throws {
        let text = DocCommentText(page: DocumentPage.parse(Self.doc))
        let anchor = try #require(text.anchor(block: 4))
        #expect(anchor.quote == "Second item")
        #expect(anchor.isBlock)
        #expect(text.place(anchor)?.block == 4)
    }

    @Test func findsAnAnchorAgainAfterEdits() throws {
        let before = DocCommentText(page: DocumentPage.parse(Self.doc))
        let range = try #require(before.range(in: .block(2), before: "The period depends on the distance, by ", selected: "Kepler's third law",
                                              isCode: false))
        let anchor = try #require(before.anchor(.block(2), range: range))

        // Moved: a paragraph added above it.
        let moved = Self.doc.replacingOccurrences(of: "# Orbits\n", with: "# Orbits\n\nA new opening paragraph.\n")
        let placed = try #require(DocCommentText(page: DocumentPage.parse(moved)).place(anchor))
        #expect(placed.block == 3)

        // Reworded around it, its own text kept.
        let reworded = Self.doc.replacingOccurrences(of: "The period depends", with: "Its period depends")
        let text2 = DocCommentText(page: DocumentPage.parse(reworded))
        #expect(text2.resolve(anchor).map { String(text2.text[$0]) } == "Kepler's third law")

        // The quote itself edited: found between what came before and after it.
        let edited = Self.doc.replacingOccurrences(of: "Kepler's third law", with: "Kepler's 3rd law")
        let text3 = DocCommentText(page: DocumentPage.parse(edited))
        #expect(text3.resolve(anchor).map { String(text3.text[$0]) } == "Kepler's 3rd law")

        // Gone: detached.
        let gone = Self.doc.replacingOccurrences(of: "The period depends on the distance, by Kepler's third law.\n", with: "")
        #expect(DocCommentText(page: DocumentPage.parse(gone)).place(anchor) == nil)
    }

    @Test func picksTheOccurrenceWhoseSurroundingsMatch() throws {
        let doc = "Alpha says yes.\n\nBeta says yes."
        let text = DocCommentText(page: DocumentPage.parse(doc))
        let anchor = DocCommentAnchor(quote: "says yes", prefix: "Beta ", suffix: ".")
        let range = try #require(text.resolve(anchor))
        #expect(text.unit(at: range.lowerBound)?.block == 1)
    }

    /// When the text around every occurrence of a short quote has changed, the comment isn't moved to a guess
    /// among them: it detaches, rather than sitting on a passage nobody commented on.
    @Test func doesNotGuessBetweenOccurrencesWithNoMatchingSurroundings() {
        let doc = "Alpha says yes.\n\nBeta says yes."
        let text = DocCommentText(page: DocumentPage.parse(doc))
        let anchor = DocCommentAnchor(quote: "says yes", prefix: "Gamma ", suffix: "!")
        #expect(text.resolve(anchor) == nil)
        // One occurrence left is still followed, its surroundings reworded.
        let one = DocCommentText(page: DocumentPage.parse("Alpha says yes."))
        #expect(one.resolve(anchor) != nil)
    }

    @Test func layoutHighlightsAndDetaches() throws {
        let page = DocumentPage.parse(Self.doc)
        let text = DocCommentText(page: page)
        let onText = DocCommentThread(id: "a", documentId: "orbits", anchor: DocCommentAnchor(quote: "third law", prefix: "Kepler's ", suffix: "."),
                                      comments: [], created: 1, updated: 1)
        let onFormula = DocCommentThread(id: "b", documentId: "orbits", anchor: try #require(text.anchor(block: 5)), comments: [], created: 2, updated: 2)
        let gone = DocCommentThread(id: "c", documentId: "orbits", anchor: DocCommentAnchor(quote: "not here at all", prefix: "", suffix: ""),
                                    comments: [], created: 3, updated: 3)
        var resolved = onText
        resolved.id = "d"
        resolved.resolved = true
        var resolvedGone = gone
        resolvedGone.id = "e"
        resolvedGone.resolved = true
        let layout = DocCommentLayout(threads: [onText, onFormula, gone, resolved, resolvedGone], page: page, active: "a")
        // A resolved thread keeps its marker but has no highlight; one whose text is gone isn't shown at all.
        #expect(layout.placed.map(\.thread.id) == ["a", "b", "d"])
        #expect(layout.detached.map(\.id) == ["c"])
        let marks = try #require(layout.highlights[.block(2)])
        #expect(marks == [DocCommentHighlight(range: 48..<57, active: true)])
        #expect(layout.wholeBlocks[5] == false)
    }

    @Test func highlightsTheCommentBeingWritten() throws {
        let page = DocumentPage.parse(Self.doc)
        let draft = DocCommentAnchor(quote: "third law", prefix: "Kepler's ", suffix: ".")
        let layout = DocCommentLayout(threads: [], page: page, active: nil, draft: draft)
        #expect(layout.placed.isEmpty)
        #expect(try #require(layout.highlights[.block(2)]) == [DocCommentHighlight(range: 48..<57, active: true)])
    }

    @Test func underlinesTheOpenThreadsPassage() {
        let s = AttributedString("Hello world").highlighting([DocCommentHighlight(range: 6..<11, active: true)])
        let open = s.runs.last!
        #expect(open.underlineStyle != nil)
        #expect(open.backgroundColor != nil)
        let rest = AttributedString("Hello world").highlighting([DocCommentHighlight(range: 6..<11, active: false)])
        #expect(rest.runs.last!.underlineStyle == nil)
    }

    @Test func highlightsTheDrawnCharacters() {
        let s = AttributedString("Hello world").highlighting([DocCommentHighlight(range: 6..<11, active: false)])
        let runs = s.runs.map { String(s[$0.range].characters) }
        #expect(runs == ["Hello ", "world"])
        #expect(AttributedString("Hi").highlighting([DocCommentHighlight(range: 1..<50, active: true)]).runs.count == 2)
    }

    // MARK: Sending

    @Test func writesTheMessageThatSendsAThread() {
        let t = Self.thread(comments: [DocComment(id: "c1", author: .person, text: "Cite a source.", date: 1)])
        let message = DocumentCommentStore.message(for: t, documentTitle: "Orbits")
        #expect(message.contains("\u{201C}Orbits\u{201D} (id: orbits), thread thread-1"))
        #expect(message.contains("> Kepler's third law"))
        #expect(message.contains("\nCite a source.\n"))
        #expect(message.contains(#"reply_comment(thread_id: "thread-1""#))
        #expect(message.contains(#"answering: "thread-1""#))
        let two = Self.thread(comments: [DocComment(id: "c1", author: .person, text: "Why?", date: 1),
                                         DocComment(id: "c2", author: .model("GPT-5"), text: "Because.", date: 2)])
        #expect(DocumentCommentStore.message(for: two, documentTitle: "Orbits").contains("Me: Why?\nGPT-5: Because."))
    }
}
