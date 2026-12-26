//
//  ChatSpotlight.swift
//  Linda
//

import CoreSpotlight
import UniformTypeIdentifiers

/// What Linda puts in the system's Spotlight index, which is the only search Linda has: each chat (its title and
/// the text of its messages) and each automation (name). A result
/// picked in ⌘Space, or in the iPhone's Search, opens in Linda. The index is on this device only; signing out
/// takes everything out again.
///
/// This is the pure part: what an item holds and which item a picked result stands for. `SpotlightStore` reads
/// the chats and keeps the index current.
enum ChatSpotlight {
    /// Every chat's items are in a domain of their own under this one ("chats.<chat id>"), so all chats' go out with the parent.
    nonisolated static let domain = "chats"
    nonisolated static let automationDomain = "automations"
    nonisolated private static let chatPrefix = "chat:"
    nonisolated private static let automationPrefix = "automation:"
    /// The most text indexed for one chat.
    static let textLimit = 200_000
    /// How the last indexing went ("indexed 12", or the error), for the debug hook.
    nonisolated(unsafe) static var lastResult = ""

    /// What a picked result opens.
    enum Target: Equatable {
        case chat(String)
        case automation(String)
    }

    nonisolated static func chatDomain(_ chatId: String) -> String {
        domain + "." + chatId.replacingOccurrences(of: ".", with: "_")
    }

    nonisolated static func identifier(_ target: Target) -> String {
        switch target {
        case .chat(let id): chatPrefix + id
        case .automation(let id): automationPrefix + id
        }
    }

    nonisolated static func target(identifier id: String) -> Target? {
        if id.hasPrefix(chatPrefix) { return .chat(String(id.dropFirst(chatPrefix.count))) }
        if id.hasPrefix(automationPrefix) { return .automation(String(id.dropFirst(automationPrefix.count))) }
        return nil
    }

    /// What a Spotlight result's activity stands for.
    static func target(of activity: NSUserActivity) -> Target? {
        guard activity.activityType == CSSearchableItemActionType,
              let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return nil }
        return target(identifier: id)
    }

    // MARK: A chat's items

    /// What is indexed of one chat.
    struct Entry: Equatable {
        var identifier: String
        var title: String
        /// "Chat", shown as the result's kind.
        var kind: String
        /// The line under the title in a result.
        var summary: String
        /// Everything the result is found by, besides its title.
        var text: String
        var created: Date?
        var changed: Date
    }

    /// The chat's entry: its title, and what was said on its visible branch.
    static func entries(_ summary: ChatSummary, record: ChatRecord) -> [Entry] {
        let title = SkillMentions.readable(record.title.isEmpty ? summary.title : record.title)
        let path = visiblePath(messages(in: record.chat), currentId: record.chat["history"]?["currentId"]?.string)
        // What was said, without thinking and tool calls.
        let said = path.map { message in
            (role: message.role, text: OldDocumentTags.plain(message.role == "user" ? message.content : message.text)
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.text.isEmpty }
        let lastReply = said.last { $0.role != "user" }?.text ?? said.last?.text ?? ""
        let preview = self.preview(lastReply, lines: 3).replacingOccurrences(of: "\n", with: " ")
        return [Entry(identifier: identifier(.chat(summary.id)), title: title, kind: "Chat",
                      summary: preview.isEmpty ? "Chat in Linda" : String(preview.prefix(300)),
                      text: String(said.map(\.text).joined(separator: "\n\n").prefix(textLimit)),
                      created: Date(timeIntervalSince1970: TimeInterval(summary.createdSeconds)), changed: summary.updatedDate)]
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

    /// The first lines of a text as plain words, for the line under a result's title.
    static func preview(_ content: String, lines: Int) -> String {
        var out: [String] = []
        var fence = false
        for raw in content.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("<!--") { continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { fence.toggle(); continue }
            if fence || line.isEmpty || line.allSatisfy({ "-*_=|: ".contains($0) }) { continue }
            var text = Substring(line).drop { $0 == "#" || $0 == ">" }.drop { $0 == " " }
            if text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("+ ") { text = "• " + text.dropFirst(2) }
            let cleaned = String(text).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
            guard !cleaned.isEmpty else { continue }
            out.append(cleaned)
            if out.count == lines { break }
        }
        return out.joined(separator: "\n")
    }

    static func item(_ entry: Entry, chatId: String) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = entry.title
        attributes.kind = entry.kind
        attributes.contentDescription = entry.summary
        attributes.textContent = entry.text
        attributes.contentModificationDate = entry.changed
        attributes.contentCreationDate = entry.created
        return CSSearchableItem(uniqueIdentifier: entry.identifier, domainIdentifier: chatDomain(chatId), attributeSet: attributes)
    }

    /// The chats to read (again): never indexed, or changed since. A chat whose reply is still being written
    /// waits until it's done, and archived chats aren't indexed.
    nonisolated static func stale(_ chats: [ChatSummary], indexed: [String: Int]) -> [ChatSummary] {
        var seen = Set<String>()
        return chats.filter { chat in
            chat.archived != true && chat.active != true && indexed[chat.id] != chat.updatedAt && seen.insert(chat.id).inserted
        }
    }

    // MARK: Automations

    /// Makes the index hold exactly these automations, by name (the whole list is loaded at once, so ones deleted
    /// here or elsewhere go out with it).
    static func setAutomations(_ automations: [AutomationItem]) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let items = automations.map { automation in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = automation.name
            attributes.kind = "Automation"
            attributes.contentDescription = automation.isActive ? "Automation in Linda" : "Automation in Linda, paused"
            return CSSearchableItem(uniqueIdentifier: identifier(.automation(automation.id)), domainIdentifier: automationDomain,
                                    attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [automationDomain]) { _ in
            guard !items.isEmpty else { return }
            index.indexSearchableItems(items) { error in
                let note = error.map { "\($0)" } ?? "indexed \(items.count) automations"
                DispatchQueue.main.async { lastResult = note }
            }
        }
    }
}
