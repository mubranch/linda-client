import Foundation
import Testing
@testable import Linda

/// Stopping a reply at any point leaves it finished, with what arrived and nothing still spinning.
struct StopTests {
    private func reply(output: [JSONValue], statuses: [JSONValue] = [], done: Bool = false) -> ChatMessage {
        var message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "", done: done)
        message.output = output
        message.statusHistory = statuses
        return message
    }

    @Test func stoppingMidThoughtEndsTheThought() {
        var message = reply(output: [
            ["type": "reasoning", "status": "in_progress", "content": [["type": "reasoning_text", "text": "Let me think"]]],
        ])
        message.markStopped()
        #expect(message.done)
        #expect(message.output[0]["status"]?.string == "incomplete")
        let steps = ChainStep.steps(message.displayOutput)
        #expect(steps.count == 1)
        #expect(steps.allSatisfy { !$0.running })
        #expect(steps[0].verb == "Thought")
    }

    @Test func stoppingMidToolCallAndApprovalEndsThem() {
        var message = reply(output: [
            ["type": "function_call", "call_id": "a", "name": "search_web", "status": "in_progress", "arguments": "{}"],
            ["type": "function_call", "call_id": "b", "name": "fetch_url", "status": "pending", "arguments": "{}"],
        ])
        message.markStopped()
        #expect(message.output.allSatisfy { $0["status"]?.string == "incomplete" })
        #expect(ChainStep.steps(message.displayOutput).allSatisfy { !$0.running })
    }

    @Test func finishedReplyDropsStaleWorkingStatus() {
        let statuses: [JSONValue] = [
            ["description": "Searched 42 sites", "done": true],
            ["description": "Research done - 42 sources. Writing answer...", "done": false],
        ]
        var message = reply(output: [], statuses: statuses)
        #expect(message.statusLine == "Research done - 42 sources. Writing answer...")
        message.markStopped()
        #expect(message.statusLine == "Searched 42 sites")
        #expect(message.liveStatusLine == nil)

        // Even a status the server marked done, when it says it is still working.
        let finished = reply(output: [], statuses: [["description": "Writing answer…", "done": true]], done: true)
        #expect(finished.statusLine == nil)
    }

    @Test func finishedReplyShowsNothingRunning() {
        // The server saved the reply as done but left a step marked as running.
        let message = reply(output: [
            ["type": "reasoning", "status": "in_progress", "content": [["type": "reasoning_text", "text": "Hmm"]]],
            ["type": "message", "content": [["type": "output_text", "text": "Answer"]]],
        ], done: true)
        #expect(message.displayOutput[0]["status"]?.string == "incomplete")
    }
}

/// A reply shows its thinking in a single disclosure group.
struct ThinkingGroupTests {
    private func thought(_ text: String) -> JSONValue {
        ["type": "reasoning", "status": "completed", "content": [["type": "reasoning_text", "text": .string(text)]]]
    }
    private func answer(_ text: String) -> JSONValue {
        ["type": "message", "content": [["type": "output_text", "text": .string(text)]]]
    }

    @Test func interleavedStepsMakeOneGroup() {
        let output: [JSONValue] = [
            thought("First"),
            answer("Part one"),
            thought("Second"),
            ["type": "function_call", "call_id": "c", "name": "search_web", "status": "completed", "arguments": "{}"],
            ["type": "function_call_output", "call_id": "c", "output": "[]"],
            thought("Third"),
            answer("Part two"),
        ]
        let segments = OutputSegment.split(output)
        let groups = segments.filter(\.isSteps)
        #expect(groups.count == 1)
        #expect(segments.first?.isSteps == true)
        guard case .steps(let items) = groups[0].kind else { return }
        #expect(items.count == 5)
        #expect(segments.count == 3)
    }

    @Test func thoughtsInARowReadAsOne() {
        let steps = ChainStep.steps([thought("Alpha"), thought("Beta"), thought("Gamma")])
        #expect(steps.count == 1)
        guard case .text(let text)? = steps.first?.detail else { Issue.record("no detail"); return }
        #expect(text.contains("Alpha") && text.contains("Gamma"))
    }

    @Test func inlineReasoningIsLiftedOutOfTheText() {
        let content = """
        <details type="reasoning" done="true" duration="3">
        <summary>Thought for 3 seconds</summary>
        > Step one
        > Step two
        </details>
        <think>More thinking</think>
        The answer is 4.
        """
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: content)
        let items = message.displayOutput
        #expect(items.map { $0["type"]?.string } == ["reasoning", "reasoning", "message"])
        #expect(message.text == "The answer is 4.")
        #expect(OutputSegment.split(items).filter(\.isSteps).count == 1)
        #expect(ChainStep.steps(items).count == 1)
    }

    @Test func unclosedThinkIsRunningOnlyWhileStreaming() {
        let streaming = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "<think>Working on it", done: false)
        #expect(streaming.displayOutput.first?["status"]?.string == "in_progress")
        let stopped = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "<think>Working on it", done: true)
        #expect(stopped.displayOutput.first?["status"]?.string == "completed")
        #expect(stopped.text.isEmpty)
    }

    @Test func legacyToolCallBlocksBecomeSteps() {
        let content = #"<details type="tool_calls" done="true" id="t1" name="search_web" arguments="{&quot;query&quot;:&quot;swift&quot;}" result="[]"><summary>Tool Executed</summary></details>Done."#
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: content)
        let items = message.displayOutput
        #expect(items.first?["name"]?.string == "search_web")
        #expect(items.first?["arguments"]?.string == #"{"query":"swift"}"#)
        #expect(message.text == "Done.")
    }
}

/// Reloading the chat keeps what the person has seen: stopped partial replies and new versions.
struct HistoryMergeTests {
    private func message(_ id: String, parent: String?, role: String = "assistant", content: String = "",
                         done: Bool = true, children: [String] = []) -> ChatMessage {
        var m = ChatMessage(id: id, parentId: parent, role: role, content: content, done: done)
        m.childrenIds = children
        return m
    }

    @Test func stoppedReplyKeepsTheFullerPartial() {
        let local = ["r": message("r", parent: "u", content: "A long partial answer", done: true)]
        let server = ["u": message("u", parent: nil, role: "user", children: ["r"]),
                      "r": message("r", parent: "u", content: "A long", done: false)]
        let merged = ChatHistoryMerge.merge(server: server, local: local, stopped: ["r"], finished: [], unsynced: [])
        #expect(merged["r"]?.content == "A long partial answer")
        #expect(merged["r"]?.done == true)
    }

    @Test func newVersionStaysUntilTheServerHasIt() {
        let server = ["u": message("u", parent: nil, role: "user", children: ["r1"]),
                      "r1": message("r1", parent: "u", content: "First")]
        var local = server
        local["u"]?.childrenIds.append("r2")
        local["r2"] = message("r2", parent: "u", done: false)
        let merged = ChatHistoryMerge.merge(server: server, local: local, stopped: [], finished: [], unsynced: ["r2"])
        #expect(merged["r2"] != nil)
        #expect(merged["u"]?.childrenIds == ["r1", "r2"])
    }

    @Test func stoppedBeforeTheServerSawIt() {
        let server = ["u": message("u", parent: nil, role: "user", children: ["r1"]),
                      "r1": message("r1", parent: "u", content: "First")]
        var local = server
        local["r2"] = message("r2", parent: "u", done: false)
        let merged = ChatHistoryMerge.merge(server: server, local: local, stopped: ["r2"], finished: [], unsynced: ["r2"])
        #expect(merged["r2"]?.done == true)
        #expect(merged["u"]?.childrenIds == ["r1", "r2"])
    }

    @Test func finishedReplyIsNotRunAgainByALaggingSave() {
        let local = ["r": message("r", parent: "u", content: "Whole answer", done: true)]
        let server = ["r": message("r", parent: "u", content: "Whole", done: false)]
        let merged = ChatHistoryMerge.merge(server: server, local: local, stopped: [], finished: ["r"], unsynced: [])
        #expect(merged["r"]?.done == true)
        #expect(merged["r"]?.content == "Whole answer")
    }

    @Test func serverRewriteOfAFinishedReplyWins() {
        let local = ["r": message("r", parent: "u", content: "Answer with a long footer", done: true)]
        let server = ["r": message("r", parent: "u", content: "Answer", done: true)]
        let merged = ChatHistoryMerge.merge(server: server, local: local, stopped: [], finished: ["r"], unsynced: [])
        #expect(merged["r"]?.content == "Answer")
    }

    @Test func abandonedRepliesSkipApprovalsAndRunningOnes() {
        var waiting = message("w", parent: "u", done: false)
        waiting.output = [["type": "function_call", "status": "pending", "call_id": "x"]]
        let messages = [
            "a": message("a", parent: "u", done: false),
            "s": message("s", parent: "u", done: false),
            "w": waiting,
            "d": message("d", parent: "u", done: true),
        ]
        #expect(ChatHistoryMerge.abandoned(in: messages, except: ["s"]) == ["a"])
    }
}
