import Foundation
import Testing
@testable import Linda

/// Editing a deck on its rendered slides: where each element came from in the Markdown, rewriting only that
/// text, the front matter and slide comments the look panel writes, and adding, copying, removing and moving
/// slides.
struct SlideEditingTests {
    static let deck = """
    ---
    title: Plan
    theme: midnight
    ---

    # Launch plan
    Where we're **going**

    ---

    <!-- layout: content; accent: #FF0000 -->
    ## Highlights

    A paragraph that runs
    over two lines.

    ### Sub heading

    - First *item*
    - Second item
      continued here
      - Nested
    1. One
    2. Two

    | Name | Value |
    |------|------:|
    | a \\| b | 1 |
    | c | 2 |

    > Stay hungry.
    > Stay foolish.
    > — Steve Jobs

    ![A chart](https://example.com/chart.png)

    <!-- notes: Say hello. -->

    ---

    <!-- layout: cards -->
    ## Cards

    - **Fast**: loads in a second
    - **Calm** — no noise
    - Plain card

    ---

    <!-- layout: big-number -->
    ## Growth

    ### 42%

    Year over year

    Notes: first line
    second line
    """

    private func parsed(_ markdown: String = deck) -> (String, SlideDeck) {
        let text = SlideDeckParser.normalized(markdown)
        return (text, SlideDeck.parse(text))
    }

    private func source(_ element: SlideElement, slide: Int, _ markdown: String = deck) -> String? {
        let (text, deck) = parsed(markdown)
        return SlideMarkdownEdit.range(of: element, in: deck.slides[slide], markdown: text).flatMap { SlideMarkdownEdit.text(text, $0) }
    }

    private func replacing(_ element: SlideElement, slide: Int, with value: String, in markdown: String = deck) -> String? {
        let (text, deck) = parsed(markdown)
        return SlideMarkdownEdit.replacing(element, in: deck.slides[slide], of: text, with: value)
    }

    // MARK: Sources

    @Test func sourceRangesCoverEveryElement() throws {
        #expect(source(.title, slide: 0) == "Launch plan")
        #expect(source(.text(0), slide: 0) == "Where we're **going**")
        #expect(source(.title, slide: 1) == "Highlights")
        #expect(source(.text(0), slide: 1) == "A paragraph that runs\nover two lines.")
        #expect(source(.text(1), slide: 1) == "Sub heading")
        #expect(source(.item(2, 0), slide: 1) == "First *item*")
        #expect(source(.item(2, 1), slide: 1) == "Second item\n  continued here")
        #expect(source(.item(2, 2), slide: 1) == "Nested")
        #expect(source(.item(2, 3), slide: 1) == "One")
        #expect(source(.cell(3, row: 0, column: 0), slide: 1) == "Name")
        #expect(source(.cell(3, row: 0, column: 1), slide: 1) == "Value")
        #expect(source(.cell(3, row: 1, column: 0), slide: 1) == "a \\| b")
        #expect(source(.cell(3, row: 2, column: 1), slide: 1) == "2")
        #expect(source(.text(4), slide: 1) == "Stay hungry.\n> Stay foolish.")
        #expect(source(.attribution(4), slide: 1) == "Steve Jobs")
        #expect(source(.imageAlt(5), slide: 1) == "A chart")
        #expect(source(.imageURL(5), slide: 1) == "https://example.com/chart.png")
        #expect(source(.notes, slide: 1) == "Say hello.")
        #expect(source(.itemLead(0, 0), slide: 2) == "Fast")
        #expect(source(.itemRest(0, 0), slide: 2) == "loads in a second")
        #expect(source(.itemLead(0, 1), slide: 2) == "Calm")
        #expect(source(.itemRest(0, 1), slide: 2) == "no noise")
        #expect(source(.itemLead(0, 2), slide: 2) == nil)
        #expect(source(.itemRest(0, 2), slide: 2) == "Plain card")
        #expect(source(.text(0), slide: 3) == "42%")
        #expect(source(.text(1), slide: 3) == "Year over year")
        #expect(source(.notes, slide: 3) == "first line\nsecond line")
    }

    @Test func slideRangesAndCommentsAreFound() throws {
        let (text, deck) = parsed()
        #expect(SlideMarkdownEdit.text(text, deck.slides[0].source.range) == "# Launch plan\nWhere we're **going**")
        let comment = try #require(deck.slides[1].source.comments.first)
        #expect(SlideMarkdownEdit.text(text, comment.whole) == "<!-- layout: content; accent: #FF0000 -->")
        #expect(SlideMarkdownEdit.text(text, comment.content) == " layout: content; accent: #FF0000 ")
        #expect(deck.slides[1].source.notes.first?.isComment == true)
    }

    @Test func textShownForEditingIsTheParsedText() throws {
        let (text, deck) = parsed()
        let slide = deck.slides[1]
        #expect(SlideMarkdownEdit.text(of: .item(2, 1), in: slide, markdown: text) == "Second item continued here")
        #expect(SlideMarkdownEdit.text(of: .cell(3, row: 1, column: 0), in: slide, markdown: text) == "a | b")
        #expect(SlideMarkdownEdit.text(of: .text(4), in: slide, markdown: text) == "Stay hungry. Stay foolish.")
        #expect(SlideMarkdownEdit.text(of: .itemLead(0, 0), in: deck.slides[2], markdown: text) == "Fast")
    }

    @Test func layoutPartsCarryTheirElements() {
        let (_, deck) = parsed()
        let cards = deck.slides[2].cardParts.items
        #expect(cards.map(\.titleElement) == [.itemLead(0, 0), .itemLead(0, 1), nil])
        #expect(cards[0].parts.first?.textElement == .itemRest(0, 0))
        let big = deck.slides[3].bigNumberParts
        #expect(big.value == "42%" && big.valueElement == .text(0))
        #expect(big.caption.map(\.element) == [.text(1)])
        let timeline = SlideDeck.parse("<!-- layout: timeline -->\n## Steps\n\n- **2024**: Start\n- **2025**: Grow").slides[0].timelineParts
        #expect(timeline.steps.map(\.labelElement) == [.itemLead(0, 0), .itemLead(0, 1)])
        #expect(timeline.steps.map(\.textElement) == [.itemRest(0, 0), .itemRest(0, 1)])
        let split = SlideDeck.parse("<!-- layout: two-column -->\n## T\n\n- a\n- b\n- c\n- d").slides[0].columnParts
        #expect(split.right.first?.firstItem == 2)
    }

    // MARK: Text edits

    @Test func editingEachElementRewritesOnlyItsText() throws {
        let cases: [(SlideElement, Int, String, String, String)] = [
            (.title, 0, "Liftoff", "# Launch plan", "# Liftoff"),
            (.text(0), 0, "Where *next*", "Where we're **going**", "Where *next*"),
            (.text(1), 1, "New sub", "### Sub heading", "### New sub"),
            (.item(2, 0), 1, "Changed", "- First *item*", "- Changed"),
            (.item(2, 1), 1, "Short", "- Second item\n  continued here", "- Short"),
            (.item(2, 3), 1, "Uno", "1. One", "1. Uno"),
            (.cell(3, row: 1, column: 0), 1, "x | y", "| a \\| b |", "| x \\| y |"),
            (.cell(3, row: 0, column: 1), 1, "Amount", "| Value |", "| Amount |"),
            (.attribution(4), 1, "Jobs", "> — Steve Jobs", "> — Jobs"),
            (.imageAlt(5), 1, "Chart", "![A chart]", "![Chart]"),
            (.imageURL(5), 1, "https://example.com/b.png", "(https://example.com/chart.png)", "(https://example.com/b.png)"),
            (.itemLead(0, 0), 2, "Quick", "- **Fast**: loads", "- **Quick**: loads"),
            (.itemRest(0, 1), 2, "quiet", "- **Calm** — no noise", "- **Calm** — quiet"),
            (.itemRest(0, 2), 2, "Simple card", "- Plain card", "- Simple card"),
            (.text(0), 3, "50%", "### 42%", "### 50%"),
        ]
        for (element, slide, value, before, after) in cases {
            let edited = try #require(replacing(element, slide: slide, with: value), "\(element)")
            let expected = SlideDeckParser.normalized(Self.deck).replacingOccurrences(of: before, with: after)
            #expect(edited == expected, "\(element)")
            // And it reads back as the new text.
            let (text, deck) = parsed(edited)
            #expect(SlideMarkdownEdit.text(of: element, in: deck.slides[slide], markdown: text) == value, "\(element)")
        }
    }

    @Test func multilineTextKeepsItsMarkdown() throws {
        let quote = try #require(replacing(.text(4), slide: 1, with: "One.\nTwo."))
        #expect(quote.contains("> One.\n>\n> Two.\n> — Steve Jobs"))
        #expect(SlideDeck.parse(quote).slides[1].blocks[4] == .quote("One.\nTwo.", attribution: "Steve Jobs"))
        let title = try #require(replacing(.title, slide: 0, with: "Two\nlines"))
        #expect(title.contains("# Two lines\n"))
        let paragraph = try #require(replacing(.text(0), slide: 1, with: "Just one line"))
        #expect(paragraph.contains("\n\nJust one line\n\n### Sub heading"))
    }

    @Test func unchangedTextLeavesTheMarkdownAlone() throws {
        let normalized = SlideDeckParser.normalized(Self.deck)
        #expect(replacing(.item(2, 1), slide: 1, with: "Second item continued here") == normalized)
        #expect(replacing(.text(9), slide: 1, with: "x") == nil)
    }

    @Test func notesAreAddedChangedAndRemoved() throws {
        let changed = try #require(replacing(.notes, slide: 1, with: "Say goodbye --> now"))
        #expect(changed.contains("<!-- notes: Say goodbye -> now -->"))
        let removed = try #require(replacing(.notes, slide: 1, with: ""))
        #expect(!removed.contains("notes:"))
        #expect(SlideDeck.parse(removed).slides[1].notes.isEmpty)
        let added = try #require(replacing(.notes, slide: 0, with: "Welcome everyone"))
        #expect(SlideDeck.parse(added).slides[0].notes == "Welcome everyone")
        let lines = try #require(replacing(.notes, slide: 3, with: "One\nTwo"))
        #expect(lines.hasSuffix("Notes: One\nTwo"))
    }

    // MARK: List items

    @Test func itemsAreAddedAfterAndRemoved() throws {
        let (text, deck) = parsed()
        let (added, index) = try #require(SlideMarkdownEdit.insertingItem(after: (2, 0), in: deck.slides[1], of: text))
        #expect(index == 1)
        #expect(added.contains("- First *item*\n- \n- Second item"))
        let items: [SlideListItem] = {
            if case .list(let items) = SlideDeck.parse(added).slides[1].blocks[2] { return items }
            return []
        }()
        #expect(items[1].text.isEmpty && items.count == 6)
        let numbered = try #require(SlideMarkdownEdit.insertingItem(after: (2, 4), in: deck.slides[1], of: text))
        #expect(numbered.0.contains("2. Two\n3. "))
        let removed = try #require(SlideMarkdownEdit.removingItem((2, 0), in: deck.slides[1], of: text))
        #expect(removed.contains("### Sub heading\n\n- Second item"))
    }

    // MARK: Slides

    @Test func slidesAreAddedDuplicatedRemovedAndMoved() {
        let (text, deck) = parsed()
        let added = SlideDeck.parse(SlideMarkdownEdit.insertingSlide(after: 0, in: deck, of: text))
        #expect(added.slides.count == 5 && added.slides[1].title == "New slide" && added.slides[2].title == "Highlights")
        let atEnd = SlideDeck.parse(SlideMarkdownEdit.insertingSlide(after: 3, in: deck, of: text))
        #expect(atEnd.slides.last?.title == "New slide")
        let copied = SlideDeck.parse(SlideMarkdownEdit.duplicatingSlide(2, in: deck, of: text))
        #expect(copied.slides.map(\.title) == ["Launch plan", "Highlights", "Cards", "Cards", "Growth"])
        #expect(copied.slides[3].layout == .cards)
        let removedFirst = SlideMarkdownEdit.removingSlide(0, in: deck, of: text)
        #expect(SlideDeck.parse(removedFirst).slides.map(\.title) == ["Highlights", "Cards", "Growth"])
        #expect(SlideDeck.parse(removedFirst).theme.preset == .midnight)
        let removedMiddle = SlideDeck.parse(SlideMarkdownEdit.removingSlide(2, in: deck, of: text))
        #expect(removedMiddle.slides.map(\.title) == ["Launch plan", "Highlights", "Growth"])
        let moved = SlideDeck.parse(SlideMarkdownEdit.movingSlide(3, by: -1, in: deck, of: text))
        #expect(moved.slides.map(\.title) == ["Launch plan", "Highlights", "Growth", "Cards"])
        #expect(moved.slides[2].layout == .bigNumber && moved.slides[3].layout == .cards)
        let down = SlideDeck.parse(SlideMarkdownEdit.movingSlide(0, by: 1, in: deck, of: text))
        #expect(down.slides.map(\.title) == ["Highlights", "Launch plan", "Cards", "Growth"])
        #expect(SlideMarkdownEdit.movingSlide(0, by: -1, in: deck, of: text) == text)
        let one = parsed("# Only")
        #expect(SlideMarkdownEdit.removingSlide(0, in: one.1, of: one.0) == one.0)
    }

    // MARK: Look

    @Test func directivesAreSetUpdatedAndRemoved() throws {
        let (text, deck) = parsed()
        let slide = deck.slides[1]
        let accent = SlideMarkdownEdit.settingDirective(.accent, to: "#00FF00", in: slide, of: text)
        #expect(accent.contains("<!-- layout: content; accent: #00FF00 -->"))
        let noAccent = SlideMarkdownEdit.settingDirective(.accent, to: nil, in: slide, of: text)
        #expect(noAccent.contains("<!-- layout: content -->"))
        let inverted = SlideMarkdownEdit.settingDirective(.invert, to: "true", in: slide, of: text)
        #expect(inverted.contains("<!-- layout: content; accent: #FF0000; class: invert -->"))
        #expect(SlideDeck.parse(inverted).slides[1].style.invert)
        let invertedSlide = SlideDeck.parse(inverted).slides[1]
        let back = SlideMarkdownEdit.settingDirective(.invert, to: nil, in: invertedSlide, of: SlideDeckParser.normalized(inverted))
        #expect(back == text)
        // A slide with no comment gets one at its top; removing its only key removes the comment.
        let first = deck.slides[0]
        let background = SlideMarkdownEdit.settingDirective(.background, to: "linear-gradient(#000000, #FFFFFF, 90deg)", in: first, of: text)
        #expect(background.contains("---\n\n<!-- background: linear-gradient(#000000, #FFFFFF, 90deg) -->\n# Launch plan"))
        let parsedBackground = SlideDeck.parse(background).slides[0].style.background
        #expect(parsedBackground == .gradient([.black, .white], angle: 90))
        let cleared = SlideMarkdownEdit.settingDirective(.background, to: nil, in: SlideDeck.parse(background).slides[0], of: background)
        #expect(cleared == text)
        // Aliases and class words are replaced too.
        let marp = "<!-- _class: invert lead; bg: #111 -->\n# T"
        let marpSlide = SlideDeck.parse(marp).slides[0]
        #expect(SlideMarkdownEdit.settingDirective(.invert, to: nil, in: marpSlide, of: marp).hasPrefix("<!-- class: lead; bg: #111 -->"))
        #expect(SlideMarkdownEdit.settingDirective(.background, to: "#222222", in: marpSlide, of: marp).hasPrefix("<!-- _class: invert lead; background: #222222 -->"))
        #expect(SlideMarkdownEdit.settingDirective(.layout, to: "timeline", in: marpSlide, of: marp).hasPrefix("<!-- _class: invert lead; bg: #111; layout: timeline -->"))
    }

    @Test func frontMatterKeysAreSetUpdatedAndRemoved() throws {
        let text = SlideDeckParser.normalized(Self.deck)
        let ocean = SlideMarkdownEdit.settingFrontMatter(.theme, to: "ocean", of: text)
        #expect(ocean.hasPrefix("---\ntitle: Plan\ntheme: ocean\n---\n"))
        let accent = SlideMarkdownEdit.settingFrontMatter(.accent, to: "#F59E0B", of: ocean)
        #expect(accent.hasPrefix("---\ntitle: Plan\ntheme: ocean\naccent: \"#F59E0B\"\n---\n"))
        #expect(SlideDeck.parse(accent).theme.accent == SlideColor(hex: 0xF59E0B))
        let font = SlideMarkdownEdit.settingFrontMatter(.font, to: "georgia", of: accent)
        #expect(SlideDeck.parse(font).theme.headingFont == .georgia)
        let removed = SlideMarkdownEdit.settingFrontMatter(.accent, to: nil, of: accent)
        #expect(removed == ocean)
        // An alias is replaced, not duplicated.
        let alias = "---\npreset: paper\n---\n\n# T"
        #expect(SlideMarkdownEdit.settingFrontMatter(.theme, to: "mono", of: alias) == "---\ntheme: mono\n---\n\n# T")
        // Front matter is added, and removed with its last key.
        let bare = "# Just a slide"
        let added = SlideMarkdownEdit.settingFrontMatter(.density, to: "airy", of: bare)
        #expect(added == "---\ndensity: airy\n---\n\n# Just a slide")
        #expect(SlideDeck.parse(added).theme.density == .airy)
        #expect(SlideMarkdownEdit.settingFrontMatter(.density, to: nil, of: added) == bare)
        #expect(SlideMarkdownEdit.settingFrontMatter(.density, to: nil, of: bare) == bare)
        let gradient = SlideMarkdownEdit.settingFrontMatter(.background, to: "linear-gradient(#0B1020, #312E81, 135deg)", of: bare)
        #expect(SlideDeck.parse(gradient).theme.background == .gradient([SlideColor(hex: 0x0B1020), SlideColor(hex: 0x312E81)], angle: 135))
    }

    @Test func backgroundValuesParseBack() {
        let values: [SlideBackground] = [.color(SlideColor(hex: 0x123456)),
                                         .gradient([SlideColor(hex: 0x111111), SlideColor(hex: 0xEEEEEE)], angle: 45),
                                         .image(URL(string: "https://example.com/a.jpg")!)]
        for value in values {
            #expect(SlideBackground(SlideMarkdownEdit.value(of: value)) == value)
        }
    }

    // MARK: Readable accents

    @Test func anUnreadableAccentKeepsItsHue() {
        // Amber on an inverted midnight slide (a light background) is too faint; it darkens, staying amber.
        let spec = SlideThemeSpec(fields: ["theme": "midnight"])
        let amber = SlideColor(hex: 0xF59E0B)
        let resolved = SlideResolvedTheme.resolve(spec, style: SlideStyle(invert: true, accent: amber), dark: false)
        let accent = resolved.palette.accent
        #expect(accent.contrast(with: resolved.palette.background) >= SlideResolvedTheme.accentContrast)
        #expect(abs(accent.hsl.hue - amber.hsl.hue) < 0.03)
        #expect(accent.hsl.saturation > 0.5)
        // Light enough already: left alone.
        let readable = SlideResolvedTheme.resolve(spec, style: SlideStyle(accent: amber), dark: false)
        #expect(readable.palette.accent == amber)
    }

    @Test func hslRoundTrips() {
        for hex: UInt32 in [0xF59E0B, 0x7AA2FF, 0x12291F, 0xFFFFFF, 0x000000, 0x808080, 0xD6409F] {
            let color = SlideColor(hex: hex)
            let (h, s, l) = color.hsl
            #expect(SlideColor(hue: h, saturation: s, lightness: l).hex == color.hex)
        }
    }

    // MARK: Malformed input

    @Test func editsOnHalfWrittenDecksDontCrash() {
        let text = SlideDeckParser.normalized(Self.deck)
        let elements: [SlideElement] = [.title, .notes] + (0..<8).flatMap { b in
            [.text(b), .attribution(b), .imageAlt(b), .imageURL(b), .cell(b, row: 1, column: 0)]
                + (0..<4).flatMap { [SlideElement.item(b, $0), .itemLead(b, $0), .itemRest(b, $0)] }
        }
        // Every prefix of the deck, as it streams in, and a few odd inputs.
        var inputs = stride(from: 0, to: text.count, by: 7).map { String(text.prefix($0)) }
        inputs += ["---", "---\ntheme: x", "<!-- layout: cards", "| a |\n|-", "> — ", "- ", "1. ", "![](", "# ", "Notes:", "é—🙂 | x"]
        for input in inputs {
            let deck = SlideDeck.parse(input)
            for slide in deck.slides {
                for element in elements {
                    if let edited = SlideMarkdownEdit.replacing(element, in: slide, of: input, with: "X") {
                        _ = SlideDeck.parse(edited)
                    }
                }
                _ = SlideMarkdownEdit.settingDirective(.accent, to: "#000000", in: slide, of: input)
                _ = SlideMarkdownEdit.settingDirective(.layout, to: nil, in: slide, of: input)
                _ = SlideMarkdownEdit.insertingItem(after: (0, 0), in: slide, of: input)
            }
            _ = SlideMarkdownEdit.settingFrontMatter(.accent, to: "#000000", of: input)
            _ = SlideMarkdownEdit.settingFrontMatter(.theme, to: nil, of: input)
            for index in deck.slides.indices {
                _ = SlideMarkdownEdit.removingSlide(index, in: deck, of: input)
                _ = SlideMarkdownEdit.movingSlide(index, by: 1, in: deck, of: input)
                _ = SlideMarkdownEdit.duplicatingSlide(index, in: deck, of: input)
            }
        }
    }

    @Test func multibyteTextKeepsItsRanges() throws {
        let markdown = "# Café — 🙂\n\n- naïve **bold**\n- 日本"
        let edited = try #require(replacing(.item(0, 1), slide: 0, with: "中国", in: markdown))
        #expect(edited == "# Café — 🙂\n\n- naïve **bold**\n- 中国")
        #expect(replacing(.title, slide: 0, with: "Tea", in: markdown) == "# Tea\n\n- naïve **bold**\n- 日本")
    }

    @Test func windowsLineEndingsAreEditable() throws {
        let markdown = "# One\r\n\r\n- a\r\n- b"
        let text = SlideDeckParser.normalized(markdown)
        let deck = SlideDeck.parse(text)
        #expect(SlideMarkdownEdit.replacing(.item(0, 1), in: deck.slides[0], of: text, with: "c") == "# One\n\n- a\n- c")
    }
}
