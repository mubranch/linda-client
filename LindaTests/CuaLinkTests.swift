import Foundation
import Testing
@testable import Linda

/// Linda's connection to Cua Driver's helpers, without a helper: how what one writes is cut into lines, and the
/// messages and wordings the connection goes by.
@MainActor
struct CuaLinkTests {
    private func part(_ text: String) -> Data { Data(text.utf8) }

    /// The lines each part gives, in the order the parts came.
    private func cut(_ parts: [Data]) -> [[String]] {
        var lines = CuaLines()
        return parts.map { lines.add($0) }
    }

    // MARK: Lines

    /// The answer to a look is one long line that comes in several parts.
    @Test func aLineSplitOverThreePartsIsOneLine() {
        let lines = cut([part(#"{"jsonrpc":"2.0","#), part(#""id":7,"#), part(#""result":{}}"# + "\n")])
        #expect(lines == [[], [], [#"{"jsonrpc":"2.0","id":7,"result":{}}"#]])
    }

    @Test func twoLinesInOnePartAreTwoLines() {
        #expect(cut([part("one\ntwo\n")]) == [["one", "two"]])
        // What follows the last line end waits for its own.
        #expect(cut([part("one\ntwo\nthr"), part("ee\n")]) == [["one", "two"], ["three"]])
        #expect(cut([part("\n\none\n")]) == [["", "", "one"]])
    }

    @Test func aPartEndingAtALineEndLeavesNothingBehind() {
        #expect(cut([part("one\n"), part("two\n")]) == [["one"], ["two"]])
        #expect(cut([part("one"), part("\n"), part("two\n")]) == [[], ["one"], ["two"]])
    }

    @Test func anEmptyPartChangesNothing() {
        #expect(cut([Data()]) == [[]])
        #expect(cut([part("on"), Data(), part("e\n"), Data()]) == [[], [], ["one"], []])
    }

    /// A character of several bytes can be cut by the end of a part, wherever that falls.
    @Test func aCharacterSplitOverTwoPartsStaysWhole() {
        let text = "caf\u{E9} \u{2615}\u{FE0F} \u{65E5}\u{672C}\u{8A9E} na\u{EF}ve"
        let bytes = Array((text + "\n").utf8)
        // The é is two bytes, the fourth and fifth.
        #expect(cut([Data(bytes[..<4]), Data(bytes[4...])]) == [[], [text]])
        for split in 1..<bytes.count {
            let lines = cut([Data(bytes[..<split]), Data(bytes[split...])]).flatMap { $0 }
            #expect(lines == [text], "split after \(split) bytes")
        }
    }

    /// Several hundred KB in the parts a pipe hands over, which here are slices that don't begin at zero.
    @Test func aLongAnswerComesWholeAndInOrder() {
        let look = #"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"image","data":""# + String(repeating: "QUJD", count: 150_000) + #""}]}}"#
        let after = #"{"jsonrpc":"2.0","id":4,"result":{}}"#
        let bytes = Data((look + "\n" + after + "\n").utf8)
        var lines = CuaLines()
        var got: [String] = []
        var at = 0
        while at < bytes.count {
            let end = min(at + 65_536, bytes.count)
            got += lines.add(bytes[at..<end])
            at = end
        }
        #expect(got == [look, after])
        #expect(got.compactMap { CuaWire.parse($0)?.id } == [3, 4])
    }

    // MARK: Messages

    @Test func aRequestThatTookTooLongIsTakenBack() throws {
        let notice = CuaWire.cancelled(id: 41, reason: "timeout")
        #expect(notice.last == 0x0A)
        #expect(notice.dropLast().firstIndex(of: 0x0A) == nil)
        let sent = try #require(CuaWire.parse(String(decoding: notice.dropLast(), as: UTF8.self)))
        // A notice has no id of its own: the request it takes back is named in it.
        #expect(sent.id == nil)
        let expected: JSONValue = ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 41, "reason": "timeout"]]
        #expect(sent.message == expected)
    }

    /// What the helper asks or tells by itself carries a `method`, and is not the answer to a request of Linda's
    /// that happens to have the same number.
    @Test func whatTheHelperAsksIsNotAnAnswer() throws {
        let asked = try #require(CuaWire.parse(#"{"jsonrpc":"2.0","id":4,"method":"roots/list"}"#))
        #expect(asked.id == 4)
        #expect(!CuaWire.isAnswer(asked.message))
        let told = try #require(CuaWire.parse(#"{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info"}}"#))
        #expect(told.id == nil)
        #expect(!CuaWire.isAnswer(told.message))
        let answered = try #require(CuaWire.parse(#"{"jsonrpc":"2.0","id":4,"result":{"content":[]}}"#))
        #expect(answered.id == 4)
        #expect(CuaWire.isAnswer(answered.message))
        let refused = try #require(CuaWire.parse(#"{"jsonrpc":"2.0","id":5,"error":{"code":-32601,"message":"Unknown tool"}}"#))
        #expect(refused.id == 5)
        #expect(CuaWire.isAnswer(refused.message))
    }

    /// Only an object is a message.
    @Test func aLineThatIsNoMessageIsNotParsed() {
        for line in ["", "not json", "7", "\"text\"", "[1, 2]", "null", #"{"id":1"#] {
            #expect(CuaWire.parse(line) == nil, "\(line)")
        }
        #expect(CuaWire.parse(#"{"id":"abc","result":{}}"#)?.id == nil)
        #expect(CuaWire.parse(#"{"id":12,"result":{"isError":true}}"#)?.message["result"]?["isError"]?.bool == true)
    }

    /// `computer` ends its session only when the call holds `stop` and nothing beside it.
    @Test func stopIsSentAlone() {
        #expect(CuaWire.prepared(tool: "computer", arguments: ["stop": true]) == ["stop": true])
        #expect(CuaWire.prepared(tool: "computer", arguments: ["stop": true, "format": "png", "view": 3]) == ["stop": true])
        // Anything else is a call like any other.
        #expect(CuaWire.prepared(tool: "computer", arguments: ["stop": false]) == ["stop": false, "format": "jpeg"])
        #expect(CuaWire.prepared(tool: "computer", arguments: ["view": 3]) == ["view": 3, "format": "jpeg"])
        #expect(CuaWire.prepared(tool: "apps", arguments: ["stop": true]) == ["stop": true])
    }

    // MARK: Wordings

    /// A helper that never said hello was sent nothing, so the model is not told that an action may have happened.
    @Test func aHelperThatDidNotStartIsNotATimedOutAction() {
        #expect(CuaWire.unanswered(after: 30) == "Cua Driver didn't answer in 30 seconds.")
        #expect(CuaWire.timedOut(CuaWire.unanswered(after: 30)))
        let noHello = CuaWire.unanswered(after: 20, hello: true)
        #expect(noHello == "Cua Driver didn't start (no hello in 20 seconds).")
        #expect(!CuaWire.timedOut(noHello))
        // Nor with the helper's last words after it.
        #expect(!CuaWire.timedOut(noHello + " error: could not connect to the daemon"))
    }

    @Test func aSessionThatWasEndedIsToldApart() {
        #expect(CuaWire.sessionEnded("session_ended: session 'linda' has ended. Call start_session to begin a new one."))
        #expect(CuaWire.sessionEnded("session_ended"))
        #expect(CuaWire.sessionEnded("Session 'linda' has ended"))
        #expect(!CuaWire.sessionEnded("session 'linda' already exists"))
        #expect(!CuaWire.sessionEnded("No app is selected."))
        // Linda's own word that the reply has ended is not Cua Driver's.
        #expect(!CuaWire.sessionEnded(CuaWire.restedHint))
        #expect(!CuaWire.sessionEnded("Cua Driver was stopped. " + CuaWire.setupHint))
        // Nor is what a window shows.
        #expect(!CuaWire.sessionEnded("Row 4 is not in view 2.\nCurrent view 3 · window 9\n- [0] AXStaticText \"session_ended\""))
    }

    /// What the window shows comes after "Current view" and is the app's own text. A page about a certificate
    /// is not a permission CuaDriver lacks.
    @Test func whatAWindowShowsIsNotARefusal() {
        let shown = "Row 4 is not in view 2.\nCurrent view 3 · window 9\n- [0] AXStaticText \"This certificate is not trusted\"\n- [1] AXStaticText \"Access not granted\""
        #expect(CuaWire.explained(shown, foreground: false) == shown)
        #expect(CuaWire.explained(shown, foreground: true) == shown)
        for words in ["user_busy", "no visible window", "missing driver data", "target accessibility window is unavailable", "TCC"] {
            let window = "Row 4 is not in view 2.\nCurrent view 3 · window 9\n- [0] AXStaticText \"\(words)\""
            #expect(CuaWire.explained(window, foreground: true) == window, "\(words)")
        }
        // The refusal itself is read as before, and goes back whole.
        let refused = "Accessibility permission not granted\nCurrent view 3 · window 9\n- [0] AXStaticText \"Welcome\""
        #expect(CuaWire.explained(refused, foreground: false) == refused + " " + CuaWire.setupHint)
        let busy = "user_busy: the user kept typing\nCurrent view 3 · window 9\n- [0] AXStaticText \"Welcome\""
        #expect(CuaWire.explained(busy, foreground: true) == busy + " " + CuaWire.busyHint)
        let gone = "no visible window for that process. Call apps to list apps\nCurrent view 3 · window 9"
        #expect(CuaWire.explained(gone, foreground: true) == gone + " " + CuaWire.windowGoneHint)
        #expect(CuaWire.refusalPart(refused) == "Accessibility permission not granted")
        #expect(CuaWire.refusalPart("No app is selected.") == "No app is selected.")
    }
}
