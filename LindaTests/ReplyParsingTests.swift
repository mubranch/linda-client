import Foundation
import Testing
@testable import Linda

/// Only the blocks the server writes are lifted out of a reply; tags the model writes as text stay text.
struct InlineTagParsingTests {
    private func messageItem(_ text: String, status: String = "completed") -> JSONValue {
        ["type": "message", "status": .string(status), "content": [["type": "output_text", "text": .string(text)]]]
    }

    @Test func thinkInInlineCodeStaysInTheAnswer() {
        let text = "To hide DeepSeek's `<think>` output, strip everything up to `</think>` before showing it. Then render the rest."
        // Reply with output items.
        var withOutput = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        withOutput.output = [messageItem(text)]
        #expect(withOutput.displayOutput.map { $0["type"]?.string } == ["message"])
        #expect(withOutput.text == text)
        // Reply without output items (older servers).
        let plain = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        #expect(plain.displayOutput.map { $0["type"]?.string } == ["message"])
        #expect(plain.text == text)
    }

    @Test func thinkInTheMiddleOfAReplyIsText() {
        let text = "Models like R1 wrap their reasoning in <think> tags, then answer."
        let plain = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        #expect(plain.text == text)
        var withOutput = plain
        withOutput.output = [messageItem(text)]
        #expect(withOutput.text == text)
    }

    @Test func thinkAtTheStartWithOutputItemsIsNotLifted() {
        let text = "<think>not reasoning</think> literal"
        var message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        message.output = [messageItem(text)]
        #expect(message.displayOutput.map { $0["type"]?.string } == ["message"])
    }

    @Test func leadingThinkWithoutOutputItemsIsLifted() {
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "  \n<thinking>Hmm</thinking>\nAnswer")
        #expect(message.displayOutput.map { $0["type"]?.string } == ["reasoning", "message"])
        #expect(message.text == "Answer")
    }

    @Test func fencedDetailsExampleKeepsItsMarkup() {
        let text = """
        Here is a collapsible section:

        ```html
        <details>
        <summary>More</summary>
        Hidden text
        </details>
        ```
        """
        var withOutput = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        withOutput.output = [messageItem(text)]
        #expect(withOutput.text == text)
        let plain = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        #expect(plain.text == text)
    }

    @Test func untypedDetailsOutsideCodeIsLeftAlone() {
        let text = "Intro\n<details><summary>More</summary>Body</details>\nOutro"
        let plain = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        #expect(plain.text == text)
        // Even next to a block the server wrote.
        let mixed = #"<details type="reasoning" done="true"><summary>Thought</summary>> hm</details>"# + "\n" + text
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: mixed)
        #expect(message.displayOutput.map { $0["type"]?.string } == ["reasoning", "message"])
        #expect(message.text == text)
    }

    @Test func typedDetailsInsideAFenceIsCode() {
        let text = "Example:\n```\n<details type=\"reasoning\" done=\"true\">\n> x\n</details>\n```\nEnd"
        let plain = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        #expect(plain.displayOutput.map { $0["type"]?.string } == ["message"])
        #expect(plain.text == text)
    }

    @Test func serverReasoningAndToolCallsInAMessageItemAreStillLifted() {
        let text = #"<details type="reasoning" done="true" duration="2"><summary>Thought for 2 seconds</summary>"#
            + "\n> Look it up\n</details>\n"
            + #"<details type="tool_calls" done="true" id="t1" name="search_web" arguments="{}" result="[]"><summary>Tool Executed</summary></details>"#
            + "\nFound it."
        var message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: text)
        message.output = [messageItem(text)]
        let items = message.displayOutput
        #expect(items.map { $0["type"]?.string } == ["reasoning", "function_call", "function_call_output", "message"])
        #expect(items[1]["call_id"]?.string == "t1")
        #expect(message.text == "Found it.")
    }

    @Test func inlineToolCallWithoutIdKeepsItsIdAcrossRenders() {
        let content = #"Before <details type="tool_calls" done="true" name="search_web" arguments="{}" result="ok"><summary>Tool</summary></details>After"#
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: content)
        let first = message.displayOutput.first { $0["type"]?.string == "function_call" }?["call_id"]?.string
        let second = message.displayOutput.first { $0["type"]?.string == "function_call" }?["call_id"]?.string
        #expect(first != nil)
        #expect(first == second)
        let output = message.displayOutput.first { $0["type"]?.string == "function_call_output" }
        #expect(output?["call_id"]?.string == first)
    }
}

/// Cited passages are cut by the server's offsets, which count Unicode code points.
struct CitationSliceTests {
    @Test func windowsLineEndingsDoNotShiftThePassage() {
        let text = "First line\r\nSecond line\r\nThird line"
        // Code-point offsets of "Third line" (each \r\n counts as two).
        let start = 10 + 2 + 11 + 2
        let source: JSONValue = [
            "source": ["id": "doc", "name": "doc.txt"],
            "document": [.string(text)],
            "metadata": [["source": "doc", "name": "doc.txt"]],
            "paragraphs": [[["id": 3, "start": .number(Double(start)), "end": .number(Double(start + 10))]]],
        ]
        let citations = Citation.from([source])
        let selection = SourceSelection.resolve("1#3", in: citations)
        #expect(selection?.passages.first?.text == "Third line")
    }
}

/// Streaming events land in the right item and field.
struct ResponseEventTests {
    private func reply() -> ChatMessage {
        ChatMessage(id: "r", parentId: "u", role: "assistant", content: "", done: false)
    }

    @Test func toolArgumentsGoToTheCall() {
        var message = reply()
        message.apply(responseEvent: ["type": "response.output_item.added", "output_index": 0,
                                      "item": ["type": "function_call", "id": "fc1", "call_id": "c1", "name": "search_web", "arguments": ""]])
        message.apply(responseEvent: ["type": "response.function_call_arguments.delta", "output_index": 0, "item_id": "fc1", "delta": "{\"q\":"])
        message.apply(responseEvent: ["type": "response.function_call_arguments.delta", "output_index": 0, "item_id": "fc1", "delta": "\"x\"}"])
        #expect(message.output.count == 1)
        #expect(message.output[0]["arguments"]?.string == "{\"q\":\"x\"}")
        #expect(message.output[0]["content"] == nil)
        #expect(message.text.isEmpty)
    }

    @Test func argumentsForAMissingCallAreDropped() {
        var message = reply()
        message.apply(responseEvent: ["type": "response.function_call_arguments.delta", "output_index": 0, "delta": "{}"])
        #expect(message.output.isEmpty)
    }

    @Test func reasoningSummaryGoesToItsSummaryPart() {
        var message = reply()
        message.apply(responseEvent: ["type": "response.output_item.added", "output_index": 0,
                                      "item": ["type": "reasoning", "id": "rs1", "summary": []]])
        message.apply(responseEvent: ["type": "response.reasoning_summary_text.delta", "output_index": 0, "summary_index": 1, "delta": "Second"])
        message.apply(responseEvent: ["type": "response.reasoning_summary_text.delta", "output_index": 0, "summary_index": 0, "delta": "First"])
        let summary = message.output[0]["summary"]?.array ?? []
        #expect(summary.map { $0["text"]?.string } == ["First", "Second"])
        #expect(message.output[0]["content"]?.array?.isEmpty ?? true)
    }

    @Test func addedItemDoesNotReplaceADifferentOne() {
        var message = reply()
        message.apply(responseEvent: ["type": "response.output_item.added", "output_index": 0,
                                      "item": ["type": "message", "id": "m1", "content": []]])
        message.apply(responseEvent: ["type": "response.output_text.delta", "output_index": 0, "delta": "Hello"])
        // The server's index is off by one from ours: the new call is inserted, the text survives.
        message.apply(responseEvent: ["type": "response.output_item.added", "output_index": 0,
                                      "item": ["type": "function_call", "id": "fc1", "call_id": "c1", "name": "t", "arguments": ""]])
        #expect(message.output.map { $0["id"]?.string } == ["fc1", "m1"])
        // Deltas follow their item by id, wherever it is now.
        message.apply(responseEvent: ["type": "response.output_text.delta", "output_index": 0, "item_id": "m1", "delta": " there"])
        #expect(message.text == "Hello there")
        // `done` replaces the item with the same id.
        message.apply(responseEvent: ["type": "response.output_item.done", "output_index": 5,
                                      "item": ["type": "message", "id": "m1", "status": "completed",
                                               "content": [["type": "output_text", "text": "Hello there!"]]]])
        #expect(message.output.count == 2)
        #expect(message.text == "Hello there!")
    }

    @Test func outlandishIndexesAreClamped() {
        var message = reply()
        message.apply(responseEvent: ["type": "response.output_text.delta", "output_index": 1_000_000, "content_index": 1_000_000, "delta": "x"])
        #expect(message.output.count <= 17)
        #expect((message.output.last?["content"]?.array?.count ?? 0) <= 17)
        message.apply(responseEvent: ["type": "response.output_text.delta", "output_index": -5, "delta": "y"])
        #expect(message.output.count <= 17)
    }
}
