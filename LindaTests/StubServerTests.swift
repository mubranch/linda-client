import Foundation
import Testing
@testable import Linda

/// Answers requests to stub.linda.test from a table of path → (status, body); other hosts pass through.
final class StubServer: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, String)] = [:]
    /// The body of the last request to each route.
    nonisolated(unsafe) static var bodies: [String: Data] = [:]
    /// Routes whose answer waits for `release`; the waiting answers by route.
    nonisolated(unsafe) static var held: Set<String> = []
    nonisolated(unsafe) static var waiting: [String: () -> Void] = [:]
    private static let lock = NSLock()

    static func isWaiting(_ key: String) -> Bool { lock.withLock { waiting[key] != nil } }
    static func release(_ key: String) {
        let answer = lock.withLock { () -> (() -> Void)? in held.remove(key); return waiting.removeValue(forKey: key) }
        answer?()
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stub.linda.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path(percentEncoded: true) ?? "")"
        let (status, body) = Self.routes[key] ?? (404, #"{"detail":"Not Found"}"#)
        if let data = request.httpBody { Self.bodies[key] = data }
        else if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; data.append(buffer, count: n) }
            Self.bodies[key] = data
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        let answer = { [client] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        let wait = Self.lock.withLock { () -> Bool in
            guard Self.held.contains(key) else { return false }
            Self.waiting[key] = answer
            return true
        }
        if !wait { answer() }
    }

    override func stopLoading() {}
}

/// Requests against a stubbed server. One suite, run one test at a time, since the stub's routes are shared.
@Suite(.serialized) struct StubServerTests {
    private func posts(for api: APIClient, _ request: () async throws -> Void) async -> Bool {
        var posted = false
        let observer = NotificationCenter.default.addObserver(forName: APIClient.unauthorizedNotification, object: api, queue: nil) { _ in
            posted = true
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        _ = try? await request()
        return posted
    }

    // Open WebUI answers 401 for "not allowed" and "no such chat" too (chats.py: delete without chat.delete,
    // pin or move a chat that's gone). Only a 401 for the session itself may sign the person out.
    @Test func aForbiddenDeleteWithAValidSessionDoesntSignOut() async {
        StubServer.routes = [
            "DELETE /api/v1/chats/c1": (401, #"{"detail":"You do not have permission to access this resource. Please contact your administrator for assistance."}"#),
            "GET /api/v1/auths/": (200, #"{"id":"u","email":"a@b.c","name":"A","role":"user","token":"t"}"#),
        ]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        #expect(await !posts(for: api) { try await api.delete("/api/v1/chats/c1") })
    }

    @Test func a401WhoseSessionIsAlsoRejectedSignsOut() async {
        StubServer.routes = [
            "DELETE /api/v1/chats/c1": (401, #"{"detail":"Invalid token"}"#),
            "GET /api/v1/auths/": (401, #"{"detail":"Invalid token"}"#),
        ]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        #expect(await posts(for: api) { try await api.delete("/api/v1/chats/c1") })
    }

    /// A reload (⌘R, or coming back to the app) while a typed change waits to be saved keeps the change.
    @Test @MainActor func aReloadKeepsAChangeWaitingToBeSaved() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = ["GET /api/v1/users/user/settings": (200, #"{"ui":{"system":"old"}}"#)]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        let settings = UserSettings()
        await settings.load(api: api)
        settings.set("system", .string("new"), delay: .seconds(30))
        await settings.load(api: api)
        #expect(settings.ui["system"]?.string == "new")
        settings.reset()
    }

    /// A reload that answers after a change was made and saved doesn't put the value from before it back.
    @Test @MainActor func aReloadReadBeforeASavedChangeKeepsTheChange() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let get = "GET /api/v1/users/user/settings"
        StubServer.routes = [get: (200, #"{"ui":{"system":"old"}}"#),
                             "POST /api/v1/users/user/settings/update": (200, #"{}"#)]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        let settings = UserSettings()
        await settings.load(api: api)
        StubServer.held = [get]
        let reload = Task { await settings.load(api: api) }
        while !StubServer.isWaiting(get) { await Task.yield() }
        settings.set("system", .string("new"))
        // The save goes and comes back before the reload's answer.
        while StubServer.bodies["POST /api/v1/users/user/settings/update"] == nil { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        StubServer.release(get)
        await reload.value
        #expect(settings.ui["system"]?.string == "new")
        settings.reset()
        StubServer.bodies = [:]
    }

    /// Signing out while the automations list loads: the old account's list doesn't come back.
    @Test @MainActor func automationsFromBeforeASignOutAreDropped() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = ["GET /api/v1/automations/list": (200, #"{"items":[{"id":"a","user_id":"u","name":"Old","is_active":true,"data":{"triggers":[],"action":{"type":"prompt","prompt":"Hi","model_id":"m"}}}]}"#)]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        let store = AutomationStore()
        let refresh = Task { await store.refresh(api: api) }
        while !store.refreshing { await Task.yield() }
        store.reset()
        await refresh.value
        #expect(store.items.isEmpty && !store.loaded && !store.refreshing)
        // The next account's refresh isn't skipped as one already under way.
        await store.refresh(api: api)
        #expect(store.items.map(\.id) == ["a"] && store.loaded)
    }

    /// A first message stopped before the server took it goes back to the composer, as a message Open WebUI
    /// couldn't send does (unsendMessage), rather than staying on screen for the next message to build on.
    @Test @MainActor func aTurnStoppedBeforeTheServerTookItIsTakenBack() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = app.draft!
        let send = Task { await chat.send("Hello there", attachments: [], model: "m", codeInterpreter: false) }
        while !chat.isStreaming { await Task.yield() }
        await chat.stop()
        _ = await send.value
        #expect(chat.messages.isEmpty)
        #expect(chat.currentId == nil)
        #expect(app.pendingComposerText == "Hello there")
        #expect(chat.lastError == nil)
    }

    /// A message the server didn't take in an existing chat stays on screen with its error, as Open WebUI keeps
    /// it, rather than vanishing with what was typed; the next message goes after the last turn the server has,
    /// so the server never gets a parent it doesn't know, and the failed one stays reachable as a version.
    @Test @MainActor func aFailedSendStaysOnScreenWithItsError() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        var u1 = ChatMessage(id: "u1", parentId: nil, role: "user", content: "First", done: true); u1.childrenIds = ["r1"]
        let r1 = ChatMessage(id: "r1", parentId: "u1", role: "assistant", content: "Answer", done: true)
        chat.seed([u1, r1], chatId: "c")

        await chat.send("Lost words", attachments: [], model: "m", codeInterpreter: false)
        let failed = chat.messages.values.first { $0.content == "Lost words" }
        #expect(failed?.parentId == "r1")
        let reply = failed.flatMap { chat.messages[$0.childrenIds.first ?? ""] }
        #expect(reply?.done == true && reply?.error?.isEmpty == false)
        #expect(!chat.isStreaming)
        // The server has no such reply to go on with: Continue Response isn't offered on it (Retry is).
        if let reply { #expect(!chat.offersContinue(reply, isLatest: true)) }
        #expect(chat.offersContinue(r1, isLatest: true))

        await chat.send("Next", attachments: [], model: "m", codeInterpreter: false)
        let next = chat.messages.values.first { $0.content == "Next" }
        #expect(next?.parentId == "r1")
        #expect(chat.messages.values.contains { $0.content == "Lost words" })
    }

    /// Voice mode speaks the reply to what was just said, never an earlier answer: a turn the server didn't
    /// take is a failure to show, not the previous reply to read out.
    @Test @MainActor func voiceGetsTheReplyToItsOwnTurn() async throws {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        var u1 = ChatMessage(id: "u1", parentId: nil, role: "user", content: "First", done: true); u1.childrenIds = ["r1"]
        let r1 = ChatMessage(id: "r1", parentId: "u1", role: "assistant", content: "Earlier answer", done: true)
        chat.seed([u1, r1], chatId: "c")
        let turn = try await chat.voiceTurn("Spoken words", model: "m", codeInterpreter: false) { true }
        switch turn {
        case .reply(let reply): Issue.record("spoke \(reply.id): \(reply.content)")
        case .failed(let message): #expect(!message.isEmpty)
        case .cancelled: Issue.record("cancelled")
        }
    }

    /// A turn stopped before the server took it, in a chat the server has, keeps what was typed on screen (as a
    /// failed send does), and a message sent right after the Stop goes after the last turn the server has.
    @Test @MainActor func aStoppedTurnInASavedChatKeepsItsTextAndTheNextGoesAfterTheServersTurn() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        var u1 = ChatMessage(id: "u1", parentId: nil, role: "user", content: "First", done: true); u1.childrenIds = ["r1"]
        let r1 = ChatMessage(id: "r1", parentId: "u1", role: "assistant", content: "Answer", done: true)
        chat.seed([u1, r1], chatId: "c")

        let first = Task { await chat.send("Stopped words", attachments: [], model: "m", codeInterpreter: false) }
        while !chat.isStreaming { await Task.yield() }
        await chat.stop()
        await chat.send("Right after", attachments: [], model: "m", codeInterpreter: false)
        _ = await first.value

        #expect(chat.messages.values.contains { $0.content == "Stopped words" })
        let next = chat.messages.values.first { $0.content == "Right after" }
        #expect(next?.parentId == "r1")
    }

    /// A new chat's first message that the server didn't take hands back its files with its text.
    @Test @MainActor func aFirstMessageNotTakenHandsBackItsFiles() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = app.draft!
        let file = Attachment(kind: .file, name: "notes.pdf", serverId: "f1", size: 10, contentType: nil, status: .ready)
        await chat.send("With a file", attachments: [file], model: "m", codeInterpreter: false)
        #expect(app.pendingComposerText == "With a file")
        #expect(app.pendingComposerAttachments.map(\.serverId) == ["f1"])
        #expect(app.pendingComposerAttachments.first?.name == "notes.pdf")
    }

    /// A machine picked while the chat is loading isn't put back by the load's older copy.
    @Test @MainActor func aMachinePickedDuringALoadStays() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [
            "GET /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{"machine_id":"old","history":{"messages":{}}}}"#),
            "POST /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{}}"#),
        ]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([], chatId: "c")
        // selectMachine remembers the pick for new chats; the app's own value is put back after.
        let remembered = UserDefaults.standard.string(forKey: ChatController.lastMachineKey)
        defer { UserDefaults.standard.set(remembered, forKey: ChatController.lastMachineKey) }
        let load = Task { await chat.load() }
        while !chat.isLoading { await Task.yield() }
        chat.selectMachine("new")
        await load.value
        #expect(chat.machineId == "new")
    }

    /// Saving a document edit keeps the edits another device saved since this one read the chat: the server
    /// replaces the whole list, so it's merged with the server's copy first.
    @Test @MainActor func aDocumentEditKeepsAnotherDevicesEdits() async throws {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let theirs = #"{"id":"edit-a","documentId":"d","basedOn":"v1","title":"T","content":"From the Mac","date":1}"#
        StubServer.routes = [
            "GET /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{"linda_documents":["# + theirs + #"],"history":{"messages":{}}}}"#),
            "POST /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{}}"#),
        ]
        StubServer.bodies = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([], chatId: "c")
        try await chat.saveDocumentEdit(documentId: "d", basedOn: "v1", title: "T", content: "From the iPhone")
        let posted = try JSONDecoder().decode(JSONValue.self, from: StubServer.bodies["POST /api/v1/chats/c"] ?? Data())
        let ids = posted["chat"]?["linda_documents"]?.array?.compactMap { $0["id"]?.string } ?? []
        #expect(ids.contains("edit-a"))
        #expect(ids.count == 2)
        #expect(chat.documentEdits.contains { $0.id == "edit-a" })
    }

    /// A reload of the chat while a document edit is being saved (a reply ending) keeps the edit, on the server and here.
    @Test @MainActor func aReloadDuringADocumentSaveKeepsTheEdit() async throws {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let get = "GET /api/v1/chats/c"
        let record = #"{"id":"c","title":"T","archived":false,"chat":{"linda_documents":[],"history":{"messages":{}}}}"#
        StubServer.routes = [get: (200, record), "POST /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{}}"#)]
        StubServer.bodies = [:]
        StubServer.held = [get]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([], chatId: "c")
        let save = Task { try await chat.saveDocumentEdit(documentId: "d", basedOn: "v1", title: "T", content: "Mine") }
        while !StubServer.isWaiting(get) { await Task.yield() }
        chat.applyForTesting(try JSONDecoder().decode(ChatRecord.self, from: Data(record.utf8)))
        StubServer.release(get)
        try await save.value
        StubServer.held = []
        let posted = try JSONDecoder().decode(JSONValue.self, from: StubServer.bodies["POST /api/v1/chats/c"] ?? Data())
        #expect(posted["chat"]?["linda_documents"]?.array?.count == 1)
        #expect(chat.documentEdits.map(\.content) == ["Mine"])
    }

    /// A deleted chat goes from the split pane and from Back and Forward, rather than being opened again.
    @Test @MainActor func aDeletedChatLeavesTheSplitPaneAndTheHistory() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = ["DELETE /api/v1/chats/b": (200, "true")]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        app.selection = .chat("b")
        app.selection = .chat("a")
        app.openSubAgents = .split("b")
        await app.delete("b")
        #expect(app.openSubAgents == nil)
        #expect(!app.backStack.contains(.chat("b")))
        #expect(app.loadedController(for: "b") == nil)
        app.selection = .newChat
    }

    /// A machine whose id has a space or a slash is asked about at its own address, escaped once.
    @Test func aMachineIdIsEscapedOnce() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [
            "GET /api/v1/machines/my%20box/files/cwd": (200, #"{"cwd":"/"}"#),
            "GET /api/v1/machines/team%2Fbox/files/cwd": (200, #"{"cwd":"/"}"#),
        ]
        let api = APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t")
        #expect(await api.machineReachable("my box"))
        #expect(await api.machineReachable("team/box"))
    }

    /// Reopening a chat while a question asked of two models streams doesn't mark the other model's reply stopped.
    @Test @MainActor func reopeningDuringATwoModelTurnKeepsBothRepliesRunning() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let history = #"{"currentId":"rb","messages":{"u1":{"id":"u1","parentId":null,"role":"user","content":"Hi","childrenIds":["ra","rb"],"timestamp":1},"ra":{"id":"ra","parentId":"u1","role":"assistant","content":"","done":false,"childrenIds":[],"timestamp":2},"rb":{"id":"rb","parentId":"u1","role":"assistant","content":"","done":false,"childrenIds":[],"timestamp":2}}}"#
        StubServer.routes = [
            "GET /api/v1/chats/c": (200, #"{"id":"c","title":"T","archived":false,"chat":{"history":"# + history + #"}}"#),
            "GET /api/v1/chats/c/runs": (200, #"{"run_ids":["run"]}"#),
        ]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([ChatMessage(id: "u0", parentId: nil, role: "user", content: "Earlier", done: true)], chatId: "c")
        chat.showReplies(user: ChatMessage(id: "u1", parentId: nil, role: "user", content: "Hi", done: true),
                         isNewUserMessage: true, replies: [.init(model: "a", id: "ra", modelIdx: 0), .init(model: "b", id: "rb", modelIdx: 1)])
        await chat.load()
        #expect(chat.messages["ra"]?.done == false)
        #expect(chat.messages["rb"]?.done == false)
    }

    /// A message queued behind a turn the server didn't take is held (Send Now), not left waiting for a reply
    /// that won't finish.
    @Test @MainActor func aMessageQueuedBehindAFailedTurnIsHeld() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        // A new chat: its queue waits here (a saved chat's goes to the server's queue).
        let chat = app.draft!
        let first = Task { await chat.send("Will fail", attachments: [], model: "m", codeInterpreter: false) }
        while !chat.isStreaming { await Task.yield() }
        await chat.send("Queued", attachments: [], model: "m", codeInterpreter: false)
        _ = await first.value
        #expect(!chat.isStreaming)
        #expect(chat.queued.count == 1)
        #expect(chat.queueHeld)
    }

    /// The split pane's new chat whose first message the server didn't take hands its text back to its own pane.
    @Test @MainActor func theSplitsFirstMessageNotTakenComesBackToItsPane() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        app.openSubAgents = .splitNew
        let split = ChatController(app: app)
        app.splitDraft = split
        await split.send("Beside", attachments: [], model: "m", codeInterpreter: false)
        #expect(split.handedBack?.text == "Beside")
        #expect(app.pendingComposerText == nil)
        app.openSubAgents = nil
    }

    /// New Chat pressed while the first message is on its way, and the server doesn't take it: its text goes to
    /// the new chat's composer, after what's typed there, rather than nowhere.
    @Test @MainActor func aFirstMessageNotTakenAfterNewChatComesBack() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        StubServer.routes = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let first = app.draft!
        // No socket here: the send waits for one, then isn't taken.
        let send = Task { await first.send("Lost?", attachments: [], model: "m", codeInterpreter: false) }
        while !first.isStreaming { await Task.yield() }
        app.newChat()
        app.draft.composer.text = "Typed"
        await send.value
        #expect(app.draft.composer.text.contains("Typed"))
        #expect(app.draft.composer.text.contains("Lost?"))
    }
}

extension StubServerTests {
    /// Linda writes the comments (merged with the server's copy) while the tool appends the model's reply: the write
    /// that read the server before the reply landed is followed by one with the reply, once its event arrives.
    @MainActor @Test func aCommentWriteNeverDropsTheToolsReply() async throws {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self); StubServer.held = []; StubServer.bodies = [:] }
        func record(_ threads: [DocCommentThread]) -> String {
            let chat: JSONValue = ["id": "c1", "title": "T", "archived": false, "chat": ["linda_comments": DocumentCommentStore.json(threads)]]
            return String(decoding: try! JSONEncoder().encode(chat), as: UTF8.self)
        }
        let person = DocComment(id: "c1", author: .person, text: "Source?", date: 1)
        let original = DocCommentThread(id: "thread-1", documentId: "orbits", anchor: DocCommentAnchor(quote: "q", prefix: "", suffix: ""),
                                        comments: [person], created: 1, updated: 1)
        var replied = original
        replied.comments.append(DocComment(id: "comment-m", author: .model("Fable"), text: "Added it.", date: 5))
        replied.updated = 5
        StubServer.routes = ["GET /api/v1/chats/c1": (200, record([original])), "POST /api/v1/chats/c1": (200, "{}")]
        StubServer.held = ["GET /api/v1/chats/c1"]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([ChatMessage(id: "u1", parentId: nil, role: "user", content: "hi", done: true)], chatId: "c1")
        let comments = chat.documentComments
        comments.load(from: DocumentCommentStore.json([original]))
        // The person resolves the thread: Linda reads the server's copy (no reply yet)…
        comments.setResolved("thread-1", true)
        for _ in 0..<200 where !StubServer.isWaiting("GET /api/v1/chats/c1") { try await Task.sleep(for: .milliseconds(10)) }
        #expect(StubServer.isWaiting("GET /api/v1/chats/c1"))
        // …the tool appends its reply on the server meanwhile…
        StubServer.routes["GET /api/v1/chats/c1"] = (200, record([replied]))
        StubServer.held = []
        // …and Linda's stale read answers, so its write leaves the reply out…
        StubServer.release("GET /api/v1/chats/c1")
        for _ in 0..<300 where StubServer.bodies["POST /api/v1/chats/c1"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        let stale = StubServer.bodies["POST /api/v1/chats/c1"].flatMap { try? JSONValue.parse($0) }
        #expect(DocumentCommentStore.threads(from: stale?["chat"]?["linda_comments"]).first?.comments.count == 1)
        StubServer.bodies["POST /api/v1/chats/c1"] = nil
        // …until the reply's event arrives: the threads are written again, merged with the server's copy.
        chat.handle(["chat_id": "c1", "message_id": "u1",
                     "data": ["type": "linda:comment", "data": ["chat_id": "c1", "doc": "orbits", "thread": DocumentCommentStore.json(replied)]]])
        var written: [DocCommentThread] = []
        for _ in 0..<300 {
            if let body = StubServer.bodies["POST /api/v1/chats/c1"], let json = try? JSONValue.parse(body) {
                written = DocumentCommentStore.threads(from: json["chat"]?["linda_comments"])
                if written.first?.comments.contains(where: { $0.id == "comment-m" }) == true { break }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(written.first?.comments.map(\.id) == ["c1", "comment-m"], "the stored copy keeps the tool's reply")
        #expect(comments.thread("thread-1")?.comments.last?.author == .model("Fable"))
    }
}
