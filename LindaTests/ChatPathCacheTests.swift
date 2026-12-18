import Foundation
import Testing
@testable import Linda

/// The visible branch is cached between streamed deltas; it must still follow every change to the tree.
@MainActor
struct ChatPathCacheTests {
    private func message(_ id: String, _ parent: String?, _ role: String = "user", children: [String] = [],
                         content: String = "", done: Bool = true, time: Int = 0) -> ChatMessage {
        var m = ChatMessage(id: id, parentId: parent, role: role, content: content, done: done)
        m.childrenIds = children
        m.timestamp = time
        return m
    }

    private func json(_ m: ChatMessage) -> JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(m.id), "role": .string(m.role), "content": .string(m.content), "done": .bool(m.done),
            "childrenIds": .array(m.childrenIds.map { .string($0) }), "timestamp": .number(Double(m.timestamp ?? 0)),
        ]
        object["parentId"] = m.parentId.map { .string($0) } ?? .null
        return .object(object)
    }

    private func record(_ list: [ChatMessage], current: String?) -> ChatRecord {
        var history: [String: JSONValue] = ["messages": .object(Dictionary(uniqueKeysWithValues: list.map { ($0.id, json($0)) }))]
        history["currentId"] = current.map { .string($0) } ?? .null
        return ChatRecord(id: "c", title: "Chat", chat: ["history": .object(history)], pinned: nil, archived: false, runIds: nil)
    }

    private func event(_ type: String, _ data: JSONValue, message: String) -> JSONValue {
        ["chat_id": "c", "message_id": .string(message), "data": ["type": .string(type), "data": data]]
    }

    /// u1 with two replies, r1 and r2; r2 is shown.
    private func branchedChat() -> ChatController {
        let chat = ChatController(app: AppModel())
        chat.seed([message("u1", nil, children: ["r1", "r2"], time: 1),
                   message("r1", "u1", "assistant", content: "one", time: 2),
                   message("r2", "u1", "assistant", content: "two", time: 3)], chatId: "c")
        return chat
    }

    @Test func pathFollowsABranchSwitch() throws {
        let chat = branchedChat()
        #expect(chat.path.map(\.id) == ["u1", "r2"])
        let r2 = try #require(chat.messages["r2"])
        chat.switchBranch(of: r2, by: -1)
        #expect(chat.path.map(\.id) == ["u1", "r1"])
        #expect(chat.path.last?.content == "one")
    }

    @Test func pathShowsStreamedContent() {
        let chat = branchedChat()
        _ = chat.path
        chat.handle(event("chat:message:delta", ["content": " more"], message: "r2"))
        #expect(chat.path.map(\.id) == ["u1", "r2"])
        #expect(chat.path.last?.content == "two more")
        chat.handle(event("chat:completion", ["content": "replaced", "done": true], message: "r2"))
        #expect(chat.path.last?.content == "replaced")
        #expect(chat.path.last?.done == true)
    }

    @Test func pathIncludesANewTurn() {
        let chat = branchedChat()
        _ = chat.path
        let replyId = chat.showTurn(user: message("u2", "r2"), isNewUserMessage: true, model: "m")
        #expect(chat.path.map(\.id) == ["u1", "r2", "u2", replyId])
    }

    @Test func pathFollowsATreeChangedByALoadWithTheSamePointer() {
        let chat = branchedChat()
        #expect(chat.path.map(\.id) == ["u1", "r2"])
        // The server's copy puts a message above u1; the pointer is still r2.
        chat.applyForTesting(record([message("u0", nil, children: ["u1"], time: 0),
                                     message("u1", "u0", children: ["r1", "r2"], time: 1),
                                     message("r1", "u1", "assistant", content: "one", time: 2),
                                     message("r2", "u1", "assistant", content: "two", time: 3)], current: "r2"))
        #expect(chat.path.map(\.id) == ["u0", "u1", "r2"])
    }

    // MARK: Moving to the newest message

    @Test func sendingMovesToTheEndButSwitchingAVersionDoesNot() throws {
        let chat = branchedChat()
        let start = chat.scrollToEndToken
        let r2 = try #require(chat.messages["r2"])
        chat.switchBranch(of: r2, by: -1)
        #expect(chat.scrollToEndToken == start)
        _ = chat.showTurn(user: message("u2", "r1"), isNewUserMessage: true, model: "m")
        #expect(chat.scrollToEndToken == start + 1)
    }

    @Test func firstLoadMovesToTheEndAndLaterLoadsDoNot() {
        let chat = ChatController(app: AppModel())
        chat.seed([], chatId: "c")
        let list = [message("u1", nil, children: ["r1"], time: 1), message("r1", "u1", "assistant", time: 2)]
        chat.applyForTesting(record(list, current: "r1"))
        #expect(chat.scrollToEndToken == 1)
        chat.applyForTesting(record(list, current: "r1"))
        #expect(chat.scrollToEndToken == 1)
    }

    // MARK: Links in replies

    @Test func onlyWebAndMailLinksOpen() throws {
        for (link, opens) in [("https://example.com", true), ("HTTP://example.com", true), ("mailto:a@b.c", true),
                              ("file:///Applications/Utilities/Terminal.app", false), ("smb://host/share", false),
                              ("someapp://do-something", false)] {
            #expect(MessageRow.opensExternally(try #require(URL(string: link))) == opens, "\(link)")
        }
    }
}
