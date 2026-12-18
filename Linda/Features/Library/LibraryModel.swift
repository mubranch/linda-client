import Foundation

/// One document or slide deck in the Library: its latest version, and the chat it's in.
struct LibraryItem: Codable, Identifiable, Equatable, Sendable {
    var chatId: String
    var chatTitle: String
    var documentId: String
    var kind: DocumentKind
    var title: String
    /// The latest version's text (Markdown; slides separated by `---`).
    var content: String
    var versionCount: Int
    /// When the latest version was made (the chat's last change when the reply carries no time).
    var date: Date

    var id: String { chatId + "/" + documentId }
}

/// What the Library knows about one chat: its documents as of `updatedAt`, so a chat is fetched again
/// only when it changed.
struct LibraryChatEntry: Codable, Equatable, Sendable {
    var chatId: String
    var title: String
    /// The chat's `updated_at` when it was read.
    var updatedAt: Int
    /// Some message of the chat (on any branch) has `<document` in its text: what the server's search
    /// matched it for. Search lists those chats first, so the first chat without it ends the walk.
    var hasTag: Bool
    var items: [LibraryItem]
}

enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All", documents = "Documents", slides = "Slides"
    var id: Self { self }

    func matches(_ kind: DocumentKind) -> Bool {
        switch self {
        case .all: true
        case .documents: kind == .document
        case .slides: kind == .slides
        }
    }
}

/// The pure parts of the Library: reading a chat's documents from its JSON, what needs fetching again,
/// and the filter, search and order the page shows.
enum LibraryIndex {
    /// What the Library asks the server's chat search for. Open WebUI 0.14 matches the whole query as a
    /// phrase in each message's text (`LOWER(content) LIKE '%<document%'`) and lists those chats first,
    /// newest first; after them come chats that only have the word "document" somewhere (its per-word
    /// fallback), which the walk stops at.
    static let searchText = "<document"

    /// The chat's documents and slide decks on its visible branch, the person's edits included.
    static func entry(chatId: String, title: String, updatedAt: Int, chat: JSONValue) -> LibraryChatEntry {
        let messages = messages(in: chat)
        let hasTag = messages.values.contains { $0.content.range(of: searchText, options: .caseInsensitive) != nil }
        let path = visiblePath(messages, currentId: chat["history"]?["currentId"]?.string)
        let edits = PersonDocumentEdit.list(from: chat[PersonDocumentEdit.chatKey])
        let changed = Date(timeIntervalSince1970: TimeInterval(ChatSummary.seconds(updatedAt)))
        let store = ArtifactStore(json: chat[ArtifactStore.chatKey])
        let items = DocumentLibrary.build(path: path, edits: edits, store: store).map { doc in
            LibraryItem(chatId: chatId, chatTitle: title, documentId: doc.id, kind: doc.kind, title: doc.title,
                        content: doc.latest.content, versionCount: doc.versions.count,
                        date: doc.latest.date ?? changed)
        }
        return LibraryChatEntry(chatId: chatId, title: title, updatedAt: updatedAt, hasTag: hasTag || !items.isEmpty, items: items)
    }

    static func messages(in chat: JSONValue) -> [String: ChatMessage] {
        var result: [String: ChatMessage] = [:]
        for (_, value) in chat["history"]?["messages"]?.object ?? [:] {
            if let message = ChatMessage(json: value) { result[message.id] = message }
        }
        return result
    }

    /// The branch the chat shows: from its current message up to the first, oldest first. Without a
    /// usable pointer, the newest leaf's branch, as the chat page does.
    static func visiblePath(_ messages: [String: ChatMessage], currentId: String?) -> [ChatMessage] {
        var cursor = currentId.flatMap { messages[$0] != nil ? $0 : nil }
        if cursor == nil {
            cursor = messages.values.filter { !$0.childrenIds.contains { messages[$0] != nil } }
                .max { ($0.timestamp ?? 0, $0.id) < ($1.timestamp ?? 0, $1.id) }?.id
        }
        var result: [ChatMessage] = []
        var seen: Set<String> = []
        while let id = cursor, let message = messages[id], seen.insert(id).inserted {
            result.append(message)
            cursor = message.parentId
        }
        return result.reversed()
    }

    /// Whether a chat in a list must be read again: never read, or changed since.
    static func needsFetch(_ chat: ChatSummary, cached: [String: LibraryChatEntry]) -> Bool {
        cached[chat.id]?.updatedAt != chat.updatedAt
    }

    /// Every item, newest first.
    static func items(_ entries: [String: LibraryChatEntry]) -> [LibraryItem] {
        sorted(entries.values.flatMap(\.items))
    }

    static func sorted(_ items: [LibraryItem]) -> [LibraryItem] {
        items.sorted { a, b in a.date != b.date ? a.date > b.date : a.id < b.id }
    }

    /// The items of a kind whose title or text has `query`, newest first.
    static func shown(_ items: [LibraryItem], filter: LibraryFilter, query: String) -> [LibraryItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return sorted(items.filter { item in
            filter.matches(item.kind)
                && (q.isEmpty || item.title.localizedCaseInsensitiveContains(q) || item.content.localizedCaseInsensitiveContains(q))
        })
    }

    /// The first lines of a document's text for its card, without Markdown marks (nor a first line that is
    /// just its title).
    static func preview(_ content: String, title: String? = nil, lines: Int = 6) -> String {
        var out: [String] = []
        var fence = false
        // Front matter (a document's theme and cover) and comments aren't text to preview.
        for raw in DocumentPage.body(of: content).split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("<!--") { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fence.toggle(); continue }
            if fence || line.isEmpty || line.allSatisfy({ "-*_=|: ".contains($0) }) { continue }
            var text = Substring(line)
            text = text.drop { $0 == "#" || $0 == ">" }.drop { $0 == " " }
            if let callout = DocCalloutKind.marker(text) { text = callout.rest.drop { $0 == " " } }
            if text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("+ ") { text = "• " + text.dropFirst(2) }
            let cleaned = String(text).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
            guard !cleaned.isEmpty else { continue }
            // The heading that repeats the title shown above it.
            if out.isEmpty, let title, cleaned == title { continue }
            out.append(cleaned)
            if out.count == lines { break }
        }
        return out.joined(separator: "\n")
    }
}
