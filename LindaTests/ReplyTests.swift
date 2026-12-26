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

/// A reply shows its thinking where it happened, in groups between the text, as Open WebUI does.
struct ThinkingGroupTests {
    /// A step whose tool returned an error is marked as failed; one that returned a result is not.
    /// The server leaves a thought "in_progress" when the model moves on: only the last one can still be running.
    @Test func onlyTheLastThoughtIsStillRunning() {
        func thought(_ text: String?) -> JSONValue {
            .object(["type": .string("reasoning"), "status": .string("in_progress"),
                     "summary": .array(text.map { [.object(["text": .string($0)])] } ?? [])])
        }
        func search(_ id: String, status: String) -> JSONValue {
            .object(["type": .string("function_call"), "name": .string("search_web"), "call_id": .string(id),
                     "arguments": .string("{}"), "status": .string(status)])
        }
        let items = [thought("First"), search("a", status: "in_progress"), search("b", status: "in_progress"), thought(nil)]
        #expect(ChainStep.steps(items).map(\.running) == [false, true, true, true])
        // Two calls side by side are both still running, with no thought after them.
        #expect(ChainStep.steps(Array(items.prefix(3))).map(\.running) == [false, true, true])
        // The reply went on past these steps, or ended: nothing runs, and a thought with no text is gone.
        let settled = ChainStep.steps(items, settled: true)
        #expect(settled.count == 3)
        #expect(settled.allSatisfy { !$0.running })
        #expect(settled.first?.verb == "Thought")
    }

    /// A step names what it acted on in words: a file by its name, never a line offset or an id.
    @Test func aStepNeverShowsABareNumberOrId() {
        func call(_ name: String, _ arguments: String) -> JSONValue {
            .object(["type": .string("function_call"), "name": .string(name), "call_id": .string(name),
                     "arguments": .string(arguments), "status": .string("completed")])
        }
        let read = ChainStep.steps([call("read_file", #"{"path":"/notes/q3_notes.md","offset":"3400"}"#)])[0]
        #expect(read.verb == "Read q3_notes.md")
        #expect(read.target.isEmpty)
        let offsetOnly = ChainStep.steps([call("read_file", #"{"file_id":"0b6c1f0e-1d2a-4f6e-9a55-3c1f0d2a7b11","offset":"3400"}"#)])[0]
        #expect(offsetOnly.verb == "Read a file")
        #expect(offsetOnly.target.isEmpty)
        let other = ChainStep.steps([call("lookup_thing", #"{"id":"42","limit":"10"}"#)])[0]
        #expect(other.target.isEmpty)
        #expect(ChainStep.steps([call("lookup_thing", #"{"id":"42","city":"Denver"}"#)])[0].target == "Denver")
    }

    @Test func aStepThatReturnedAnErrorIsFailed() {
        let call: JSONValue = ["type": "function_call", "call_id": "c1", "name": "fetch_url", "arguments": "{\"url\":\"https://example.com\"}", "status": "completed"]
        #expect(ChainStep.failed(call, output: "Error: 404 Not Found"))
        #expect(ChainStep.failed(call, output: "{\"error\": \"timeout\"}"))
        #expect(ChainStep.failed(["type": "function_call", "status": "failed"], output: nil))
        #expect(!ChainStep.failed(call, output: "Errors are rare in this data set."))
        #expect(!ChainStep.failed(call, output: "{\"error\": null, \"title\": \"Page\"}"))
        #expect(!ChainStep.failed(call, output: nil))
    }

    private func thought(_ text: String) -> JSONValue {
        ["type": "reasoning", "status": "completed", "content": [["type": "reasoning_text", "text": .string(text)]]]
    }
    private func answer(_ text: String) -> JSONValue {
        ["type": "message", "content": [["type": "output_text", "text": .string(text)]]]
    }

    private func call(_ id: String) -> [JSONValue] {
        [["type": "function_call", "call_id": .string(id), "name": "search_web", "status": "completed", "arguments": "{}"],
         ["type": "function_call_output", "call_id": .string(id), "output": "[]"]]
    }

    private func kinds(_ segments: [OutputSegment]) -> [String] {
        segments.map { segment in
            switch segment.kind {
            case .steps(let items): "steps(\(items.count))"
            case .item(_, let item): item["type"]?.string ?? "?"
            }
        }
    }

    @Test func stepsStayWhereTheyHappened() {
        // Thinking after some of the text shows after that text, as in Open WebUI.
        let output: [JSONValue] = [thought("First"), answer("Part one"), thought("Second"), answer("Part two")]
        #expect(kinds(OutputSegment.split(output)) == ["steps(1)", "message", "steps(1)", "message"])
        // Without a tool call there's nothing to fold.
        #expect(kinds(OutputSegment.split(output, fold: true)) == ["steps(1)", "message", "steps(1)", "message"])
    }

    @Test func theStepsLineSaysEverythingThatWasDone() {
        func search(_ id: String) -> [JSONValue] {
            [["type": "function_call", "call_id": .string(id), "name": "search_web", "arguments": #"{"query":"x"}"#, "status": "completed"],
             ["type": "function_call_output", "call_id": .string(id), "output": "ok"]]
        }
        func fetch(_ id: String) -> [JSONValue] {
            [["type": "function_call", "call_id": .string(id), "name": "fetch_url", "arguments": #"{"url":"https://example.com"}"#, "status": "completed"],
             ["type": "function_call_output", "call_id": .string(id), "output": "ok"]]
        }
        #expect(ChainStep.summary(of: ChainStep.steps([thought("One")], settled: true)) == "Thought process")
        #expect(ChainStep.summary(of: ChainStep.steps(search("a"), settled: true)) == "Searched the web")
        let all = [thought("One")] + search("a") + fetch("b") + fetch("c") + [thought("Two")]
        #expect(ChainStep.summary(of: ChainStep.steps(all, settled: true)) == "Thought, searched the web and read 2 pages")
    }

    @Test func thinkingAfterTheLastTextIsShown() {
        let output: [JSONValue] = [thought("First"), answer("Answer"), thought("Second thoughts")]
        let segments = OutputSegment.split(output)
        #expect(kinds(segments) == ["steps(1)", "message", "steps(1)"])
        guard case .steps(let items) = segments[2].kind else { Issue.record("no steps"); return }
        #expect(ChainStep.steps(items).first?.target == "Second thoughts")
    }

    @Test func foldingPutsTheWorkBeforeTheAnswerInOneGroupInOrder() {
        let output: [JSONValue] = [thought("First"), answer("Part one")] + call("c") + [thought("Third"), answer("Part two")]
        #expect(kinds(OutputSegment.split(output)) == ["steps(1)", "message", "steps(3)", "message"])
        // In a reply, every run of steps is one group at the top, with the text between left in order under it.
        #expect(kinds(OutputSegment.gathered(OutputSegment.split(output))) == ["steps(4)", "message", "message"])
        let folded = OutputSegment.split(output, fold: true)
        #expect(kinds(folded) == ["steps(5)", "message"])
        guard case .steps(let items) = folded[0].kind else { Issue.record("no steps"); return }
        #expect(ChainStep.steps(items).map(\.verb) == ["Thought", "Wrote", "Searched the web", "Thought"])
    }

    @Test func foldingWaitsForApprovals() {
        let pending: JSONValue = ["type": "function_call", "call_id": "p", "name": "run", "status": "pending", "arguments": "{}"]
        let output: [JSONValue] = [thought("First"), answer("Part one"), pending]
        #expect(kinds(OutputSegment.split(output, fold: true)) == ["steps(1)", "message", "steps(1)"])
    }

    @Test func aToolOutputStaysWithItsCall() {
        // Text the model wrote between a call and its result doesn't take the result away from the call.
        let output: [JSONValue] = [call("c")[0], answer("While that runs"), call("c")[1]]
        let segments = OutputSegment.split(output)
        #expect(kinds(segments) == ["steps(2)", "message"])
    }

    @Test func anEmptyMessageDoesNotSplitSteps() {
        let output: [JSONValue] = [thought("First"), answer(""), thought("Second")]
        #expect(kinds(OutputSegment.split(output)) == ["steps(2)"])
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
        let groups = OutputSegment.split(items).filter(\.isSteps)
        #expect(groups.count == 1)
        guard case .steps(let stepItems)? = groups.first?.kind else { Issue.record("no steps"); return }
        #expect(ChainStep.steps(stepItems).count == 1)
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
