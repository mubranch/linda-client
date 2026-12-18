import Foundation
import SwiftUI
import Testing
@testable import Linda

/// Code highlighting, snippet links and heights, and the paced reveal of a streaming reply.
struct RichContentTests {
    private func colored(_ text: AttributedString, _ word: String) -> Bool {
        guard let range = text.range(of: word) else { return false }
        return text[range].runs.allSatisfy { $0.foregroundColor != nil }
    }

    @Test func tableColumnsNeverComeToMoreThanTheColumnWidth() {
        // A five-column table in a side panel's column: two wide columns would leave the middle ones under
        // the minimum, and held at it they used to push the table (and the whole chat column) past its edge.
        let ideal: [CGFloat] = [300, 70, 180, 520, 1500]
        let widths = TableLayout.widths(ideal: ideal, available: 560, minColumn: 64)
        #expect(widths.reduce(0, +) <= 560)
        #expect(widths.allSatisfy { $0 >= 64 })
        #expect(widths[1] == 70)
        #expect(widths[4] > widths[3] && widths[3] > widths[0])
        // A table that fits keeps its widths.
        #expect(TableLayout.widths(ideal: [100, 200], available: 560, minColumn: 64) == [100, 200])
    }

    @Test func liveCodeLeavesOnlyTheLineBeingWrittenPlain() {
        let code = "let a = 1\nlet b"
        let live = SyntaxHighlighter.highlight(code, language: "swift", live: true)
        #expect(String(live.characters) == code)
        #expect(colored(live, "let"))
        let tail = live[live.range(of: "let b")!]
        #expect(tail.runs.allSatisfy { $0.foregroundColor == nil })
        // Finished, the whole block is coloured.
        let done = SyntaxHighlighter.highlight(code, language: "swift")
        let lastLet = done.range(of: "let", options: .backwards)!
        #expect(done[lastLet].runs.allSatisfy { $0.foregroundColor != nil })
    }

    @Test func cssSelectorsAreStillColored() {
        let css = ".card {\n  color: red;\n}"
        #expect(colored(SyntaxHighlighter.highlight(css, language: "css"), ".card"))
    }

    @Test func longCSSWithoutBracesHighlightsQuickly() {
        let css = String(repeating: "word ", count: 10_000)
        let start = Date()
        _ = SyntaxHighlighter.highlight(css, language: "css")
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func snippetLinksOpenOnlyWebAndMail() {
        #expect(HTMLSnippet.opensExternally(URL(string: "https://example.com")!))
        #expect(HTMLSnippet.opensExternally(URL(string: "HTTP://example.com")!))
        #expect(HTMLSnippet.opensExternally(URL(string: "mailto:a@b.c")!))
        #expect(!HTMLSnippet.opensExternally(URL(string: "file:///Applications/Utilities/Terminal.app")!))
        #expect(!HTMLSnippet.opensExternally(URL(string: "smb://host/share")!))
        #expect(!HTMLSnippet.opensExternally(URL(string: "someapp://do")!))
    }

    @Test func snippetHeightsAreRememberedByContentAndWidth() {
        let kind = WebSnippetView.Kind.mathBlock("x^2 \(UUID())")
        #expect(SnippetHeights.value(for: kind, width: nil) == nil)
        SnippetHeights.store(120, for: kind, width: 600)
        #expect(SnippetHeights.value(for: kind, width: nil) == 120)
        #expect(SnippetHeights.value(for: kind, width: 610) == 120)
        #expect(SnippetHeights.value(for: kind, width: 300) == nil)
        #expect(SnippetHeights.value(for: .mathBlock("other \(UUID())"), width: 600) == nil)
    }

    @Test func revealEndsOnWordBoundariesAndReachesTheEnd() {
        let text = "Héllo wörld, this is a reply with émoji 👋🏽 and more words to show."
        var index = text.startIndex
        var backlog = text.count
        var steps = 0
        while index < text.endIndex {
            let next = SmoothMarkdown.step(text, from: index, backlog: backlog, base: 45, tick: 1.0 / 30)
            #expect(next > index)
            if next < text.endIndex { #expect(text[next].isWhitespace || text.distance(from: index, to: next) >= 2) }
            backlog -= text[index..<next].count
            index = next
            steps += 1
        }
        #expect(backlog == 0)
        #expect(steps > 1)
    }

    @Test func revealCatchesUpOnABacklog() {
        let text = String(repeating: "word ", count: 2_000)
        let next = SmoothMarkdown.step(text, from: text.startIndex, backlog: text.count, base: 45, tick: 1.0 / 30)
        // 10,000 characters behind: about 370 a tick, not the base 1 or 2.
        #expect(text.distance(from: text.startIndex, to: next) > 300)
    }
}
