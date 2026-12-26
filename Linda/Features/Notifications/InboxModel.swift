import Foundation

/// One notification from Open WebUI's inbox (the bell at the top of its sidebar), as
/// `/api/v1/notifications/inbox` returns it. The server keeps the list and what is seen and read; Linda keeps
/// nothing of its own.
struct InboxItem: Identifiable, Hashable, Sendable {
    var id: String
    /// What happened: comment.created, comment.replied, comment.mentioned, channel.mentioned, channel.replied,
    /// chat.mentioned, calendar.alert_triggered, automation.run_failed, task.assigned or system.announcement.
    var eventType: String
    var actorName: String?
    var resourceType: String?
    var resourceId: String?
    var objectType: String?
    var objectId: String?
    /// The name of what it is about (the chat, the automation, the calendar event).
    var title: String
    /// The start of the comment or message; an announcement's text.
    var preview: String
    var modelName: String?
    var messageId: String?
    var parentId: String?
    var createdAt: Date
    /// When it was made, as the server's text (nanoseconds): what Clear All remembers of the newest one.
    var createdStamp: String?
    /// Epoch nanoseconds as the server sends them (text, so nothing is rounded): when the bell was opened with
    /// this one in the list, and when it was clicked.
    var seenAt: String?
    var readAt: String?
    /// The server's own word, in the answer to opening the inbox, that this one was new since the last look.
    var serverNew: Bool?

    nonisolated init?(json: JSONValue) {
        guard let id = json["id"]?.string, let eventType = json["event_type"]?.string else { return nil }
        self.id = id
        self.eventType = eventType
        actorName = json["actor"]?["name"]?.string
        resourceType = json["resource_type"]?.string
        resourceId = json["resource_id"]?.string
        objectType = json["object_type"]?.string
        objectId = json["object_id"]?.string
        title = json["title"]?.string ?? ""
        let data = json["data"]
        let text = json["preview"]?.string ?? ""
        preview = text.isEmpty ? (data?["message"]?.string ?? "") : text
        modelName = data?["model_name"]?.string
        messageId = data?["message_id"]?.string
        parentId = data?["parent_id"]?.string
        createdAt = Self.date(json["created_at"]) ?? Date(timeIntervalSince1970: 0)
        createdStamp = Self.stamp(json["created_at"])
        seenAt = Self.stamp(json["seen_at"])
        readAt = Self.stamp(json["read_at"])
        serverNew = json["is_new"]?.bool
    }

    /// A time the server sends as text (nanoseconds), or leniently as a number.
    nonisolated static func stamp(_ value: JSONValue?) -> String? {
        if let text = value?.string { return text.isEmpty ? nil : text }
        if let number = value?.double { return String(format: "%.0f", number) }
        return nil
    }

    nonisolated static func date(_ value: JSONValue?) -> Date? {
        guard let number = stamp(value).flatMap(Double.init), number > 0 else { return nil }
        let seconds = number > 1e17 ? number / 1e9 : number > 1e11 ? number / 1e3 : number
        return Date(timeIntervalSince1970: seconds)
    }

    var isRead: Bool { readAt != nil }

    /// The line Open WebUI's bell shows for each kind.
    var headline: String {
        let name = actorName ?? "Unknown User"
        switch eventType {
        case "comment.created": return "\(name) commented"
        case "comment.replied", "channel.replied": return "\(name) replied"
        case "comment.mentioned", "channel.mentioned": return "\(name) mentioned you"
        case "chat.mentioned": return "\(modelName ?? "Assistant") mentioned you"
        case "calendar.alert_triggered": return "Upcoming event"
        case "automation.run_failed": return "Automation failed"
        case "task.assigned": return "\(name) assigned you a task"
        case "system.announcement": return "Announcement"
        default: return "Notification"
        }
    }

    var symbol: String {
        switch eventType {
        case "automation.run_failed": "alarm"
        case "calendar.alert_triggered": "calendar"
        case "task.assigned": "checklist"
        case "system.announcement": "megaphone"
        case "chat.mentioned", "channel.mentioned", "comment.mentioned": "at"
        default: "bubble.left"
        }
    }

    /// Where a click goes, as Open WebUI's bell: a chat and an automation open in Linda; what Linda has no page
    /// for (channels, the calendar, tasks) opens on the server's site.
    enum Target: Equatable {
        case chat(String)
        case automation(String)
        /// A path (with its query) on the Open WebUI site.
        case web(String)
    }

    var target: Target? {
        guard let resourceType, let resourceId else { return nil }
        func escaped(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? text
        }
        switch resourceType {
        case "chat":
            return .chat(resourceId)
        case "automation":
            return .automation(resourceId)
        case "channel":
            guard let objectId else { return .web("/channels/\(escaped(resourceId))") }
            return .web("/channels/\(escaped(resourceId))?message=\(escaped(objectId))&thread=\(escaped(parentId ?? objectId))")
        case "calendar":
            return .web("/calendar" + (objectId.map { "?event=\(escaped($0))" } ?? ""))
        case "task":
            return .web("/tasks/\(escaped(resourceId))")
        default:
            return nil
        }
    }
}

/// A page of the inbox, newest first.
struct InboxPage: Sendable {
    var items: [InboxItem]
    var nextCursor: String?
    /// With the answer to opening the inbox: how many are still unseen, and the time it was opened.
    var count: Int?
    var acknowledgedAt: String?

    nonisolated init(json: JSONValue) {
        items = (json["items"]?.array ?? []).compactMap(InboxItem.init(json:))
        nextCursor = json["next_cursor"]?.string
        count = json["count"]?.int
        acknowledgedAt = InboxItem.stamp(json["acknowledged_at"])
    }
}

// MARK: - Server

extension APIClient {
    /// How many notifications haven't been seen: the number on the bell.
    func inboxCount() async throws -> Int {
        try await get("/api/v1/notifications/inbox/count", as: JSONValue.self, reportsUnauthorized: false)["count"]?.int ?? 0
    }

    /// A page of the inbox without marking anything.
    func inbox(cursor: String? = nil) async throws -> InboxPage {
        InboxPage(json: try await get("/api/v1/notifications/inbox", query: cursor.map { ["cursor": $0] } ?? [:],
                                      as: JSONValue.self, reportsUnauthorized: false))
    }

    /// Opening the bell: everything in the inbox is now seen (the number goes to zero, in Open WebUI too), and
    /// the first page comes back with what was new.
    func openInbox() async throws -> InboxPage {
        InboxPage(json: try await post("/api/v1/notifications/inbox/open", as: JSONValue.self))
    }

    /// A click on one: it is read from now on. Answers the notification as it is now.
    func readInboxItem(_ id: String) async throws -> InboxItem? {
        // The request's path is escaped once, where the address is built.
        return InboxItem(json: try await patch("/api/v1/notifications/inbox/\(id)", as: JSONValue.self))
    }
}

/// The notifications cleared in Linda. Open WebUI's server (0.14.1) can't remove a notification, only mark it
/// read, so a cleared one is read there and left out here: the list of what is left out is kept in the person's
/// Open WebUI settings under Linda's own key, for the Mac and the iPhone to agree. Open WebUI's own bell still
/// lists them, as read. Clear All keeps one time instead of every id: everything up to the newest notification
/// there was is left out, and one that comes later shows.
struct ClearedNotifications: Equatable {
    static let key = "linda_cleared_notifications"
    /// The most ids kept: the oldest go first.
    static let limit = 500

    /// Everything made at or before this (the server's nanoseconds, as text) is cleared.
    var before: String?
    /// The ones cleared one by one since, oldest first.
    var ids: [String] = []

    init() {}

    init(json: JSONValue?) {
        before = InboxItem.stamp(json?["before"])
        ids = json?["ids"]?.array?.compactMap(\.string) ?? []
    }

    /// What is saved; nothing when nothing is cleared.
    var json: JSONValue? {
        guard before != nil || !ids.isEmpty else { return nil }
        var object: [String: JSONValue] = ["ids": .array(ids.map { .string($0) })]
        if let before { object["before"] = .string(before) }
        return .object(object)
    }

    /// Whether the first time is later than the second: both are whole numbers written out.
    static func later(_ a: String, than b: String) -> Bool {
        a.count != b.count ? a.count > b.count : a > b
    }

    /// Whether Clear All's time covers it, and so everything older as well.
    func covers(_ item: InboxItem) -> Bool { isBeforeLine(item) }

    private func isBeforeLine(_ item: InboxItem) -> Bool {
        guard let before, let stamp = item.createdStamp else { return false }
        return !Self.later(stamp, than: before)
    }

    func hides(_ item: InboxItem) -> Bool { isBeforeLine(item) || ids.contains(item.id) }

    mutating func clear(_ item: InboxItem) {
        guard !hides(item) else { return }
        ids.append(item.id)
    }

    /// Everything up to the newest of these.
    mutating func clearAll(_ items: [InboxItem]) {
        for stamp in items.compactMap(\.createdStamp) where before.map({ Self.later(stamp, than: $0) }) ?? true { before = stamp }
        // One without a time is kept by its id.
        for item in items where item.createdStamp == nil { clear(item) }
    }

    /// Drops what no longer needs keeping: ids the time already covers, ids the server no longer has (known
    /// only when its whole list is loaded: `complete`), and the oldest past the limit.
    mutating func prune(known items: [InboxItem], complete: Bool) {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ids = ids.filter { id in
            guard let item = byId[id] else { return !complete }
            return !isBeforeLine(item)
        }
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
    }
}
