import Foundation
import Testing
@testable import Linda

/// The sidebar's layout rules, taken from Open WebUI 0.14's: date headings, the folder tree,
/// unread marks and short ages.
struct SidebarOrganizationTests {
    /// A fixed calendar and "now": Wednesday 16 December 2026, 15:00 UTC.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 15))!

    static func date(_ month: Int, _ day: Int, year: Int = 2026, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    static func chat(_ id: String, updated: Date, created: Date? = nil, lastRead: Int? = nil,
                     pending: Bool? = nil) -> ChatSummary {
        ChatSummary(id: id, title: id, updatedAt: Int(updated.timeIntervalSince1970),
                    createdAt: Int((created ?? updated).timeIntervalSince1970), lastReadAt: lastRead,
                    pendingApproval: pending)
    }

    func range(_ date: Date) -> String {
        SidebarOrganization.timeRange(for: date, now: Self.now, calendar: Self.calendar)
    }

    // MARK: Date headings

    @Test func timeRangesFollowOpenWebUI() {
        #expect(range(Self.date(12, 16, hour: 0)) == "Today")
        #expect(range(Self.date(12, 15, hour: 1)) == "Yesterday")
        #expect(range(Self.date(12, 14)) == "Previous 7 days")
        #expect(range(Self.date(12, 9, hour: 16)) == "Previous 7 days")
        #expect(range(Self.date(12, 9, hour: 14)) == "Previous 30 days")
        #expect(range(Self.date(11, 17)) == "Previous 30 days")
        #expect(range(Self.date(11, 15)) == "November")
        #expect(range(Self.date(1, 3)) == "January")
        #expect(range(Self.date(12, 20, year: 2025)) == "2025")
        #expect(range(Self.date(6, 1, year: 2019)) == "2019")
    }

    @Test func chatsGroupUnderHeadingsInListOrder() {
        let chats = [
            Self.chat("a", updated: Self.date(12, 16, hour: 14)),
            Self.chat("b", updated: Self.date(12, 16, hour: 9)),
            Self.chat("c", updated: Self.date(12, 15)),
            Self.chat("d", updated: Self.date(12, 12)),
            Self.chat("e", updated: Self.date(10, 2)),
            Self.chat("f", updated: Self.date(3, 2, year: 2024)),
        ]
        let groups = SidebarOrganization.dateGroups(chats, now: Self.now, calendar: Self.calendar)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "Previous 7 days", "October", "2024"])
        #expect(groups.map { $0.chats.map(\.id) } == [["a", "b"], ["c"], ["d"], ["e"], ["f"]])
    }

    @Test func chatsGroupByLastActivity() {
        let chats = [Self.chat("a", updated: Self.date(12, 16), created: Self.date(9, 1))]
        #expect(SidebarOrganization.dateGroups(chats, now: Self.now, calendar: Self.calendar).map(\.title) == ["Today"])
    }

    @Test func eachChatAndHeadingComesOnceNewestFirst() {
        let chats = [
            Self.chat("a", updated: Self.date(12, 16, hour: 9)),
            Self.chat("b", updated: Self.date(12, 1)),
            Self.chat("c", updated: Self.date(12, 16, hour: 10)),
            Self.chat("a", updated: Self.date(12, 16, hour: 9)),
            Self.chat("p", updated: Self.date(12, 16, hour: 11)),
        ]
        let groups = SidebarOrganization.dateGroups(chats, excluding: ["p"], now: Self.now, calendar: Self.calendar)
        #expect(groups.map(\.title) == ["Today", "Previous 30 days"])
        #expect(groups.map { $0.chats.map(\.id) } == [["c", "a"], ["b"]])
        #expect(Set(groups.map(\.id)).count == groups.count)
    }

    // MARK: Folder tree

    @Test func foldersNestByParent() {
        let folders = [
            ChatFolder(id: "w", name: "Work"),
            ChatFolder(id: "c", name: "Clients", parentId: "w"),
            ChatFolder(id: "a", name: "Acme", parentId: "c"),
            ChatFolder(id: "h", name: "Home"),
            ChatFolder(id: "b", name: "Admin", parentId: "w"),
        ]
        let tree = FolderNode.tree(folders)
        #expect(tree.map(\.folder.name) == ["Home", "Work"])
        let work = tree[1]
        #expect(work.children.map(\.folder.name) == ["Admin", "Clients"])
        #expect(work.children[1].children.map(\.folder.name) == ["Acme"])
        #expect(Set(work.allIds) == ["w", "c", "a", "b"])
        #expect(tree.flattened().map { "\($0.folder.id)\($0.depth)" } == ["h0", "w0", "b1", "c1", "a2"])
    }

    @Test func orphansAndLoopsGoToTheTop() {
        let folders = [
            ChatFolder(id: "o", name: "Orphan", parentId: "gone"),
            ChatFolder(id: "x", name: "X", parentId: "y"),
            ChatFolder(id: "y", name: "Y", parentId: "x"),
            ChatFolder(id: "s", name: "Self", parentId: "s"),
        ]
        let tree = FolderNode.tree(folders)
        // Every folder shows exactly once, none lost to the loop.
        let all = tree.flattened().map(\.folder.id)
        #expect(all.sorted() == ["o", "s", "x", "y"])
        #expect(tree.map(\.folder.id).contains("o"))
        #expect(tree.map(\.folder.id).contains("s"))
    }

    @Test func foldersSortByName() {
        let folders = [
            ChatFolder(id: "1", name: "beta", createdAt: 30, updatedAt: 10),
            ChatFolder(id: "2", name: "Alpha", createdAt: 10, updatedAt: 30),
            ChatFolder(id: "3", name: "folder 10", createdAt: 20, updatedAt: 20),
            ChatFolder(id: "4", name: "folder 9", createdAt: 5, updatedAt: 5),
        ]
        #expect(FolderNode.tree(folders).map(\.id) == ["2", "1", "4", "3"])
    }

    @Test func moveMenuNamesNestedFoldersByPath() {
        let folders = [
            ChatFolder(id: "w", name: "Work"),
            ChatFolder(id: "c", name: "Clients", parentId: "w"),
        ]
        #expect(MoveToFolderMenu.paths(folders).map(\.path) == ["Work", "Work › Clients"])
    }

    @Test func foldersDecodeFromOpenWebUI() throws {
        let json = #"""
        [{"id":"f1","user_id":"u","name":"Work","meta":null,"parent_id":null,"is_expanded":true,
          "unread_count":3,"created_at":1700000000,"updated_at":1700000500},
         {"id":"f2","user_id":"u","name":"Sub","parent_id":"f1","created_at":1,"updated_at":2}]
        """#
        let folders = try JSONDecoder().decode([ChatFolder].self, from: Data(json.utf8))
        #expect(folders[0].isExpanded && folders[0].unreadCount == 3 && folders[0].parentId == nil)
        #expect(folders[1].parentId == "f1" && !folders[1].isExpanded && folders[1].unreadCount == 0)
    }

    @Test func chatListRowsDecodeReadAndActivity() throws {
        let json = #"""
        [{"id":"c","title":"T","updated_at":200,"created_at":100,"last_read_at":150,
          "active":true,"pending_approval":false,"archived":false}]
        """#
        let chat = try #require(try JSONDecoder().decode([ChatSummary].self, from: Data(json.utf8)).first)
        #expect(chat.lastReadAt == 150 && chat.active == true && chat.pendingApproval == false)
    }

    // MARK: Unread

    @Test func unreadWhenChangedSinceLastRead() {
        let chat = ChatSummary(id: "c", title: "", updatedAt: 200, createdAt: 100, lastReadAt: 150)
        #expect(SidebarOrganization.isUnread(chat, isOpen: false, isWorking: false))
        var read = chat
        read.lastReadAt = 200
        #expect(!SidebarOrganization.isUnread(read, isOpen: false, isWorking: false))
    }

    @Test func neverReadOrMarkedUnreadCounts() {
        let never = ChatSummary(id: "c", title: "", updatedAt: 200, createdAt: 100, lastReadAt: nil)
        let marked = ChatSummary(id: "c", title: "", updatedAt: 200, createdAt: 100, lastReadAt: 0)
        #expect(SidebarOrganization.isUnread(never, isOpen: false, isWorking: false))
        #expect(SidebarOrganization.isUnread(marked, isOpen: false, isWorking: false))
    }

    @Test func openOrWorkingChatsAreNotUnread() {
        let chat = ChatSummary(id: "c", title: "", updatedAt: 200, createdAt: 100, lastReadAt: 150)
        #expect(!SidebarOrganization.isUnread(chat, isOpen: true, isWorking: false))
        #expect(!SidebarOrganization.isUnread(chat, isOpen: false, isWorking: true))
    }

    @Test func aReadMadeHereCountsUntilTheChatChangesAgain() {
        let chat = ChatSummary(id: "c", title: "", updatedAt: 200, createdAt: 100, lastReadAt: 150)
        #expect(!SidebarOrganization.isUnread(chat, isOpen: false, isWorking: false, localReadAt: 210))
        var newer = chat
        newer.updatedAt = 300
        #expect(SidebarOrganization.isUnread(newer, isOpen: false, isWorking: false, localReadAt: 210))
    }

    @Test func nanosecondStampsCompareAsSeconds() {
        let chat = ChatSummary(id: "c", title: "", updatedAt: 200_000_000_000, createdAt: 0, lastReadAt: 250)
        #expect(!SidebarOrganization.isUnread(chat, isOpen: false, isWorking: false))
    }

    // MARK: Ages

    @Test func shortAgesMatchTheWebApp() {
        let now = Self.now
        func age(_ seconds: TimeInterval) -> String { SidebarOrganization.shortAge(of: now.addingTimeInterval(-seconds), now: now) }
        #expect(age(5) == "1m")
        #expect(age(-30) == "1m")
        #expect(age(59 * 60) == "59m")
        #expect(age(7 * 3600 + 5) == "7h")
        #expect(age(86_400 * 1.5) == "1d")
        #expect(age(86_400 * 6) == "6d")
        #expect(age(86_400 * 15) == "2w")
        #expect(age(86_400 * 400) == "1y")
        #expect(SidebarOrganization.badge(7) == "7")
        #expect(SidebarOrganization.badge(120) == "99+")
    }

    // MARK: Drags

    @Test func onlyChatDragsMoveChats() {
        #expect(SidebarDrag.chatIds([SidebarDrag.payload("abc"), "hello", "linda-chat:"]) == ["abc"])
    }

    /// Search, Quick Ask and Recents take chats from every list (folders and Pinned too), each once, latest first.
    @Test func recentsMergeEveryListLatestFirst() {
        let pinned = Self.chat("pinned", updated: Self.date(12, 10))
        let plain = Self.chat("plain", updated: Self.date(12, 14))
        let inFolder = Self.chat("folder", updated: Self.date(12, 16))
        let merged = AppModel.mergedRecents([[pinned], [plain, pinned], [inFolder]])
        #expect(merged.map(\.id) == ["folder", "plain", "pinned"])
    }

    @Test func deletingAChatAlreadyGoneIsNotAnError() {
        #expect(AppModel.chatAlreadyGone(status: 404))
        #expect(!AppModel.chatAlreadyGone(status: 401))
        #expect(!AppModel.chatAlreadyGone(status: 500))
        #expect(!AppModel.chatAlreadyGone(status: nil))
    }

    @Test func readOnlySharedFolderOffersOnlyMarkAllAsRead() {
        #expect(ChatFolder(id: "o", name: "Mine").actions == [.newSubfolder, .rename, .markRead, .delete])
        #expect(ChatFolder(id: "w", name: "Shared", ownerName: "Ann", writeAccess: true).actions
                == [.newSubfolder, .rename, .markRead, .delete])
        let readOnly = ChatFolder(id: "r", name: "Shared", ownerName: "Ann", writeAccess: false)
        #expect(readOnly.actions == [.markRead])
        #expect(!readOnly.takesChats)
        #expect(ChatFolder(id: "o", name: "Mine").takesChats)
    }

    @Test func sharedFoldersShowAPersonBesideTheFolder() {
        #expect(ChatFolder(id: "o", name: "Mine").symbol == "folder")
        #expect(ChatFolder(id: "w", name: "Team", ownerName: "Ann", writeAccess: true).symbol == "folder.and.person")
        #expect(ChatFolder(id: "r", name: "Team", ownerName: "Ann", writeAccess: false).symbol == "folder.and.person")
    }

    @Test func folderListReadsSharingFromTheServer() throws {
        let json = #"[{"id":"a","name":"Mine","write_access":true},{"id":"b","name":"Team","owner_name":"Ann","write_access":false},{"id":"c","name":"Old"}]"#
        let folders = try JSONDecoder().decode([ChatFolder].self, from: Data(json.utf8))
        #expect(folders.map(\.isShared) == [false, true, false])
        #expect(folders.map(\.writeAccess) == [true, false, true])
    }

    /// Pinned chats show in the order the person gave them in the web app (settings pinnedOrder, or the older
    /// pinnedNotesOrder), the rest after them in the server's order.
    @Test func pinnedChatsFollowTheSavedOrder() {
        let chats = ["a", "b", "c", "d"].map { ChatSummary(id: $0, title: $0, updatedAt: 0, createdAt: 0) }
        #expect(AppModel.pinnedInOrder(chats, settings: ["pinnedOrder": ["c", "note-1", "a"]]).map(\.id) == ["c", "a", "b", "d"])
        #expect(AppModel.pinnedInOrder(chats, settings: ["pinnedNotesOrder": ["d"]]).map(\.id) == ["d", "a", "b", "c"])
        #expect(AppModel.pinnedInOrder(chats, settings: [:]).map(\.id) == ["a", "b", "c", "d"])
    }

}

#if os(macOS)
/// A row's ⋯ button stays a moment after the pointer leaves, and while its menu is open.
struct SidebarRowHoverTests {
    @Test func buttonLingersAfterThePointerLeaves() {
        var hover = SidebarRowHover()
        #expect(!hover.showsMenuButton)
        let startsOnEnter = hover.pointer(inside: true)
        #expect(!startsOnEnter)
        #expect(hover.showsMenuButton)
        let startsOnLeave = hover.pointer(inside: false)
        #expect(startsOnLeave)   // starts the linger delay
        #expect(hover.showsMenuButton)
        hover.lingerEnded()
        #expect(!hover.showsMenuButton)
    }

    @Test func comingBackDuringTheDelayKeepsTheButton() {
        var hover = SidebarRowHover()
        _ = hover.pointer(inside: true)
        _ = hover.pointer(inside: false)
        _ = hover.pointer(inside: true)
        hover.lingerEnded()   // a delay that wasn't cancelled in time
        #expect(hover.showsMenuButton)
    }

    @Test func openMenuKeepsTheButtonUntilItCloses() {
        var hover = SidebarRowHover()
        _ = hover.pointer(inside: true)
        hover.menuOpen = true
        _ = hover.pointer(inside: false)
        hover.lingerEnded()
        #expect(hover.showsMenuButton)
        hover.menuOpen = false
        #expect(!hover.showsMenuButton)
    }
}
#endif
