//
//  SidebarOrganization.swift
//  Linda
//
//  How the sidebar lays out chats, as Open WebUI 0.14's sidebar does: chats under date headings,
//  folders as a tree, unread marks and short ages.
//

import Foundation

/// Which chats the sidebar lists: active, archived or all. They're always newest first by last activity.
enum ChatListStatus: String, CaseIterable, Sendable { case active, archived, all }

/// Chats under one date heading.
struct ChatDateGroup: Identifiable, Equatable {
    var title: String
    var chats: [ChatSummary]
    /// The heading alone: each heading comes once, so a list section keeps its identity while chats move in and out.
    var id: String { title }
}

enum SidebarOrganization {
    /// Open WebUI's `getTimeRange`: Today, Yesterday, Previous 7 days, Previous 30 days, then the
    /// month's name this year, and the year for older ones.
    static func timeRange(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = now.timeIntervalSince(date) / 86_400
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        if days <= 7 { return "Previous 7 days" }
        if days <= 30 { return "Previous 30 days" }
        let year = calendar.component(.year, from: date)
        if year == calendar.component(.year, from: now) {
            let month = calendar.component(.month, from: date)
            return calendar.standaloneMonthSymbols[month - 1]
        }
        return String(year)
    }

    /// Chats newest first by last activity under their date headings, each chat once and each heading once (the
    /// list's sections and rows need ids that stay unique while chats are added, renamed and deleted).
    /// `excluding` leaves out chats shown elsewhere, such as Pinned.
    static func dateGroups(_ chats: [ChatSummary], excluding: Set<String> = [], now: Date = .now,
                           calendar: Calendar = .current) -> [ChatDateGroup] {
        var seen = excluding
        let ordered = chats.filter { seen.insert($0.id).inserted }
            .enumerated().sorted { $0.element.updatedAt != $1.element.updatedAt ? $0.element.updatedAt > $1.element.updatedAt : $0.offset < $1.offset }
            .map(\.element)
        var groups: [ChatDateGroup] = []
        for chat in ordered {
            let date = chat.updatedDate
            let title = timeRange(for: date, now: now, calendar: calendar)
            if groups.last?.title == title {
                groups[groups.count - 1].chats.append(chat)
            } else {
                groups.append(ChatDateGroup(title: title, chats: [chat]))
            }
        }
        return groups
    }

    /// Whether a chat has news the person hasn't seen: changed after they last read it, and neither
    /// open now nor still replying. `localReadAt` is a read this app made that the list doesn't show yet.
    static func isUnread(_ chat: ChatSummary, isOpen: Bool, isWorking: Bool, localReadAt: Int? = nil) -> Bool {
        if isOpen || isWorking { return false }
        let read = max(chat.lastReadAt.map(ChatSummary.seconds) ?? 0, localReadAt ?? 0)
        return read == 0 || chat.updatedSeconds > read
    }

    /// The web app's short age beside a chat: 1m at least, then m, h, d, w and y.
    static func shortAge(of date: Date, now: Date = .now) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        let minutes = seconds / 60, hours = minutes / 60, days = hours / 24
        let weeks = days / 7, years = days / 365
        if years > 0 { return "\(years)y" }
        if weeks > 0 { return "\(weeks)w" }
        if days > 0 { return "\(days)d" }
        if hours > 0 { return "\(hours)h" }
        if minutes > 0 { return "\(minutes)m" }
        return "1m"
    }

    /// An unread count as a badge shows it.
    static func badge(_ count: Int) -> String { count > 99 ? "99+" : String(count) }
}

/// A folder with its subfolders, for the sidebar's tree.
struct FolderNode: Identifiable, Equatable {
    var folder: ChatFolder
    var children: [FolderNode]
    var id: String { folder.id }

    /// Builds the tree from Open WebUI's flat list. A folder whose parent is missing, or whose parents
    /// loop back to it, sits at the top, as the server itself puts such folders back at the root.
    /// Folders are in alphabetical order at every level.
    static func tree(_ folders: [ChatFolder]) -> [FolderNode] {
        let ids = Set(folders.map(\.id))
        let parentById = Dictionary(folders.map { ($0.id, $0.parentId) }, uniquingKeysWith: { a, _ in a })

        func loops(_ id: String) -> Bool {
            var seen: Set<String> = [id]
            var current = parentById[id] ?? nil
            while let next = current {
                if next == id { return true }
                guard seen.insert(next).inserted else { return false }
                current = parentById[next] ?? nil
            }
            return false
        }

        var children: [String: [ChatFolder]] = [:]
        var roots: [ChatFolder] = []
        for folder in folders {
            if let parent = folder.parentId, ids.contains(parent), !loops(folder.id) {
                children[parent, default: []].append(folder)
            } else {
                roots.append(folder)
            }
        }

        func ordered(_ list: [ChatFolder]) -> [ChatFolder] {
            list.sorted { a, b in
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.id < b.id : order == .orderedAscending
            }
        }

        var visited: Set<String> = []
        func node(_ folder: ChatFolder) -> FolderNode {
            visited.insert(folder.id)
            let kids = ordered(children[folder.id] ?? []).filter { !visited.contains($0.id) }.map(node)
            return FolderNode(folder: folder, children: kids)
        }
        return ordered(roots).map(node)
    }

    /// This folder and every folder under it.
    var allIds: [String] { [folder.id] + children.flatMap(\.allIds) }
}

extension Array where Element == FolderNode {
    /// Every folder with its depth, parents before children, for pickers ("Move to folder").
    func flattened(depth: Int = 0) -> [(folder: ChatFolder, depth: Int)] {
        flatMap { [($0.folder, depth)] + $0.children.flattened(depth: depth + 1) }
    }
}
