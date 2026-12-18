import Foundation
import Testing
@testable import Linda

/// What a turn sends to Open WebUI: the history, background tasks, files and prompt variables, plus
/// the version arrows and `chat:completion` events, checked against the web app's behavior.
@MainActor
struct ChatRequestTests {
    private func message(_ id: String, _ parent: String?, _ role: String = "user", children: [String] = [],
                         content: String = "", time: Int = 0) -> ChatMessage {
        var m = ChatMessage(id: id, parentId: parent, role: role, content: content)
        m.childrenIds = children
        m.timestamp = time
        return m
    }

    // MARK: History

    @Test func historyIsTheStoredBranch() {
        let app = AppModel()
        let chat = ChatController(app: app)
        // u1 → r1 (stored text with output items), and an edited question u2b beside u2.
        var r1 = message("r1", "u1", "assistant", children: ["u2", "u2b"], content: "First answer, including everything.", time: 2)
        r1.output = [
            ["type": "message", "content": [["type": "output_text", "text": "First answer, includin"]]],
            ["type": "message", "content": [["type": "output_text", "text": "g everything."]]],
        ]
        chat.seed([
            message("u1", nil, children: ["r1"], content: "Question one", time: 1), r1,
            message("u2", "r1", children: ["r2"], content: "Old question", time: 3),
            message("r2", "u2", "assistant", content: "Old answer", time: 4),
            message("u2b", "r1", children: ["r2b"], content: "Edited question", time: 5),
            message("r2b", "u2b", "assistant", children: ["empty"], content: "New answer", time: 6),
            message("empty", "r2b", "assistant", content: "  ", time: 7),
        ], chatId: "c")
        chat.switchBranch(of: chat.messages["u2"]!, by: 1)
        let sent = ChatController.requestMessages(branch: chat.path)

        #expect(sent.map { $0["role"]?.string } == ["user", "assistant", "user", "assistant"])
        #expect(sent.map { $0["content"]?.string } == ["Question one", "First answer, including everything.",
                                                      "Edited question", "New answer"])
        // A reply's output items go along, as the web app sends them.
        #expect(sent[1]["output"]?.array?.count == 2)
        #expect(sent[3]["output"] == nil)
    }

    // MARK: Background tasks

    @Test func titleAndTagsOnlyForTheFirstExchange() {
        let u1 = message("u1", nil)
        let r1 = message("r1", "u1", "assistant")
        let u2 = message("u2", "r1")
        #expect(ChatController.isFirstExchange(chatId: nil, turn: [u1]))
        #expect(ChatController.isFirstExchange(chatId: "c", turn: [u1]))
        #expect(!ChatController.isFirstExchange(chatId: "c", turn: [u1, r1, u2]))

        let later = ChatController.backgroundTasks(firstExchange: false, titleAuto: true, autoTags: true, followUps: true)
        #expect(later["title_generation"] == nil)
        #expect(later["tags_generation"] == nil)
        #expect(later["follow_up_generation"] == .bool(true))
        let first = ChatController.backgroundTasks(firstExchange: true, titleAuto: true, autoTags: false, followUps: false)
        #expect(first["title_generation"] == .bool(true))
        #expect(first["tags_generation"] == .bool(false))
    }

    // MARK: Files

    @Test func picturesStayOutOfTheTopLevelFiles() {
        let files: [JSONValue] = [
            ["type": "file", "id": "a", "content_type": "image/png"],
            ["type": "image", "id": "b"],
            ["type": "file", "id": "c", "content_type": "image/svg+xml"],
            ["type": "file", "id": "d", "content_type": "application/pdf"],
            ["type": "collection", "id": "e"],
        ]
        #expect(ChatController.retrievalFiles(files).compactMap { $0["id"]?.string } == ["c", "d", "e"])
    }

    // MARK: Variables

    @Test func promptVariablesAsTheWebAppFillsThem() {
        let date = Date(timeIntervalSince1970: 1_765_929_600)   // 2025-12-17 00:00:00 UTC, a Wednesday
        let utc = TimeZone(identifier: "GMT")!
        let vars = ChatController.promptVariables(name: "Ada", email: "", now: date, timeZone: utc,
                                                  locale: Locale(identifier: "en_AU"))
        #expect(vars["{{USER_NAME}}"] == .string("Ada"))
        #expect(vars["{{USER_EMAIL}}"] == .string("Unknown"))
        #expect(vars["{{USER_LOCATION}}"] == .string("Unknown"))
        #expect(vars["{{CURRENT_DATE}}"] == .string("2025-12-17"))
        #expect(vars["{{CURRENT_TIME}}"] == .string("00:00:00"))
        #expect(vars["{{CURRENT_DATETIME}}"] == .string("2025-12-17 00:00:00"))
        #expect(vars["{{CURRENT_WEEKDAY}}"] == .string("Wednesday"))
        #expect(vars["{{CURRENT_TIMEZONE}}"] == .string("GMT"))
        #expect(vars["{{USER_LANGUAGE}}"] == .string("en-AU"))
    }

    // MARK: Versions

    @Test func versionArrowsStopAtTheEnds() {
        let app = AppModel()
        let chat = ChatController(app: app)
        chat.seed([message("u1", nil, children: ["r1", "r2"]),
                   message("r1", "u1", "assistant"), message("r2", "u1", "assistant")], chatId: "c")
        chat.switchBranch(of: chat.messages["r2"]!, by: -1)
        #expect(chat.currentId == "r1")
        chat.switchBranch(of: chat.messages["r1"]!, by: -1)
        #expect(chat.currentId == "r1")
        chat.switchBranch(of: chat.messages["r1"]!, by: 1)
        #expect(chat.currentId == "r2")
        chat.switchBranch(of: chat.messages["r2"]!, by: 1)
        #expect(chat.currentId == "r2")
    }

    // MARK: chat:completion

    @Test func completionChoicesFillTheReply() {
        var reply = message("r", "u", "assistant")
        reply.applyCompletion(["choices": [["message": ["content": "Whole answer"]]]])
        #expect(reply.text == "Whole answer")

        var streamed = message("s", "u", "assistant")
        streamed.applyCompletion(["choices": [["delta": ["content": "\n"]]]])
        streamed.applyCompletion(["choices": [["delta": ["content": "Hel"]]]])
        streamed.applyCompletion(["choices": [["delta": ["content": "lo"]]]])
        #expect(streamed.content == "Hello")
    }

    @Test func completionKeepsTheFirstSourcesAndThePickedModel() {
        var reply = message("r", "u", "assistant")
        reply.applyCompletion(["sources": [["source": ["name": "A"]]], "selected_model_id": "llama"])
        reply.applyCompletion(["sources": [["source": ["name": "B"]]]])
        #expect(reply.sourceNames == ["A"])
        #expect(reply.selectedModelId == "llama")
    }
}
