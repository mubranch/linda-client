import Foundation
import Testing
@testable import Linda

/// Open WebUI's inbox as Linda reads it: the rows of `/api/v1/notifications/inbox`, their wording and where a
/// click goes (taken from Open WebUI 0.14.1's InboxPanel and InboxHost).
struct InboxTests {
    static func row(_ id: String, _ event: String, resource: (String, String)? = nil, object: (String, String)? = nil,
                    actor: String? = nil, title: String = "", preview: String = "", data: String = "{}",
                    created: String = "1798128000000000000", seen: String? = nil, read: String? = nil, isNew: Bool? = nil) -> String {
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return """
        {"id":"\(id)","user_id":"u","event_type":"\(event)","event_key":"k-\(id)","actor_type":"\(actor == nil ? "system" : "user")",
         "actor_id":\(actor == nil ? "null" : "\"a1\""),"actor":\(actor.map { "{\"id\":\"a1\",\"name\":\"\($0)\"}" } ?? "null"),
         "resource_type":\(text(resource?.0)),"resource_id":\(text(resource?.1)),"object_type":\(text(object?.0)),"object_id":\(text(object?.1)),
         "title":"\(title)","preview":"\(preview)","data":\(data),"created_at":"\(created)","updated_at":"\(created)",
         "seen_at":\(text(seen)),"read_at":\(text(read))\(isNew.map { ",\"is_new\":\($0)" } ?? "")}
        """
    }

    @Test func aClearedListHidesItsIdsAndEverythingUpToClearAll() throws {
        let old = try Self.item(Self.row("old", "system.announcement", created: "1798128000000000000"))
        let mid = try Self.item(Self.row("mid", "system.announcement", created: "1798128000000000005"))
        let new = try Self.item(Self.row("new", "system.announcement", created: "1798128000000000009"))
        var cleared = ClearedNotifications()
        #expect(cleared.json == nil)
        cleared.clear(old)
        #expect(cleared.hides(old) && !cleared.hides(mid))
        cleared.clearAll([mid, old])
        #expect(cleared.before == "1798128000000000005")
        // One that came after Clear All shows.
        #expect(cleared.hides(mid) && cleared.hides(old) && !cleared.hides(new))
        // The id the time covers is dropped.
        cleared.prune(known: [new, mid, old], complete: true)
        #expect(cleared.ids.isEmpty)
        #expect(ClearedNotifications(json: cleared.json) == cleared)
        // A shorter number is earlier, whatever its digits.
        #expect(ClearedNotifications.later("1000", than: "999"))
    }

    @Test func aClearedListDropsWhatTheServerNoLongerHas() throws {
        let a = try Self.item(Self.row("a", "system.announcement"))
        var cleared = ClearedNotifications()
        cleared.ids = ["gone", "a"]
        // Part of the list only: "gone" may be on a later page.
        cleared.prune(known: [a], complete: false)
        #expect(cleared.ids == ["gone", "a"])
        cleared.prune(known: [a], complete: true)
        #expect(cleared.ids == ["a"])
        cleared.ids = (0..<600).map { "n\($0)" }
        cleared.prune(known: [], complete: false)
        #expect(cleared.ids.count == ClearedNotifications.limit && cleared.ids.last == "n599")
    }

    static func item(_ json: String) throws -> InboxItem {
        try #require(InboxItem(json: try JSONValue.parse(Data(json.utf8))))
    }

    @Test func aFailedAutomationReadsAsOpenWebUIShowsIt() throws {
        let item = try Self.item(Self.row("n1", "automation.run_failed", resource: ("automation", "auto1"), object: ("automation_run", "run1"),
                                          title: "Weekly reading list", seen: "1798128000000000001"))
        #expect(item.headline == "Automation failed")
        #expect(item.title == "Weekly reading list")
        #expect(item.target == .automation("auto1"))
        #expect(!item.isRead)
        #expect(item.seenAt == "1798128000000000001")
        // Nanoseconds, as text: 1798128000 seconds.
        #expect(item.createdAt == Date(timeIntervalSince1970: 1_798_128_000))
    }

    @Test func eachKindHasOpenWebUIsWording() throws {
        func headline(_ event: String, actor: String? = "Julie", data: String = "{}") throws -> String {
            try Self.item(Self.row("n", event, actor: actor, data: data)).headline
        }
        #expect(try headline("comment.created") == "Julie commented")
        #expect(try headline("comment.replied") == "Julie replied")
        #expect(try headline("channel.replied") == "Julie replied")
        #expect(try headline("comment.mentioned") == "Julie mentioned you")
        #expect(try headline("channel.mentioned") == "Julie mentioned you")
        #expect(try headline("chat.mentioned", actor: nil, data: #"{"model_name":"NemoChonk","message_id":"m1"}"#) == "NemoChonk mentioned you")
        #expect(try headline("chat.mentioned", actor: nil) == "Assistant mentioned you")
        #expect(try headline("calendar.alert_triggered", actor: nil) == "Upcoming event")
        #expect(try headline("task.assigned") == "Julie assigned you a task")
        #expect(try headline("system.announcement", actor: nil) == "Announcement")
        #expect(try headline("comment.created", actor: nil) == "Unknown User commented")
        #expect(try headline("something.new", actor: nil) == "Notification")
    }

    @Test func aClickGoesWhereOpenWebUIsDoes() throws {
        // A mention in a chat, and a comment on a chat: the chat.
        #expect(try Self.item(Self.row("n", "chat.mentioned", resource: ("chat", "c1"), object: ("chat_message", "c1-m1"),
                                       data: #"{"model_name":"M","message_id":"m1"}"#)).target == .chat("c1"))
        #expect(try Self.item(Self.row("n", "comment.created", resource: ("chat", "c1"), object: ("comment", "k1"))).target == .chat("c1"))
        // What Linda has no page for: the page on the server's site, with Open WebUI's own addresses.
        #expect(try Self.item(Self.row("n", "channel.replied", resource: ("channel", "ch 1"), object: ("message", "m2"),
                                       data: #"{"parent_id":"m1"}"#)).target == .web("/channels/ch%201?message=m2&thread=m1"))
        #expect(try Self.item(Self.row("n", "channel.mentioned", resource: ("channel", "ch1"), object: ("message", "m2"))).target
                == .web("/channels/ch1?message=m2&thread=m2"))
        #expect(try Self.item(Self.row("n", "calendar.alert_triggered", resource: ("calendar", "cal"), object: ("calendar_event", "e1"),
                                       data: #"{"start_at":1}"#)).target == .web("/calendar?event=e1"))
        #expect(try Self.item(Self.row("n", "task.assigned", resource: ("task", "t1"), object: ("task", "t1"), data: #"{"number":4}"#)).target
                == .web("/tasks/t1"))
        // An announcement points nowhere; a comment on a note has no page in Linda.
        #expect(try Self.item(Self.row("n", "system.announcement", data: #"{"message":"Back up tonight"}"#)).target == nil)
        #expect(try Self.item(Self.row("n", "comment.created", resource: ("note", "n1"), object: ("comment", "k1"))).target == nil)
    }

    @Test func anAnnouncementsTextIsItsPreview() throws {
        let item = try Self.item(Self.row("n", "system.announcement", data: #"{"message":"Back up tonight"}"#))
        #expect(item.preview == "Back up tonight")
        #expect(item.resourceType == nil)
    }

    @Test func aPageKeepsItsCursorAndCount() throws {
        let page = InboxPage(json: try JSONValue.parse(Data("""
        {"items":[\(Self.row("a", "system.announcement", data: #"{"message":"x"}"#, isNew: true)),{"bad":1}],
         "next_cursor":"1798128000000000000:a","count":0,"acknowledged_count":1,"acknowledged_at":"1798128000000000009"}
        """.utf8)))
        #expect(page.items.map(\.id) == ["a"])
        #expect(page.items.first?.serverNew == true)
        #expect(page.nextCursor == "1798128000000000000:a")
        #expect(page.count == 0)
        #expect(page.acknowledgedAt == "1798128000000000009")
    }
}

/// The inbox against a stubbed server: nothing here reaches a real one.
extension StubServerTests {
    private func inboxAPI() -> APIClient { APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t") }

    private func stubbed(_ routes: [String: (Int, String)], _ body: () async throws -> Void) async rethrows {
        StubServer.routes = routes
        StubServer.bodies = [:]
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        try await body()
    }

    @Test func theBadgeIsTheServersUnseenCount() async {
        let store = InboxStore()
        await stubbed(["GET /api/v1/notifications/inbox/count": (200, #"{"count":3}"#)]) {
            await store.refreshCount(api: inboxAPI())
        }
        #expect(store.count == 3)
        #expect(!store.unavailable)
        // Offline, the last known number stays.
        await stubbed(["GET /api/v1/notifications/inbox/count": (500, #"{"detail":"down"}"#)]) {
            await store.refreshCount(api: inboxAPI())
        }
        #expect(store.count == 3)
    }

    @Test func notificationsSwitchedOffOnTheServerHideTheRow() async {
        let store = InboxStore()
        // Open WebUI answers 404 for the inbox while notifications.enable is off.
        await stubbed([:]) {
            await store.refreshCount(api: inboxAPI())
            await store.open(api: inboxAPI())
        }
        #expect(store.unavailable)
        #expect(store.count == 0)
        #expect(store.items.isEmpty)
    }

    @Test func showingThePageOpensTheInboxOnTheServer() async {
        let store = InboxStore()
        let opened = """
        {"items":[\(InboxTests.row("new", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"),
                                   title: "Friday wrap-up", seen: "1798128000000000009", isNew: true)),
                  \(InboxTests.row("old", "system.announcement", data: #"{"message":"Hello"}"#, created: "1798000000000000000",
                                   seen: "1798000000000000001", read: "1798000000000000002", isNew: false))],
         "next_cursor":null,"count":0,"acknowledged_count":1,"acknowledged_at":"1798128000000000009"}
        """
        await stubbed([
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":1}"#),
            "POST /api/v1/notifications/inbox/open": (200, opened),
        ]) {
            await store.refreshCount(api: inboxAPI())
            #expect(store.count == 1)
            await store.open(api: inboxAPI())
        }
        // Seen now, on the server: the badge is gone, and what was new keeps its dot while the page shows.
        #expect(store.count == 0)
        #expect(store.items.map(\.id) == ["new", "old"])
        #expect(store.isNew(store.items[0]))
        #expect(!store.isNew(store.items[1]))
        #expect(store.loaded)
    }

    @Test func aChangeOnTheServerReloadsTheListWithoutMarkingIt() async throws {
        let store = InboxStore()
        let first = InboxTests.row("a", "system.announcement", data: #"{"message":"One"}"#, seen: "5", isNew: true)
        await stubbed(["POST /api/v1/notifications/inbox/open":
                        (200, #"{"items":[\#(first)],"next_cursor":null,"count":0,"acknowledged_count":1,"acknowledged_at":"5"}"#)]) {
            await store.open(api: inboxAPI())
        }
        store.showing = true
        // Open WebUI (or another device) got a new one and sent notifications:changed: only reads follow, so the
        // new one stays unseen and counts on the badge. No /open route is stubbed here: asking it would empty the list.
        let second = InboxTests.row("b", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"), title: "Daily")
        let seenFirst = InboxTests.row("a", "system.announcement", data: #"{"message":"One"}"#, seen: "5")
        await stubbed([
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":1}"#),
            "GET /api/v1/notifications/inbox": (200, #"{"items":[\#(second),\#(seenFirst)],"next_cursor":null}"#),
        ]) {
            store.changed(api: inboxAPI(), delay: .zero)
            for _ in 0..<200 where store.items.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(store.items.map(\.id) == ["b", "a"])
        #expect(store.count == 1)
        #expect(store.isNew(store.items[0]))
        // Seen by this page's opening: still marked new while the page shows.
        #expect(store.isNew(store.items[1]))
        #expect(!store.unavailable)
    }

    @Test func somethingReadInOpenWebUIShowsAsReadHere() async {
        let store = InboxStore()
        let unread = InboxTests.row("a", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"), seen: "5", isNew: false)
        await stubbed(["POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(unread)],"next_cursor":null,"count":0,"acknowledged_at":"6"}"#)]) {
            await store.open(api: inboxAPI())
        }
        #expect(store.items.first?.isRead == false)
        store.showing = true
        let read = InboxTests.row("a", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"), seen: "5", read: "7")
        await stubbed([
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":0}"#),
            "GET /api/v1/notifications/inbox": (200, #"{"items":[\#(read)],"next_cursor":null}"#),
        ]) {
            store.changed(api: inboxAPI(), delay: .zero)
            for _ in 0..<200 where store.items.first?.isRead != true { try? await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(store.items.first?.isRead == true)
    }

    @Test func aClickMarksItReadOnTheServer() async {
        let store = InboxStore()
        let unread = InboxTests.row("a b", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"))
        let read = InboxTests.row("a b", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"), seen: "7", read: "7")
        var answer: InboxItem?
        await stubbed([
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(unread)],"next_cursor":null,"count":0,"acknowledged_at":"6"}"#),
            "PATCH /api/v1/notifications/inbox/a%20b": (200, read),
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":0}"#),
        ]) {
            await store.open(api: inboxAPI())
            answer = await store.read(store.items[0], api: inboxAPI())
        }
        #expect(answer?.isRead == true)
        #expect(answer?.target == .automation("a1"))
        #expect(store.items.first?.readAt == "7")
        #expect(store.error == nil)
    }

    @Test func aNotificationThatIsGoneSaysSoAndOpensNothing() async {
        let store = InboxStore()
        let unread = InboxTests.row("a", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"))
        var answer: InboxItem?
        await stubbed([
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(unread)],"next_cursor":null,"count":0}"#),
            "PATCH /api/v1/notifications/inbox/a": (404, #"{"detail":"Notification not found"}"#),
        ]) {
            await store.open(api: inboxAPI())
            answer = await store.read(store.items[0], api: inboxAPI())
        }
        #expect(answer == nil)
        #expect(store.error == "Notification not found")
    }

    @Test func markAllAsReadMarksEachUnreadOneOnTheServer() async {
        let store = InboxStore()
        func row(_ id: String, read: String? = nil) -> String {
            InboxTests.row(id, "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r-" + id), seen: "5", read: read)
        }
        await stubbed([
            // The second unread one is on the next page: it is read through first.
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(row("a")),\#(row("b", read: "6"))],"next_cursor":"9:b","count":0,"acknowledged_at":"5"}"#),
            "GET /api/v1/notifications/inbox": (200, #"{"items":[\#(row("c"))],"next_cursor":null}"#),
            "PATCH /api/v1/notifications/inbox/a": (200, row("a", read: "8")),
            // Gone meanwhile: skipped, not an error.
            "PATCH /api/v1/notifications/inbox/c": (404, #"{"detail":"Notification not found"}"#),
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":0}"#),
        ]) {
            await store.open(api: inboxAPI())
            #expect(store.unreadCount == 1)
            await store.readAll(api: inboxAPI())
        }
        #expect(store.items.map(\.id) == ["a", "b", "c"])
        #expect(store.items[0].readAt == "8")
        // Already read: left as it was.
        #expect(store.items[1].readAt == "6")
        #expect(store.error == nil)
        #expect(!store.markingAll)
    }

    @Test func theNextPageFollowsTheCursor() async {
        let store = InboxStore()
        let a = InboxTests.row("a", "system.announcement", data: #"{"message":"A"}"#, seen: "1")
        let b = InboxTests.row("b", "system.announcement", data: #"{"message":"B"}"#, seen: "1")
        await stubbed([
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(a)],"next_cursor":"9:a","count":0,"acknowledged_at":"2"}"#),
            "GET /api/v1/notifications/inbox": (200, #"{"items":[\#(a),\#(b)],"next_cursor":null}"#),
        ]) {
            await store.open(api: inboxAPI())
            #expect(store.nextCursor == "9:a")
            await store.loadMore(api: inboxAPI())
        }
        // One already in the list isn't added twice.
        #expect(store.items.map(\.id) == ["a", "b"])
        #expect(store.nextCursor == nil)
    }

    private func sentSettings() throws -> JSONValue {
        try JSONValue.parse(try #require(StubServer.bodies["POST /api/v1/users/user/settings/update"]))
    }

    /// Clear on one notification: off the page, read on the server, and saved as cleared under Linda's own
    /// key with what another device cleared meanwhile; no other setting is sent.
    @Test func clearingOneMarksItReadAndSavesItWithTheOtherDevicesOnes() async throws {
        let store = InboxStore()
        let settings = UserSettings()
        let a = InboxTests.row("a", "system.announcement", created: "20", seen: "5")
        let b = InboxTests.row("b", "system.announcement", created: "10", seen: "5", read: "6")
        let update = "POST /api/v1/users/user/settings/update"
        try await stubbed([
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(a),\#(b)],"next_cursor":null,"count":0,"acknowledged_at":"5"}"#),
            "GET /api/v1/users/user/settings": (200, #"{"ui":{"system":"mine"}}"#),
            update: (200, #"{}"#),
            "PATCH /api/v1/notifications/inbox/a": (200, InboxTests.row("a", "system.announcement", created: "20", seen: "5", read: "8")),
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":0}"#),
        ]) {
            let api = inboxAPI()
            await settings.load(api: api)
            await store.open(api: api)
            // Another device cleared "x" since these settings were read.
            StubServer.routes["GET /api/v1/users/user/settings"] = (200, #"{"ui":{"system":"mine","linda_cleared_notifications":{"ids":["x"]}}}"#)
            let item = try #require(store.items.first)
            await store.clear([item], all: false, settings: settings, api: api)
            while StubServer.bodies[update] == nil { await Task.yield() }
            for _ in 0..<50 { await Task.yield() }
        }
        let cleared = ClearedNotifications(json: settings.ui[ClearedNotifications.key])
        #expect(store.shown(cleared).map(\.id) == ["b"])
        #expect(store.items.first?.readAt == "8")
        let sent = try #require(try sentSettings()["ui"]?.object)
        #expect(Array(sent.keys) == [ClearedNotifications.key])
        // The server's whole list is loaded and has no "x": it is dropped.
        #expect(sent[ClearedNotifications.key]?["ids"]?.array?.compactMap(\.string) == ["a"])
        // Undo brings it back, still read.
        store.undoClear(settings: settings)
        #expect(store.shown(ClearedNotifications(json: settings.ui[ClearedNotifications.key])).map(\.id) == ["a", "b"])
        settings.reset()
        StubServer.bodies = [:]
    }

    /// Clear All: everything is read on the server and one time is saved; a notification that comes
    /// afterwards shows, and Undo brings the cleared ones back.
    @Test func clearAllKeepsOneTimeAndANewOneStillShows() async throws {
        let store = InboxStore()
        let settings = UserSettings()
        func row(_ id: String, _ created: String, read: String? = nil) -> String {
            InboxTests.row(id, "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r-" + id), created: created, seen: "5", read: read)
        }
        let update = "POST /api/v1/users/user/settings/update"
        try await stubbed([
            "POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(row("b", "20")),\#(row("a", "10", read: "6"))],"next_cursor":null,"count":0,"acknowledged_at":"5"}"#),
            "GET /api/v1/users/user/settings": (200, #"{"ui":{"linda_cleared_notifications":{"ids":["a"]}}}"#),
            update: (200, #"{}"#),
            "PATCH /api/v1/notifications/inbox/b": (200, row("b", "20", read: "8")),
            "GET /api/v1/notifications/inbox/count": (200, #"{"count":0}"#),
            "GET /api/v1/notifications/inbox": (200, #"{"items":[\#(row("c", "30")),\#(row("b", "20", read: "8")),\#(row("a", "10", read: "6"))],"next_cursor":null}"#),
        ]) {
            let api = inboxAPI()
            await settings.load(api: api)
            await store.open(api: api)
            var cleared = ClearedNotifications(json: settings.ui[ClearedNotifications.key])
            #expect(store.shown(cleared).map(\.id) == ["b"])
            await store.clear(store.shown(cleared), all: true, settings: settings, api: api)
            while StubServer.bodies[update] == nil { await Task.yield() }
            for _ in 0..<50 { await Task.yield() }
            cleared = ClearedNotifications(json: settings.ui[ClearedNotifications.key])
            #expect(cleared.before == "20" && cleared.ids.isEmpty)
            #expect(store.shown(cleared).isEmpty)
            #expect(store.items.first?.readAt == "8")
            let sent = try #require(try sentSettings()["ui"]?.object)
            #expect(sent[ClearedNotifications.key]?["before"]?.string == "20")
            // A new one arrives.
            await store.reload(api: api)
            #expect(store.shown(cleared).map(\.id) == ["c"])
            store.undoClear(settings: settings)
            cleared = ClearedNotifications(json: settings.ui[ClearedNotifications.key])
            // As before the clear: "a" was cleared on its own earlier.
            #expect(store.shown(cleared).map(\.id) == ["c", "b"])
        }
        settings.reset()
        StubServer.bodies = [:]
    }

    /// A page of cleared ones asks for the next, but not past what Clear All covers.
    @Test func aPageOfClearedOnesAsksForTheNextUntilClearAllCoversIt() async throws {
        let store = InboxStore()
        let a = InboxTests.row("a", "system.announcement", created: "20", seen: "5", read: "6")
        await stubbed(["POST /api/v1/notifications/inbox/open": (200, #"{"items":[\#(a)],"next_cursor":"9:a","count":0,"acknowledged_at":"5"}"#)]) {
            await store.open(api: inboxAPI())
        }
        var cleared = ClearedNotifications()
        cleared.ids = ["a"]
        #expect(store.needsMore(cleared))
        cleared = ClearedNotifications()
        cleared.before = "20"
        #expect(!store.needsMore(cleared))
    }
}
