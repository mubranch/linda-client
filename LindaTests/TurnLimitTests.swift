import Foundation
import Testing
@testable import Linda

@MainActor
struct TurnLimitTests {
    private func call(_ n: Int) -> JSONValue { ["type": "function_call", "call_id": .string("c\(n)"), "name": "run_command"] }

    @Test func aLimitIsReachedAtItsValueAndOffAtZero() {
        let limit = TurnLimit(steps: 10, minutes: 5, summaries: 2)
        #expect(limit.reached(steps: 9, seconds: 299, summaries: 1) == nil)
        #expect(limit.reached(steps: 10, seconds: 0, summaries: 0) == .steps(10))
        #expect(limit.reached(steps: 0, seconds: 300, summaries: 0) == .minutes(5))
        #expect(limit.reached(steps: 0, seconds: 0, summaries: 2) == .summaries(2))
        #expect(TurnLimit(steps: 0, minutes: 0, summaries: 0).reached(steps: 5000, seconds: 1e6, summaries: 99) == nil)
    }

    @Test func stepsAreTheReplysToolCalls() {
        let output: [JSONValue] = [["type": "reasoning"], call(1), ["type": "function_call_output", "call_id": "c1"], call(2), ["type": "message"]]
        #expect(TurnLimit.steps(in: output) == 2)
    }

    @Test func savedLimitsFallBackToTheDefaults() {
        let name = "TurnLimitTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(TurnLimit.saved(defaults) == TurnLimit())
        defaults.set(0, forKey: TurnLimit.stepsKey)
        defaults.set(30, forKey: TurnLimit.minutesKey)
        #expect(TurnLimit.saved(defaults) == TurnLimit(steps: 0, minutes: 30, summaries: TurnLimit.defaultSummaries))
    }

    @Test func theNoticeNamesTheLimit() {
        #expect(TurnLimit.Reason.steps(200).notice.contains("200 steps"))
        #expect(TurnLimit.Reason.minutes(90).notice.contains("90 minutes"))
        #expect(TurnLimit.Reason.summaries(5).notice.contains("5 times"))
    }

    @Test func aRunningReplyPastTheStepLimitIsStoppedAndSaysWhy() async {
        let app = AppModel()
        let chat = ChatController(app: app)
        var reply = ChatMessage(id: "a1", parentId: "u1", role: "assistant", content: "")
        reply.done = false
        chat.seed([ChatMessage(id: "u1", parentId: nil, role: "user", content: "Go"), reply], chatId: nil)
        chat.turnLimitForTesting = TurnLimit(steps: 3, minutes: 0, summaries: 0)
        chat.streamForTesting("a1")
        #expect(await chat.enforceTurnLimit() == false)
        chat.applyOutputForTesting("a1", (1...3).map(call))
        #expect(await chat.enforceTurnLimit())
        #expect(!chat.isStreaming)
        #expect(chat.messages["a1"]?.done == true)
        #expect(chat.limitNotices["a1"]?.contains("3 steps") == true)
    }

    @Test func aContinuedReplyCountsOnlyItsNewSteps() async {
        let app = AppModel()
        let chat = ChatController(app: app)
        var reply = ChatMessage(id: "a1", parentId: "u1", role: "assistant", content: "")
        reply.done = false
        reply.output = (1...5).map(call)
        chat.seed([ChatMessage(id: "u1", parentId: nil, role: "user", content: "Go"), reply], chatId: nil)
        chat.turnLimitForTesting = TurnLimit(steps: 3, minutes: 10, summaries: 2)
        chat.streamForTesting("a1")
        #expect(await chat.enforceTurnLimit() == false)
        chat.turnForTesting(began: Date().addingTimeInterval(-601), summaries: 0)
        #expect(await chat.enforceTurnLimit())
        #expect(chat.limitNotices["a1"]?.contains("10 minutes") == true)
    }
}
