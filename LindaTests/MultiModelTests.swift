import Foundation
import Testing
@testable import Linda

/// A question asked of several models: the request's shape (as Open WebUI 0.14's Chat.svelte sends it), one
/// reply per model under the same question, the replies streaming together, and their columns.
@MainActor
struct MultiModelTests {
    private func message(_ id: String, _ parent: String?, _ role: String = "user", children: [String] = [],
                         model: String? = nil, modelIdx: Int? = nil, models: [String] = [], done: Bool = true,
                         time: Int = 0) -> ChatMessage {
        var m = ChatMessage(id: id, parentId: parent, role: role, content: "", model: model, done: done)
        m.childrenIds = children
        m.modelIdx = modelIdx
        m.models = models
        m.timestamp = time
        return m
    }

    private func event(_ type: String, _ data: JSONValue, message: String) -> JSONValue {
        ["chat_id": "c", "message_id": .string(message), "data": ["type": .string(type), "data": data]]
    }

    // MARK: Request

    @Test func modelsAreTheFirstThenTheOthersEachOnce() {
        #expect(ChatController.turnModels("a", also: []) == ["a"])
        #expect(ChatController.turnModels("a", also: ["b", "a", "c", "b", ""]) == ["a", "b", "c"])
    }

    @Test func eachModelGetsAReplyInItsColumn() {
        let replies = ChatController.turnReplies(models: ["a", "b"])
        #expect(replies.map(\.model) == ["a", "b"])
        #expect(replies.map(\.modelIdx) == [0, 1])
        #expect(Set(replies.map(\.id)).count == 2)
    }

    @Test func messageIdsListEachReplyWithItsModelAndColumn() {
        let ids = ChatController.messageIds([.init(model: "a", id: "r1", modelIdx: 0), .init(model: "b", id: "r2", modelIdx: 1)])
        #expect(ids == [["model_id": "a", "message_id": "r1", "modelIdx": 0],
                        ["model_id": "b", "message_id": "r2", "modelIdx": 1]])
    }

    @Test func userMessageNamesTheModelsItAsks() {
        let user = message("u1", "r0")
        let payload = ChatController.userMessagePayload(user, models: ["a", "b"], files: [],
                                                        now: Date(timeIntervalSince1970: 100))
        #expect(payload["models"] == ["a", "b"])
        #expect(payload["parentId"] == "r0")
        #expect(payload["childrenIds"] == [])
        #expect(payload["timestamp"] == 100)
        #expect(payload["files"] == nil)
    }

    @Test func savedQuestionKeepsItsModelsAndRepliesTheirColumn() {
        let user = ChatMessage(json: ["id": "u", "role": "user", "content": "Hi", "models": ["a", "b"]])
        let reply = ChatMessage(json: ["id": "r", "role": "assistant", "parentId": "u", "model": "b", "modelIdx": 1])
        #expect(user?.models == ["a", "b"])
        #expect(reply?.modelIdx == 1)
        #expect(ChatMessage(json: ["id": "x"])?.modelIdx == nil)
    }

    // MARK: Streaming together

    private func chatWithTurn() -> (ChatController, [String]) {
        let chat = ChatController(app: AppModel())
        chat.seed([message("u1", nil, children: ["r1"], time: 1), message("r1", "u1", "assistant", model: "a", time: 2)],
                  chatId: "c")
        let ids = chat.showReplies(user: message("u2", "r1"), isNewUserMessage: true,
                                   replies: ChatController.turnReplies(models: ["a", "b"]))
        return (chat, ids)
    }

    @Test func turnShowsOneReplyPerModelUnderTheQuestion() {
        let (chat, ids) = chatWithTurn()
        #expect(ids.count == 2)
        #expect(chat.messages["u2"]?.childrenIds == ids)
        #expect(chat.messages["u2"]?.models == ["a", "b"])
        #expect(ids.map { chat.messages[$0]?.parentId } == ["u2", "u2"])
        #expect(ids.map { chat.messages[$0]?.model } == ["a", "b"])
        #expect(ids.map { chat.messages[$0]?.modelIdx } == [0, 1])
        // The last model's reply is followed, as the web app sets currentId to the last reply.
        #expect(chat.currentId == ids[1])
        #expect(chat.streamingMessageId == ids[1])
        #expect(chat.streamingPeers == [ids[0]])
    }

    @Test func turnEndsWithTheLastReply() {
        let (chat, ids) = chatWithTurn()
        // The followed reply ends first: the other carries the turn on, and the followed one stays in view.
        chat.handle(event("chat:completion", ["done": true], message: ids[1]))
        #expect(chat.isStreaming)
        #expect(chat.streamingMessageId == ids[0])
        #expect(chat.currentId == ids[1])
        chat.handle(event("chat:completion", ["done": true], message: ids[0]))
        #expect(!chat.isStreaming)
    }

    @Test func peerEndingFirstLeavesTheFollowedOneStreaming() {
        let (chat, ids) = chatWithTurn()
        chat.handle(event("chat:completion", ["done": true], message: ids[0]))
        #expect(chat.streamingMessageId == ids[1])
        #expect(chat.streamingPeers.isEmpty)
        chat.handle(event("chat:completion", ["done": true], message: ids[1]))
        #expect(!chat.isStreaming)
    }

    @Test func failedSendTakesBackEveryReply() {
        let (chat, ids) = chatWithTurn()
        chat.rollBackTurn(user: message("u2", "r1"), replyIds: ids, isNewUserMessage: true, previousCurrentId: "r1", error: "x")
        #expect(chat.messages["u2"] == nil)
        #expect(ids.allSatisfy { chat.messages[$0] == nil })
        #expect(!chat.isStreaming)
        #expect(chat.streamingPeers.isEmpty)
        #expect(chat.currentId == "r1")
    }

    // MARK: Columns

    /// u asked a and b; a has two versions (ra1, ra2), b one (rb).
    private func answered() -> ChatController {
        let chat = ChatController(app: AppModel())
        chat.seed([
            message("u", nil, children: ["ra1", "rb", "ra2"], models: ["a", "b"], time: 1),
            message("ra1", "u", "assistant", model: "a", modelIdx: 0, time: 2),
            message("rb", "u", "assistant", model: "b", modelIdx: 1, time: 2),
            message("ra2", "u", "assistant", model: "a", modelIdx: 0, time: 3),
        ], chatId: "c")
        return chat
    }

    @Test func repliesGroupByColumn() {
        let chat = answered()
        let columns = ChatController.replyColumns(question: chat.messages["u"]!, messages: chat.messages)
        #expect(columns?.map(\.model) == ["a", "b"])
        #expect(columns?.map(\.ids) == [["ra1", "ra2"], ["rb"]])
    }

    @Test func repliesSavedWithoutAColumnGroupByModel() {
        let messages: [String: ChatMessage] = [
            "u": message("u", nil, children: ["x", "y"], models: ["a", "b"]),
            "x": message("x", "u", "assistant", model: "b"),
            "y": message("y", "u", "assistant", model: "a"),
        ]
        let columns = ChatController.replyColumns(question: messages["u"]!, messages: messages)
        #expect(columns?.map(\.ids) == [["y"], ["x"]])
    }

    @Test func oneModelHasNoColumns() {
        let messages = ["u": message("u", nil, children: ["r"], models: ["a"]), "r": message("r", "u", "assistant", model: "a")]
        #expect(ChatController.replyColumns(question: messages["u"]!, messages: messages) == nil)
    }

    @Test func versionArrowsStayInTheirColumn() {
        let chat = answered()
        // ra2 is current (seeded last).
        #expect(chat.branchPosition(of: chat.messages["ra2"]!) == (2, 2))
        #expect(chat.branchPosition(of: chat.messages["rb"]!) == (1, 1))
        chat.switchBranch(of: chat.messages["ra2"]!, by: -1)
        #expect(chat.currentId == "ra1")
        chat.switchBranch(of: chat.messages["ra1"]!, by: -1)
        #expect(chat.currentId == "ra1")
    }

    @Test func eachColumnShowsItsFollowedOrPickedOrNewestVersion() {
        let chat = answered()
        chat.switchBranch(of: chat.messages["ra2"]!, by: -1)
        var shown = chat.replyColumns(around: chat.messages["ra1"]!)?.map(\.shown.id)
        #expect(shown == ["ra1", "rb"])
        // Going on from b's reply keeps a's column on the version picked there.
        chat.showReply("rb")
        #expect(chat.currentId == "rb")
        shown = chat.replyColumns(around: chat.messages["rb"]!)?.map(\.shown.id)
        #expect(shown == ["ra1", "rb"])
    }

    // MARK: Picker and layout

    @Test func checkboxesAddAndRemoveModels() {
        var pick = ModelPicker.toggled("b", selection: "a", also: [])
        #expect(pick.selection == "a" && pick.also == ["b"])
        pick = ModelPicker.toggled("c", selection: pick.selection, also: pick.also)
        #expect(pick.also == ["b", "c"])
        pick = ModelPicker.toggled("b", selection: pick.selection, also: pick.also)
        #expect(pick.also == ["c"])
        // Unticking the first model makes the next one first; the last one stays ticked.
        pick = ModelPicker.toggled("a", selection: pick.selection, also: pick.also)
        #expect(pick.selection == "c" && pick.also.isEmpty)
        pick = ModelPicker.toggled("c", selection: pick.selection, also: pick.also)
        #expect(pick.selection == "c" && pick.also.isEmpty)
    }

    @Test func labelCountsTheOtherModels() {
        #expect(ModelPicker.label("Model A", extra: 0) == "Model A")
        #expect(ModelPicker.label("Model A", extra: 1) == "Model A + 1")
    }

    @Test func twoColumnsShareTheWidthMoreScroll() {
        #expect(MultiReplyView.columnWidth(800, count: 2, spacing: 12) == 394)
        #expect(MultiReplyView.columnWidth(800, count: 3, spacing: 12) < 394)
        #expect(MultiReplyView.columnWidth(400, count: 4, spacing: 12) == 260)
    }
}
