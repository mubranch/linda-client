import Foundation
import Testing
@testable import Linda

/// The Library's pure parts: reading a chat's documents from its JSON (visible branch, the person's
/// edits), the filter, search and order the page shows, and which chats are read again.
@MainActor
struct LibraryTests {
    private func json(_ object: Any) -> JSONValue {
        try! JSONValue.parse(try! JSONSerialization.data(withJSONObject: object))
    }

    private func tagged(_ id: String, kind: String = "document", title: String, _ body: String) -> String {
        "Here it is.\n\n<document id=\"\(id)\" kind=\"\(kind)\" title=\"\(title)\">\n\(body)\n</document>\n\nWant changes?"
    }

    /// A chat with two branches under one question: `a1` (a plan and a deck) and `a1b` (another document),
    /// then a rewrite of the plan in `a2` under `a1`.
    private func chat(currentId: String?, edits: [[String: Any]] = []) -> JSONValue {
        var messages: [String: Any] = [
            "u1": ["id": "u1", "role": "user", "content": "Write a plan", "childrenIds": ["a1", "a1b"], "timestamp": 100],
            "a1": ["id": "a1", "parentId": "u1", "role": "assistant", "childrenIds": ["u2"], "timestamp": 110,
                   "content": tagged("plan", title: "Plan", "# Plan\n\nAlpha.") + "\n\n"
                       + tagged("deck", kind: "slides", title: "Deck", "# One\n---\n# Two")],
            "a1b": ["id": "a1b", "parentId": "u1", "role": "assistant", "childrenIds": [], "timestamp": 120,
                    "content": tagged("other", title: "Other", "# Other")],
            "u2": ["id": "u2", "parentId": "a1", "role": "user", "content": "Shorter", "childrenIds": ["a2"], "timestamp": 200],
            "a2": ["id": "a2", "parentId": "u2", "role": "assistant", "childrenIds": [], "timestamp": 210,
                   "content": tagged("plan", title: "Short plan", "# Short plan\n\nBeta.")],
        ]
        var history: [String: Any] = ["messages": messages]
        if let currentId { history["currentId"] = currentId }
        return json(["title": "Plans", "history": history, PersonDocumentEdit.chatKey: edits])
    }

    // MARK: Aggregation

    @Test func readsTheVisibleBranchsDocuments() {
        let entry = LibraryIndex.entry(chatId: "c1", title: "Plans", updatedAt: 300, chat: chat(currentId: "a2"))
        #expect(entry.hasTag)
        #expect(entry.updatedAt == 300)
        let byId = Dictionary(uniqueKeysWithValues: entry.items.map { ($0.documentId, $0) })
        #expect(Set(byId.keys) == ["plan", "deck"])
        #expect(byId["plan"]?.title == "Short plan")
        #expect(byId["plan"]?.versionCount == 2)
        #expect(byId["plan"]?.content.contains("Beta.") == true)
        #expect(byId["plan"]?.date == Date(timeIntervalSince1970: 210))
        #expect(byId["deck"]?.kind == .slides)
        #expect(byId["deck"]?.versionCount == 1)
        #expect(byId["deck"]?.chatTitle == "Plans")
        #expect(byId["deck"]?.id == "c1/deck")
    }

    @Test func otherBranchAndMissingPointer() {
        let other = LibraryIndex.entry(chatId: "c1", title: "Plans", updatedAt: 300, chat: chat(currentId: "a1b"))
        #expect(other.items.map(\.documentId) == ["other"])
        // No pointer: the newest leaf's branch (a2, timestamp 210).
        let newest = LibraryIndex.entry(chatId: "c1", title: "Plans", updatedAt: 300, chat: chat(currentId: nil))
        #expect(Set(newest.items.map(\.documentId)) == ["plan", "deck"])
    }

    @Test func personsEditsCount() {
        // The rewrite's version id is its tag block's call id: "<message>-document-<n>".
        let edit: [String: Any] = ["id": "edit-1", "documentId": "plan", "basedOn": "a2-document-0",
                                   "title": "", "content": "# Short plan\n\nMine.", "date": 500.0]
        let entry = LibraryIndex.entry(chatId: "c1", title: "Plans", updatedAt: 600, chat: chat(currentId: "a2", edits: [edit]))
        let plan = entry.items.first { $0.documentId == "plan" }
        #expect(plan?.versionCount == 3)
        #expect(plan?.content.contains("Mine.") == true)
        #expect(plan?.title == "Short plan")
        #expect(plan?.date == Date(timeIntervalSince1970: 500))
    }

    @Test func chatWithoutDocuments() {
        let plain = json(["history": ["currentId": "a", "messages": [
            "q": ["id": "q", "role": "user", "content": "What is a document?", "childrenIds": ["a"]],
            "a": ["id": "a", "parentId": "q", "role": "assistant", "content": "A written record.", "childrenIds": []],
        ]]])
        let entry = LibraryIndex.entry(chatId: "c2", title: "Q", updatedAt: 1, chat: plain)
        #expect(entry.items.isEmpty)
        // Only matched the search's per-word fallback: this is where the walk stops.
        #expect(!entry.hasTag)

        // The tag in a code sample makes no document, but the chat still matched the phrase.
        let sample = json(["history": ["currentId": "a", "messages": [
            "a": ["id": "a", "role": "assistant", "content": "Write:\n```\n<document id=\"x\">\n```", "childrenIds": []],
        ]]])
        let quoted = LibraryIndex.entry(chatId: "c3", title: "Q", updatedAt: 1, chat: sample)
        #expect(quoted.items.isEmpty)
        #expect(quoted.hasTag)
    }

    // MARK: Filter, search, order

    private func item(_ chat: String, _ doc: String, _ kind: DocumentKind, _ title: String, _ content: String, _ time: Double) -> LibraryItem {
        LibraryItem(chatId: chat, chatTitle: chat, documentId: doc, kind: kind, title: title, content: content,
                    versionCount: 1, date: Date(timeIntervalSince1970: time))
    }

    @Test func filterSearchAndSort() {
        let items = [
            item("c1", "a", .document, "Budget", "Numbers for Q3", 10),
            item("c2", "b", .slides, "Launch", "# Launch\n---\n# Budget recap", 30),
            item("c3", "c", .document, "Notes", "Misc", 20),
        ]
        #expect(LibraryIndex.shown(items, filter: .all, query: "").map(\.documentId) == ["b", "c", "a"])
        #expect(LibraryIndex.shown(items, filter: .documents, query: "").map(\.documentId) == ["c", "a"])
        #expect(LibraryIndex.shown(items, filter: .slides, query: "").map(\.documentId) == ["b"])
        // Title or text, any case.
        #expect(LibraryIndex.shown(items, filter: .all, query: " budget ").map(\.documentId) == ["b", "a"])
        #expect(LibraryIndex.shown(items, filter: .documents, query: "BUDGET").map(\.documentId) == ["a"])
        #expect(LibraryIndex.shown(items, filter: .all, query: "q3").map(\.documentId) == ["a"])
        #expect(LibraryIndex.shown(items, filter: .all, query: "nothing").isEmpty)
        // Ties keep a fixed order.
        let tie = [item("c2", "x", .document, "X", "", 5), item("c1", "y", .document, "Y", "", 5)]
        #expect(LibraryIndex.shown(tie, filter: .all, query: "").map(\.chatId) == ["c1", "c2"])
    }

    @Test func itemsAcrossChatsNewestFirst() {
        let entries = [
            "c1": LibraryChatEntry(chatId: "c1", title: "", updatedAt: 1, hasTag: true, items: [item("c1", "a", .document, "A", "", 1)]),
            "c2": LibraryChatEntry(chatId: "c2", title: "", updatedAt: 2, hasTag: true, items: [item("c2", "b", .slides, "B", "", 3), item("c2", "c", .document, "C", "", 2)]),
        ]
        #expect(LibraryIndex.items(entries).map(\.documentId) == ["b", "c", "a"])
    }

    @Test func previewSkipsTitleAndMarks() {
        let text = "# Plan\n\n## Goals\n- **Ship** it\n```\ncode\n```\n---\n> Quote `x`"
        #expect(LibraryIndex.preview(text, title: "Plan") == "Goals\n• Ship it\nQuote x")
        #expect(LibraryIndex.preview(text, title: "Plan", lines: 1) == "Goals")
    }

    // MARK: Cache

    @Test func cacheInvalidatesByUpdatedAt() throws {
        let cached = ["c1": LibraryChatEntry(chatId: "c1", title: "A", updatedAt: 100, hasTag: true, items: [])]
        #expect(!LibraryIndex.needsFetch(ChatSummary(id: "c1", title: "A", updatedAt: 100, createdAt: 1), cached: cached))
        #expect(LibraryIndex.needsFetch(ChatSummary(id: "c1", title: "A", updatedAt: 101, createdAt: 1), cached: cached))
        #expect(LibraryIndex.needsFetch(ChatSummary(id: "c2", title: "B", updatedAt: 100, createdAt: 1), cached: cached))

        // What's saved on disk reads back the same.
        let entry = LibraryIndex.entry(chatId: "c1", title: "Plans", updatedAt: 300, chat: chat(currentId: "a2"))
        let data = try JSONEncoder().encode(["c1": entry])
        let back = try JSONDecoder().decode([String: LibraryChatEntry].self, from: data)
        #expect(back["c1"] == entry)
    }

    @Test func accountKeyIsStableAndSeparate() {
        let a = LibraryStore.accountKey(server: "https://a.example", userId: "u1")
        #expect(a == LibraryStore.accountKey(server: "https://a.example", userId: "u1"))
        #expect(a != LibraryStore.accountKey(server: "https://a.example", userId: "u2"))
        #expect(a != LibraryStore.accountKey(server: "https://b.example", userId: "u1"))
        #expect(a.count == 24)
    }
}
