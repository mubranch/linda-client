import Foundation
import Testing
@testable import Linda

/// Asking again after a reply fails (`ReplyRetry`): by itself only while no tool has run, Continue otherwise.
@Suite(.serialized) struct ReplyRetryTests {
    private static let call: JSONValue = ["type": "function_call", "call_id": "c1", "name": "cua_computer", "arguments": "{}"]
    private static let recall: JSONValue = ["type": "function_call", "call_id": "m1", "name": "recall_memories", "hidden": true]
    private static let thought: JSONValue = ["type": "reasoning", "content": []]
    private static let garbled = "Model output contains an unrecoverable tool call. Previously delivered tool calls must not be executed again on retry."

    @Test func onlyAToolThatRanCounts() {
        #expect(!ReplyRetry.toolsRan(in: []))
        #expect(!ReplyRetry.toolsRan(in: [Self.thought, ["type": "message"], Self.recall]))
        #expect(ReplyRetry.toolsRan(in: [Self.recall, Self.thought, Self.call]))
        #expect(ReplyRetry.toolsRan(in: [["type": "open_webui:code_interpreter"]]))
    }

    @Test func errorsThatLastAreNotTriedAgain() {
        #expect(ReplyRetry.worthRetrying(Self.garbled))
        #expect(ReplyRetry.worthRetrying("The request timed out."))
        #expect(ReplyRetry.worthRetrying("Provider returned an error"))
        #expect(ReplyRetry.worthRetrying("HTTP 503: upstream connect error"))
        #expect(!ReplyRetry.worthRetrying("Prompt is too long: 163901 tokens > 131072 maximum context length"))
        #expect(!ReplyRetry.worthRetrying("Machine unavailable: Machine '3bc3' is unavailable"))
        #expect(!ReplyRetry.worthRetrying("ask_user needed approval, and nobody was there to give it."))
        #expect(!ReplyRetry.worthRetrying("Subagent cancelled."))
        #expect(!ReplyRetry.worthRetrying("the image could not be read: no device memory for the image encoder"))
        #expect(!ReplyRetry.worthRetrying("HTTP 400: Bad Request"))
        #expect(!ReplyRetry.worthRetrying("Model not found"))
    }

    @Test func triesStopAtTheNumberAndAtATool() {
        #expect(ReplyRetry.retries(error: Self.garbled, output: [Self.recall], made: 0, limit: 2))
        #expect(ReplyRetry.retries(error: Self.garbled, output: [], made: 1, limit: 2))
        #expect(!ReplyRetry.retries(error: Self.garbled, output: [], made: 2, limit: 2))
        #expect(!ReplyRetry.retries(error: Self.garbled, output: [], made: 0, limit: 0))
        #expect(!ReplyRetry.retries(error: Self.garbled, output: [Self.call], made: 0, limit: 5))
    }

    @Test func theSavedNumber() {
        let defaults = UserDefaults(suiteName: "ReplyRetryTests")!
        defaults.removePersistentDomain(forName: "ReplyRetryTests")
        #expect(ReplyRetry.saved(defaults) == ReplyRetry.defaultCount)
        defaults.set(0, forKey: ReplyRetry.key)
        #expect(ReplyRetry.saved(defaults) == 0)
        defaults.set(-3, forKey: ReplyRetry.key)
        #expect(ReplyRetry.saved(defaults) == 0)
        #expect(ReplyRetry.label(0) == "Off")
        #expect(ReplyRetry.label(1) == "1 time")
        #expect(ReplyRetry.label(3) == "3 times")
    }
}

/// With the stub server, so in its suite: the routes are shared and its tests run one at a time.
extension StubServerTests {
    /// A chat on the stub server whose last reply ended as `reply` says.
    @MainActor fileprivate func failedChat(reply: String) async -> (chat: ChatController, app: AppModel) {
        // The chat holds its app weakly: the test keeps it.
        // A chat id of its own each time: what another test loaded as "c" must not answer for this one.
        let id = "retry-" + UUID().uuidString.lowercased()
        let history = #"{"currentId":"r1","messages":{"u1":{"id":"u1","parentId":null,"role":"user","content":"Hi","childrenIds":["r1"],"timestamp":1},"r1":"# + reply + #"}}"#
        StubServer.routes = ["GET /api/v1/chats/\(id)": (200, #"{"id":""# + id + #"","title":"T","archived":false,"chat":{"history":"# + history + #"}}"#)]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        let chat = ChatController(app: app)
        chat.seed([], chatId: id)
        chat.retryDelayForTesting = .milliseconds(1)
        return (chat, app)
    }

    fileprivate func waitFor(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where await !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// A reply that failed before any tool ran is asked for again by itself, up to the number, and no further.
    @Test @MainActor func aFailedReplyWithoutToolsIsTriedAgainUpToTheNumber() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let (chat, app) = await failedChat(reply: #"{"id":"r1","parentId":"u1","role":"assistant","content":"","done":true,"childrenIds":[],"timestamp":2,"error":{"content":"Provider returned an error"}}"#)
        chat.retryLimitForTesting = 2
        var tries = 0
        var ended = 0
        chat.retryForTesting = { _ in tries += 1 }
        chat.onReplyFinished = { _ in ended += 1 }
        await chat.finishForTesting("r1")
        #expect(chat.retrying["r1"] == 1)
        // Not over while a try is on its way: no notice, and nothing queued is sent.
        #expect(ended == 0)
        await waitFor { tries == 1 && chat.retrying["r1"] == nil }
        await chat.finishForTesting("r1")
        #expect(chat.retrying["r1"] == 2)
        await waitFor { tries == 2 && chat.retrying["r1"] == nil }
        // The number is used up: the reply ends with its error and Continue under it.
        await chat.finishForTesting("r1")
        #expect(chat.retrying["r1"] == nil)
        #expect(tries == 2)
        #expect(ended == 1)
        if let reply = chat.messages["r1"] { #expect(chat.offersContinueAfterError(reply, isLatest: true)) }
        withExtendedLifetime(app) {}
    }

    /// After a tool ran, asking again could do its work twice: Linda doesn't, and offers Continue.
    @Test @MainActor func aFailedReplyThatUsedAToolIsNotTriedAgain() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        let (chat, app) = await failedChat(reply: #"{"id":"r1","parentId":"u1","role":"assistant","content":"","done":true,"childrenIds":[],"timestamp":2,"output":[{"type":"function_call","call_id":"c1","name":"cua_computer","arguments":"{}","status":"completed"},{"type":"function_call_output","call_id":"c1","output":"done"}],"error":{"content":{"message":"Model output contains an unrecoverable tool call. Previously delivered tool calls must not be executed again on retry.","code":"invalid_tool_call"}}}"#)
        chat.retryLimitForTesting = 5
        var tries = 0
        chat.retryForTesting = { _ in tries += 1 }
        await chat.finishForTesting("r1")
        try? await Task.sleep(for: .milliseconds(50))
        #expect(chat.retrying.isEmpty)
        #expect(tries == 0)
        let reply = chat.messages["r1"]
        #expect(reply?.error?.hasPrefix("Model output contains") == true)
        if let reply { #expect(chat.offersContinueAfterError(reply, isLatest: true)) }
        withExtendedLifetime(app) {}
    }

    /// Off in Settings, and for an error that would come back the same: the reply just ends.
    @Test @MainActor func offAndLastingErrorsEndTheReply() async {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self) }
        var (chat, app) = await failedChat(reply: #"{"id":"r1","parentId":"u1","role":"assistant","content":"","done":true,"childrenIds":[],"timestamp":2,"error":{"content":"Provider returned an error"}}"#)
        chat.retryLimitForTesting = 0
        await chat.finishForTesting("r1")
        #expect(chat.retrying.isEmpty)
        (chat, app) = await failedChat(reply: #"{"id":"r1","parentId":"u1","role":"assistant","content":"","done":true,"childrenIds":[],"timestamp":2,"error":{"content":"Prompt is too long: 163901 tokens > 131072 maximum context length"}}"#)
        chat.retryLimitForTesting = 2
        await chat.finishForTesting("r1")
        #expect(chat.retrying.isEmpty)
        #expect(chat.messages["r1"]?.error != nil)
        withExtendedLifetime(app) {}
    }
}
