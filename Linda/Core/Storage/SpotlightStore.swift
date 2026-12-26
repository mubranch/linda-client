//
//  SpotlightStore.swift
//  Linda
//

import CoreSpotlight
import CryptoKit
import Foundation

/// Keeps the Spotlight index current with the account's chats (see `ChatSpotlight` for what an item holds).
///
/// The server's chat lists carry only titles, so each chat is read once for its text, four at a time in the
/// background, and again only when its `updated_at` changes. Which chats are indexed, and as of when, is kept in
/// one file (Application Support/Spotlight/index.json), so a launch reads only what changed while Linda was closed.
/// - Every load of the sidebar's lists indexes the chats in them that are new or changed.
/// - After signing in, and then at most every half hour, the whole chat list is walked: older chats the sidebar
///   hasn't loaded get indexed, and chats deleted or archived elsewhere go out.
final class SpotlightStore: NSObject, CSSearchableIndexDelegate {
    /// Each indexed chat's `updated_at` when it was read.
    private(set) var indexed: [String: Int] = [:]
    private var account: String?
    /// Chats waiting to be read, and the one task that reads them.
    private var waiting: [String: ChatSummary] = [:]
    private var worker: Task<Void, Never>?
    private var walk: Task<Void, Never>?
    private var lastWalk: Date?
    private var api: APIClient?
    /// Chats that couldn't be read, as of that `updated_at`: not asked for again until they change.
    private var unreadable: [String: Int] = [:]
    /// The saved copy is written and removed in order.
    private static let disk = DispatchQueue(label: "linda.spotlight.file", qos: .utility)

    static let concurrency = 4
    static let walkInterval: TimeInterval = 30 * 60
    /// 2: a chat is one item (documents were items of their own).
    private static let fileVersion = 2
    /// How many chats the server lists on a page.
    static let pageSize = 60

    /// The account's key: the server and the user, hashed.
    static func accountKey(server: String, userId: String) -> String {
        let digest = SHA256.hash(data: Data("\(server)|\(userId)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    override init() {
        super.init()
        // The system asks here when its index was lost or reset.
        CSSearchableIndex.default().indexDelegate = self
    }

    /// The lists the app just loaded: their new and changed chats are indexed, and the whole list is walked
    /// when that is due.
    func sync(_ chats: [ChatSummary], api: APIClient, account: String) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        self.api = api
        Task {
            await open(account)
            guard self.account == account, self.api === api else { return }
            enqueue(chats)
            if walk == nil, lastWalk.map({ Date().timeIntervalSince($0) > Self.walkInterval }) ?? true { startWalk(api: api, account: account) }
        }
    }

    /// Takes a deleted or archived chat out of the index.
    func remove(_ chatId: String) {
        waiting[chatId] = nil
        guard indexed.removeValue(forKey: chatId) != nil || account == nil else { return }
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [ChatSpotlight.chatDomain(chatId)])
        save()
    }

    /// Takes everything out of the index (signing out, another server or account, Delete All Chats).
    func clear() {
        stop()
        account = nil
        indexed = [:]
        let url = Self.url
        Self.disk.async { try? FileManager.default.removeItem(at: url) }
        CSSearchableIndex.default().deleteAllSearchableItems()
    }

    private func stop() {
        worker?.cancel(); worker = nil
        walk?.cancel(); walk = nil
        waiting = [:]
        unreadable = [:]
        lastWalk = nil
    }

    // MARK: Reading chats

    /// Loads what is indexed for this account. Another account's items (a session that ended without a sign-out
    /// here) and items of an older build go out first.
    private func open(_ account: String) async {
        guard self.account != account else { return }
        stop()
        self.account = account
        indexed = [:]
        let saved = await Self.read()
        guard self.account == account else { return }
        if let saved, saved.account == account, saved.version == Self.fileVersion {
            indexed = saved.chats
        } else {
            try? await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [ChatSpotlight.domain])
        }
    }

    private func enqueue(_ chats: [ChatSummary]) {
        for chat in ChatSpotlight.stale(chats, indexed: indexed) where unreadable[chat.id] != chat.updatedAt { waiting[chat.id] = chat }
        guard worker == nil, !waiting.isEmpty, let api, let account else { return }
        worker = Task(priority: .utility) {
            await self.drain(api: api, account: account)
            if self.account == account { self.worker = nil }
        }
    }

    private func drain(api: APIClient, account: String) async {
        while !waiting.isEmpty, !Task.isCancelled, self.account == account {
            // Newest first: what the person is most likely to look for.
            let batch = Array(waiting.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.concurrency))
            for chat in batch { waiting[chat.id] = nil }
            let records = await withTaskGroup(of: (ChatSummary, ChatRecord?).self) { group in
                for chat in batch { group.addTask { (chat, try? await api.chat(chat.id)) } }
                var result: [(ChatSummary, ChatRecord?)] = []
                for await pair in group { result.append(pair) }
                return result
            }
            guard !Task.isCancelled, self.account == account else { return }
            let index = CSSearchableIndex.default()
            for (summary, record) in records {
                guard let record, !record.archived else { unreadable[summary.id] = summary.updatedAt; continue }
                let items = ChatSpotlight.entries(summary, record: record).map { ChatSpotlight.item($0, chatId: summary.id) }
                do {
                    // Indexed before: its old item goes first.
                    if indexed[summary.id] != nil {
                        try await index.deleteSearchableItems(withDomainIdentifiers: [ChatSpotlight.chatDomain(summary.id)])
                    }
                    try await index.indexSearchableItems(items)
                    guard self.account == account else { return }
                    indexed[summary.id] = summary.updatedAt
                    ChatSpotlight.lastResult = "indexed \(indexed.count)"
                } catch {
                    ChatSpotlight.lastResult = "\(error)"
                }
            }
            save()
        }
    }

    /// Every chat on the server (folders and pinned included), page by page: the ones not indexed yet are read,
    /// and indexed ones no longer listed go out.
    private func startWalk(api: APIClient, account: String) {
        walk = Task(priority: .utility) {
            defer { if self.account == account { self.walk = nil } }
            var listed: Set<String> = []
            for page in 1...500 {
                guard let list: [ChatSummary] = try? await api.get("/api/v1/chats/", query: [
                    "page": "\(page)", "include_folders": "true", "include_pinned": "true",
                ]) else { return }
                guard !Task.isCancelled, self.account == account else { return }
                let fresh = list.filter { !listed.contains($0.id) }
                if fresh.isEmpty { break }
                listed.formUnion(fresh.map(\.id))
                self.enqueue(fresh)
                if list.count < Self.pageSize { break }
            }
            let gone = self.indexed.keys.filter { !listed.contains($0) }
            for id in gone { self.remove(id) }
            self.lastWalk = Date()
        }
    }

    // MARK: The system's requests

    /// The system lost its index (or asks for it again): everything is read once more.
    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void) {
        Task { @MainActor in self.reindexAll() }
        acknowledgementHandler()
    }

    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String],
                                     acknowledgementHandler: @escaping () -> Void) {
        Task { @MainActor in
            let chats = Set(identifiers.compactMap { id -> String? in
                switch ChatSpotlight.target(identifier: id) {
                case .chat(let chatId): chatId
                default: nil
                }
            })
            for id in chats { self.indexed[id] = nil }
            self.rewalk()
        }
        acknowledgementHandler()
    }

    private func reindexAll() {
        indexed = [:]
        save()
        rewalk()
    }

    private func rewalk() {
        guard let api, let account else { return }
        walk?.cancel()
        startWalk(api: api, account: account)
    }

    // MARK: Saved copy

    private struct SavedFile: Codable {
        var version: Int
        var account: String
        var chats: [String: Int]
    }

    private static var url: URL {
        let folder = AppPaths.support.appending(path: "Spotlight", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "index.json")
    }

    private func save() {
        guard let account, let data = try? JSONEncoder().encode(SavedFile(version: Self.fileVersion, account: account, chats: indexed)) else { return }
        let url = Self.url
        Self.disk.async { try? data.write(to: url, options: .atomic) }
    }

    private static func read() async -> SavedFile? {
        guard let data = await load(url) else { return nil }
        return try? JSONDecoder().decode(SavedFile.self, from: data)
    }

    @concurrent nonisolated private static func load(_ url: URL) async -> Data? {
        try? Data(contentsOf: url)
    }
}
