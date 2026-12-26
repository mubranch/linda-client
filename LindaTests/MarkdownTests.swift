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

    /// "[Wikipedia](https://…) [1]" is the source twice: it shows once, as a pill, with no link words and no bare number.
    @Test func aCitedLinkShowsOnceAsAPill() {
        let text = "Confirmed by [Wikipedia](https://en.wikipedia.org/wiki/K2) [1] and [Britannica](https://www.britannica.com/place/K2) [4]."
        // The reply has source 4 only: its link gives way to the citation; the other becomes a pill of the page.
        let runs = Markdown.inline(text, known: [4]).runs.compactMap(\.link)
        #expect(runs.count == 2)
        #expect(runs.first.flatMap(CitationPill.page)?.url.absoluteString == "https://en.wikipedia.org/wiki/K2")
        #expect(runs.first.flatMap(CitationPill.page)?.name == "Wikipedia")
        #expect(runs.last?.absoluteString == "linda-cite:4")
        let shown = plain(text, known: [4])
        #expect(!shown.contains("[1]") && !shown.contains("Britannica") && !shown.contains("Wikipedia"))
        // While sources may still arrive, each is a pill of its page, so nothing is lost if they never do.
        #expect(Markdown.inline(text, known: nil).runs.compactMap(\.link).allSatisfy { CitationPill.page($0) != nil })
        // A link that is not cited stays a link.
        let free = Markdown.inline("See [the docs](https://example.com/docs) for more.", known: [1]).runs.compactMap(\.link)
        #expect(free.map(\.absoluteString) == ["https://example.com/docs"])
    }

    @Test func noSemicolonBetweenTwoPills() {
        let text = "Sources: [Wikipedia](https://en.wikipedia.org/wiki/K2) [1]; [Thomas Cook](https://www.thomascook.in/blog) [2]."
        #expect(!plain(text, known: [1]).contains(";"))
        #expect(!plain(text, known: nil).contains(";"))
        #expect(plain("Fast [1], [2] and cheap; done.", known: [1, 2]).contains("cheap; done"))
        // The closing line is only its pills: no "Sources:" and no full stop.
        let end = plain("K2 is second.\n\n" + text, known: [1])
        #expect(!end.contains("Sources") && !end.hasSuffix("."))
        #expect(Markdown.inline(text, known: [1]).runs.compactMap(\.link).count == 2)
        #expect(plain("Sources: see [1] for more.", known: [1]).contains("Sources"))
    }

    @Test func aSourcesSentenceOfPlainLinksIsPills() {
        let text = "Results can vary. Sources: [PUBG](https://www.protondb.com/app/578080), [Manor Lords](https://www.protondb.com/app/1363080), and [WARDOGS](https://www.protondb.com/app/9)."
        let links = Markdown.inline(text, known: nil).runs.compactMap(\.link)
        #expect(links.count == 3 && links.allSatisfy { $0.scheme == Markdown.sourceLinkScheme })
        #expect(links.compactMap { CitationPill.page($0)?.name } == ["PUBG", "Manor Lords", "WARDOGS"])
        #expect(CitationPill.page(links[0])?.url.absoluteString == "https://www.protondb.com/app/578080")
        let words = plain(text, known: nil)
        #expect(words.hasPrefix("Results can vary.") && !words.contains("Sources") && !words.contains(",") && !words.contains("and"))
        // A sentence that only mentions sources keeps its links.
        #expect(Markdown.inline("Sources vary: see [the docs](https://example.com/docs) for more.", known: nil).runs.compactMap(\.link).first?.scheme == "https")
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

/// How a reply's blocks are laid out: what belongs to a list item, the space between blocks, and the marks of a
/// reply that is still streaming.
struct ReplyLayoutTests {
    @Test func aParagraphIndentedUnderAnItemBelongsToIt() {
        let blocks = Markdown.blocks("1. **Install**\n\n   Run the installer.\n   Accept the defaults.\n\n2. Check\n   - nested\n\nAfter.")
        #expect(blocks == [
            .bullet("**Install**\n\nRun the installer.\nAccept the defaults.", ordered: "1."),
            .bullet("Check", ordered: "2."),
            .bullet("nested", ordered: nil, level: 1),
            .paragraph("After."),
        ])
        // A table or display math under an item stands on its own, and text at the margin is not the item's.
        #expect(Markdown.blocks("- item\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |").count == 2)
        #expect(Markdown.blocks("- item\n\nNot indented.") == [.bullet("item", ordered: nil), .paragraph("Not indented.")])
    }

    private func gap(_ markdown: String, _ index: Int, first: Bool = false) -> CGFloat {
        MarkdownText.spacing(before: index, in: Markdown.blocks(markdown), firstOfGroup: first, block: 12)
    }

    @Test func blocksThatBelongTogetherSitCloser() {
        #expect(gap("One.\n\nTwo.", 1) == 12)
        // A heading: more above it, less under it.
        #expect(gap("One.\n\n## Head\n\nTwo.", 1) == 24)
        #expect(gap("One.\n\n### Head\n\nTwo.", 1) == 20)
        #expect(gap("One.\n\n### Head\n\nTwo.", 2) == 6)
        #expect(gap("# Title\n## Sub", 1) == 8)
        // Items of one list; a list of another kind at the same level is a new list.
        #expect(gap("- a\n- b", 1) == 3)
        #expect(gap("1. a\n   more\n2. b", 1) == 8)
        #expect(gap("1. a\n   - b", 1) == 3)
        #expect(gap("1. a\n\n- [ ] b", 1) == 12)
        #expect(gap("- a\n\n1. b", 1) == 12)
        // A list under the line that introduces it.
        #expect(gap("**You need:**\n- a", 1) == 6)
        #expect(gap("Some text.\n\n- a", 1) == 12)
        // The first block of a text view, whose view is already a paragraph's space from the one above.
        #expect(gap("```\ncode\n```\n\n## Head", 1, first: true) == 12)
        #expect(gap("```\ncode\n```\n\nText.", 1, first: true) == 0)
        #expect(gap("Text.", 0, first: true) == 0)
    }

    @Test func aStreamingBlockShowsItsOpenMarksClosed() {
        let closed = Markdown.closingOpenMarks
        #expect(closed("The **tallest") == "The **tallest**")
        #expect(closed("The **tallest ") == "The **tallest**")
        #expect(closed("The **tallest*") == "The **tallest**")
        #expect(closed("The **") == "The ")
        #expect(closed("The *") == "The ")
        #expect(closed("An *open and **nested") == "An *open and **nested***")
        #expect(closed("Run `git sta") == "Run `git sta`")
        #expect(closed("See [the page](https://exa") == "See the page")
        #expect(closed("~~gone") == "~~gone~~")
        // Finished text, and asterisks that are not marks, stay as written.
        for text in ["Plain.", "**Bold** and *italic* and `code`.", "2 * 3 = 6", "`a * b` and **c**", "[a](b) done"] {
            #expect(closed(text) == text)
        }
    }

    @Test func headingsAreTheTextsSizeAndHeavier() {
        let look = Look().transient()
        // Everything in a chat is one size: a heading differs by weight alone.
        #expect((1...4).allSatisfy { look.headingSize($0) == look.bodySize })
        #expect(look.replyHeadingWeight > look.replyStrongWeight)
        // Bold is two steps over the text: Regular over ExtraLight on a dark page.
        look.replyFont = .legible
        look.lightReplies = true
        #expect(look.replyWeight == 200 && look.replyStrongWeight == 400)
        look.lightReplies = false
        #expect(look.replyWeight == 300 && look.replyStrongWeight == 500 && look.replyHeadingWeight == 600)
    }

    @Test func onlyColumnsOfFiguresAreRightAligned() {
        let table = MarkdownTable(header: ["Option", "Cost", "Life", "Share"], alignments: [.leading, .trailing, .trailing, .center],
                                  rows: [["Gas furnace", "About $3,000–$6,000 installed", "15 years", "40%"],
                                         ["Heat pump", "$8,000", "–", "60%"]])
        #expect(table.alignment(of: 0) == .leading)
        #expect(table.alignment(of: 1) == .leading)     // phrases, though marked right-aligned
        #expect(table.alignment(of: 2) == .trailing)
        #expect(table.alignment(of: 3) == .center)
    }

    @Test func aSourceChipIsSmallerAndPunctuationClosesUpToIt() {
        #expect(CitationPill.labelSize(in: 15) == 13)
        #expect(CitationPill.closingUp(" .") == "." && CitationPill.closingUp(" ; check") == "; check")
        #expect(CitationPill.closingUp(" and more") == " and more" && CitationPill.closingUp(".") == ".")
    }

    @Test func aRangeOfFiguresStaysOnOneLine() {
        let kept = Markdown.keepingRangesTogether
        #expect(kept("About $3,000–$6,000 installed") == "About $3,000\u{2060}–\u{2060}$6,000 installed")
        #expect(kept("10-15 years") == "10\u{2060}-\u{2060}15 years")
        for text in ["a well-known fact", "Plain – with a dash", "x-1"] { #expect(kept(text) == text) }
        #expect(RichTextBuilder.copied(kept("10-15") + "\u{2028}next\u{00A0}one") == "10-15\nnext one")
    }

    @Test func aTableOrCodeSitsCloseUnderItsHeading() {
        let blocks = Markdown.blocks("Text.\n\n## Cost\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n## Code\n\n```\nx\n```\n\nText.\n\n```\ny\n```")
        let space = { MarkdownText.spacing(beforeView: $0, in: blocks, block: 12) }
        #expect(space(2) == 8 && space(4) == 8 && space(6) == 12)
    }

    @Test func aColumnKeepsItsLongestWordWhole() {
        // Without word widths the first column is squeezed to the minimum; with them it keeps its word.
        let ideal: [CGFloat] = [190, 420, 430, 400, 90]
        #expect(TableLayout.widths(ideal: ideal, available: 624, minColumn: 64)[0] < 90)
        let widths = TableLayout.widths(ideal: ideal, available: 624, minColumn: 64, wordWidths: [101, 130, 110, 140, 80])
        #expect(widths[0] >= 101 && widths[4] == 90 && widths.reduce(0, +) <= 624)
    }
}
