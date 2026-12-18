import CryptoKit
import Foundation

/// Finds the documents and slide decks in every chat for the Library page, and keeps them in memory and
/// on disk (Application Support, one JSON file per account) by each chat's `updated_at`, so the page opens
/// at once and only chats that changed are read again.
///
/// It asks the server's chat search for `<document` (see `LibraryIndex.searchText`): Open WebUI lists the
/// chats with that text in a message first, newest first, 60 a page, so the walk reads those (four at a
/// time) and stops at the first chat that doesn't have it. Should the search fail, it walks the whole chat
/// list instead, newest first, page by page.
@Observable
final class LibraryStore {
    private(set) var entries: [String: LibraryChatEntry] = [:]
    private(set) var refreshing = false
    /// A refresh (or the saved copy) has filled the list at least once.
    private(set) var loaded = false
    private(set) var error: String?
    /// What the page shows (All, Documents or Slides).
    var filter: LibraryFilter = .all

    @ObservationIgnored private var account: String?
    @ObservationIgnored private var running: Task<Void, Never>?

    static let pageSize = 60
    static let concurrency = 4

    var items: [LibraryItem] { LibraryIndex.items(entries) }

    /// Shows the saved copy for this account, then reads what changed on the server.
    func refresh(api: APIClient?, account: String) async {
        if account != self.account {
            running?.cancel()
            running = nil
            self.account = account
            entries = [:]
            loaded = false
            error = nil
            if let saved = await Self.read(account), self.account == account {
                entries = saved
                loaded = !saved.isEmpty
            }
        }
        guard let api else { return }
        // Asked again while a walk runs (a chat changed meanwhile): one more walk follows it, so the change isn't missed.
        if let running {
            again = true
            await running.value
            return
        }
        repeat {
            again = false
            let task = Task { await self.run(api: api, account: account) }
            running = task
            await task.value
            guard self.account == account else { return }
            running = nil
        } while again
    }

    @ObservationIgnored private var again = false

    private func run(api: APIClient, account: String) async {
        refreshing = true
        defer { refreshing = false }
        do {
            let kept: Set<String>
            do {
                kept = try await walkSearch(api: api, account: account)
            } catch let failure as SearchUnavailable {
                // An older server's search, or one that refused: read every chat instead.
                print("LINDA library search unavailable, reading the chat list:", failure.underlying.localizedDescription)
                kept = try await walkChatList(api: api, account: account)
            }
            guard self.account == account, !Task.isCancelled else { return }
            // Chats the walk didn't reach no longer have documents (or were deleted).
            entries = entries.filter { kept.contains($0.key) }
            error = nil
            loaded = true
            Self.write(entries, account: account)
        } catch {
            guard self.account == account, !Task.isCancelled else { return }
            if !ErrorText.isCancellation(error.localizedDescription) { self.error = error.localizedDescription }
            loaded = true
        }
    }

    /// The search's matches page by page, until the first chat without a document tag.
    private func walkSearch(api: APIClient, account: String) async throws -> Set<String> {
        var kept: Set<String> = []
        for page in 1...50 {
            let hits: [ChatSummary]
            do {
                hits = try await api.get("/api/v1/chats/search", query: ["text": LibraryIndex.searchText, "page": "\(page)"])
            } catch let failure where page == 1 && !(failure is URLError) && !(failure is CancellationError) {
                // The server answered, but not with a list of chats (an error status, another shape).
                throw SearchUnavailable(underlying: failure)
            }
            var index = 0
            while index < hits.count {
                let batch = Array(hits[index..<min(index + Self.concurrency, hits.count)])
                index += batch.count
                try await read(batch, api: api, account: account)
                kept.formUnion(batch.map(\.id))
                // Matches come first: once one chat lacks the tag, the rest only matched the word.
                if batch.contains(where: { entries[$0.id]?.hasTag == false }) { return kept }
            }
            if hits.count < Self.pageSize { break }
        }
        return kept
    }

    /// Every chat (folders and pinned included), newest first, page by page.
    private func walkChatList(api: APIClient, account: String) async throws -> Set<String> {
        var kept: Set<String> = []
        for page in 1...200 {
            let list: [ChatSummary] = try await api.get("/api/v1/chats/", query: [
                "page": "\(page)", "include_folders": "true", "include_pinned": "true",
            ])
            let fresh = list.filter { !kept.contains($0.id) }
            if fresh.isEmpty { break }
            var index = 0
            while index < fresh.count {
                let batch = Array(fresh[index..<min(index + Self.concurrency, fresh.count)])
                index += batch.count
                try await read(batch, api: api, account: account)
            }
            kept.formUnion(fresh.map(\.id))
            if list.count < Self.pageSize { break }
        }
        return kept
    }

    /// Reads the chats that changed since they were last read, at the same time, and indexes them.
    private func read(_ chats: [ChatSummary], api: APIClient, account: String) async throws {
        let stale = chats.filter { LibraryIndex.needsFetch($0, cached: entries) }
        guard !stale.isEmpty else { return }
        let records = await withTaskGroup(of: (ChatSummary, ChatRecord?).self) { group in
            for chat in stale { group.addTask { (chat, try? await api.chat(chat.id)) } }
            var result: [(ChatSummary, ChatRecord?)] = []
            for await pair in group { result.append(pair) }
            return result
        }
        try Task.checkCancellation()
        guard self.account == account else { throw CancellationError() }
        for (summary, record) in records {
            guard let record else { continue }
            entries[summary.id] = LibraryIndex.entry(chatId: summary.id, title: record.title.isEmpty ? summary.title : record.title,
                                                     updatedAt: summary.updatedAt, chat: record.chat)
        }
        if !entries.isEmpty { loaded = true }
    }

    private struct SearchUnavailable: Error { var underlying: Error }

    // MARK: Saved copy

    private struct SavedFile: Codable {
        var version: Int
        var entries: [String: LibraryChatEntry]
    }

    private static let fileVersion = 1

    /// The account's key: the server and the user, hashed into a file name.
    static func accountKey(server: String, userId: String) -> String {
        let digest = SHA256.hash(data: Data("\(server)|\(userId)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func url(_ account: String) -> URL {
        let folder = AppPaths.support.appending(path: "Library", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(account).json")
    }

    /// The file is read and written off the main actor; its types' Codable conformances are the main
    /// actor's, so they're encoded and decoded here.
    private static func read(_ account: String) async -> [String: LibraryChatEntry]? {
        guard let data = await load(url(account)),
              let file = try? JSONDecoder().decode(SavedFile.self, from: data), file.version == fileVersion else { return nil }
        return file.entries
    }

    private static func write(_ entries: [String: LibraryChatEntry], account: String) {
        guard let data = try? JSONEncoder().encode(SavedFile(version: fileVersion, entries: entries)) else { return }
        let url = url(account)
        Task.detached(priority: .utility) { try? data.write(to: url, options: .atomic) }
    }

    @concurrent nonisolated private static func load(_ url: URL) async -> Data? {
        try? Data(contentsOf: url)
    }
}
