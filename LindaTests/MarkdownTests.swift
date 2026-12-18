import Foundation
import Testing
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import Linda

/// Citations become links only for sources the reply has, and never inside code.
struct CitationLinkTests {
    private func plain(_ text: String, known: Set<Int>?) -> String {
        String(Markdown.inline(text, known: known).characters)
    }

    private func citationLinks(_ text: String, known: Set<Int>?) -> [URL] {
        Markdown.inline(text, known: known).runs.compactMap(\.link).filter { $0.scheme == Markdown.citationScheme }
    }

    @Test func bracketedNumbersStayWithoutSources() {
        let text = "Then set arr[0] to the pivot and compare with arr[1]. See step [2], in [2023]."
        #expect(plain(text, known: []) == text)
        #expect(citationLinks(text, known: []).isEmpty)
    }

    @Test func knownSourcesAreLinked() {
        #expect(citationLinks("Fast [1] and cheap [2].", known: [1]).count == 1)
        #expect(Markdown.linkCitations("a [2]", known: [1]) == "a [2]")
        #expect(Markdown.linkCitations("a [1]", known: [1]).contains("linda-cite:1"))
    }

    @Test func runsAndRangesMergeIntoOneMarker() {
        #expect(Markdown.linkCitations("x [1#52][1#72]", known: [1]) == "x [\u{200A}1](linda-cite:1%2352%2C%201%2372)")
        #expect(Markdown.linkCitations("x [3], [38]", known: [3, 38]) == "x [\u{200A}3,38](linda-cite:3%2C%2038)")
        #expect(Markdown.linkCitations("x [1#3] – [1#5]", known: [1]) == "x [\u{200A}1](linda-cite:1%233%2C%201%235)")
        // A run none of whose sources exist is left exactly as written.
        #expect(Markdown.linkCitations("matrix[0][1] and [3], [4]", known: []) == "matrix[0][1] and [3], [4]")
    }

    @Test func codeIsLeftAlone() {
        let text = "Use `matrix[0][1]` to read the cell [1]."
        let linked = Markdown.linkCitations(text, known: [0, 1])
        #expect(linked.hasPrefix("Use `matrix[0][1]` to read"))
        #expect(plain("`matrix[0][1]`", known: nil) == "matrix[0][1]")
    }

    @Test func streamingLinksEveryCitation() {
        // While a reply streams, sources may still arrive: every marker is linked (and hidden until it can open).
        #expect(citationLinks("Claim [1] and [2].", known: nil).count == 2)
    }
}

struct DisplayMathTests {
    @Test func oneLineBlockWithTextAfterIt() {
        let blocks = Markdown.blocks("$$E = mc^2$$ (Einstein)\n\nNext paragraph.")
        #expect(blocks == [.math("E = mc^2"), .paragraph("(Einstein)"), .paragraph("Next paragraph.")])
        #expect(Markdown.blocks("$$a^2+b^2=c^2$$.") == [.math("a^2+b^2=c^2"), .paragraph(".")])
        #expect(Markdown.blocks("$$x$$") == [.math("x")])
    }

    @Test func multiLineBlock() {
        #expect(Markdown.blocks("$$\na = b\n$$\nAfter") == [.math("a = b"), .paragraph("After")])
        #expect(Markdown.blocks("\\[\na = b\n\\]") == [.math("a = b")])
    }

    @Test func unclosedBlockStopsAtABlankLine() {
        let blocks = Markdown.blocks("$$\na = b\n\nThe rest of the reply.\n\nMore.")
        #expect(blocks == [.math("a = b"), .paragraph("The rest of the reply."), .paragraph("More.")])
        // Still being written: everything so far is the equation.
        #expect(Markdown.blocks("$$\na = b\n+ c") == [.math("a = b\n+ c")])
    }
}

struct InlineHighlightTests {
    private func highlighted(_ text: String) -> [String] {
        let value = Markdown.inline(text)
        return value.runs.filter { $0[Markdown.Highlight.self] == true }.map { String(value[$0.range].characters) }
    }

    @Test func comparisonsInProseStay() {
        let text = "Check that x == 1 and y == 2 before the loop."
        #expect(String(Markdown.inline(text).characters) == text)
        #expect(highlighted(text).isEmpty)
        #expect(highlighted("a ==b\nc== d").isEmpty)
    }

    @Test func markedTextIsHighlighted() {
        #expect(highlighted("This is ==important== text.") == ["important"])
        #expect(String(Markdown.inline("This is ==important== text.").characters) == "This is important text.")
        #expect(highlighted("`a == b` and ==c==") == ["c"])
    }
}

struct AngleBracketTests {
    /// The review suspected `AttributedString(markdown:)` drops inline HTML; it keeps it as text.
    @Test func angleBracketTextIsKept() {
        #expect(String(Markdown.inline("Return a List<String> or Optional<Int>").characters) == "Return a List<String> or Optional<Int>")
        #expect(String(Markdown.inline("Fast<br>Cheap").characters) == "Fast<br>Cheap")
    }
}

@MainActor
struct SelectableTextTests {
    @Test func onlyWebMailAndCitationLinksOpen() {
        for link in ["https://example.com", "http://example.com/a", "mailto:a@b.c", "linda-cite:1", "HTTPS://EXAMPLE.COM"] {
            #expect(SelectableText.opens(URL(string: link)!), "\(link)")
        }
        for link in ["file:///Applications/Utilities/Terminal.app", "smb://host/share", "x-apple.systempreferences:", "javascript:alert(1)", "relative/path"] {
            #expect(!SelectableText.opens(URL(string: link)!), "\(link)")
        }
    }

    @Test func storageUpdatesOnlyTheTail() {
        #if os(macOS)
        let font = NSFont.systemFont(ofSize: 13)
        #else
        let font = UIFont.systemFont(ofSize: 13)
        #endif
        func text(_ string: String) -> NSMutableAttributedString { NSMutableAttributedString(string: string, attributes: [.font: font]) }
        let storage = NSTextStorage(attributedString: text("Hello wor"))
        #expect(SelectableText.update(storage, to: text("Hello world")))
        #expect(storage.isEqual(to: text("Hello world")))
        #expect(!SelectableText.update(storage, to: text("Hello world")))

        // Same characters, new attributes in the middle.
        let styled = text("Hello world")
        styled.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 2, length: 2))
        #expect(SelectableText.firstDifference(storage, styled) == 2)
        SelectableText.update(storage, to: styled)
        #expect(storage.isEqual(to: styled))

        // Shorter, and an emoji (two UTF-16 units, and a fallback font the storage picks itself).
        let shorter = text("He😀")
        SelectableText.update(storage, from: styled, to: shorter)
        #expect(storage.string == "He😀")
        #expect(!SelectableText.update(storage, from: shorter, to: text("He😀")))
        SelectableText.update(storage, from: shorter, to: text("He😀!"))
        #expect(storage.string == "He😀!")
        SelectableText.update(storage, to: text(""))
        #expect(storage.length == 0)
    }
}

@MainActor
struct HighlightRangeTests {
    @Test func highlightAtTheStartMatchesOnlyAtTheStart() {
        let mark = Highlight(text: "The model", before: "")
        #expect(HighlightStore.ranges(of: [mark], in: "The model works.").map(\.0) == [NSRange(location: 0, length: 9)])
        #expect(HighlightStore.ranges(of: [mark], in: "Then: The model works.").isEmpty)
    }

    @Test func shortContextMeansThatOffset() {
        let mark = Highlight(text: "model", before: "The ")
        #expect(HighlightStore.ranges(of: [mark], in: "The model").map(\.0.location) == [4])
        #expect(HighlightStore.ranges(of: [mark], in: "So The model").isEmpty)
    }

    @Test func fullContextMatchesAnywhere() {
        let before = String(repeating: "a", count: HighlightStore.contextLength)
        let mark = Highlight(text: "x", before: before)
        #expect(HighlightStore.ranges(of: [mark], in: ("bb" + before + "x") as NSString).map(\.0.location) == [26])
    }
}

/// Footnotes, nested quotes and code under a list item, as Open WebUI 0.14 renders them.
struct MarkdownBlockQuoteAndFootnoteTests {
    @Test func footnoteReferencesBecomeRaisedLabels() {
        let parsed = Markdown.inline("Text with a footnote[^1] and [^note].", known: [])
        #expect(String(parsed.characters) == "Text with a footnote1 and note.")
        #expect(parsed.runs.filter { $0[Markdown.Footnote.self] == true }.count == 2)
        // Not inside code.
        let code = Markdown.inline("`a[^1]`", known: [])
        #expect(String(code.characters) == "a[^1]")
    }

    @Test func nestedQuotesKeepTheirLevel() {
        let blocks = Markdown.blocks("> outer\n>> inner\n>\n> outer again")
        guard case .quote(let text)? = blocks.first, blocks.count == 1 else { Issue.record("one quote expected, got \(blocks)"); return }
        #expect(text == "outer\n> inner\n\nouter again")
        let inside = Markdown.blocks(text)
        #expect(inside.contains { if case .quote("inner") = $0 { true } else { false } })
    }

    @Test func codeUnderAListItemLosesTheItemsIndent() {
        let blocks = Markdown.blocks("1. Item\n\n   ```python\n   print(1)\n     indented\n   ```")
        #expect(blocks.contains(.code("print(1)\n  indented", language: "python")))
    }
}

struct MarkdownImageTests {
    @Test func anImageAloneOnItsLineIsAnImageBlock() {
        let blocks = Markdown.blocks("An image:\n\n![Logo](/static/favicon.png \"title\")\n![](https://example.com/a.png)\n\nAfter.")
        #expect(blocks.contains(.image(url: "/static/favicon.png", alt: "Logo")))
        #expect(blocks.contains(.image(url: "https://example.com/a.png", alt: "")))
        // An image inside a sentence stays text.
        #expect(!Markdown.blocks("See ![x](a.png) here").contains { if case .image = $0 { true } else { false } })
    }
}

/// Text with Windows line endings (CRLF) reads as the same Markdown as with \n.
struct CRLFMarkdownTests {
    @Test func crlfTextParsesLikeLF() {
        let lf = "# Title\n\n- one\n- two\n\n```\ncode\n```\n\nEnd."
        #expect(Markdown.blocks(lf.replacingOccurrences(of: "\n", with: "\r\n")) == Markdown.blocks(lf))
    }

    @Test func frontMatterGoesWithCRLF() {
        #expect(MarkdownFileView.body(of: "---\r\ntitle: A\r\n---\r\n# Page") == "# Page")
    }
}
