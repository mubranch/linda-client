import Foundation
import PDFKit
import Testing
@testable import Linda

/// Parsing slide decks written as Markdown, and exporting them as PDF and PowerPoint.
struct SlideDeckTests {
    static let sample = """
    ---
    title: "Quarterly Review"
    author: Linda
    ---

    # Quarterly Review
    Where we are and where we're going

    ---

    ## Highlights

    - Revenue up **18%** year over year
    - Two new markets
      - Portugal
      - Japan
    - Churn down to *2.1%*

    <!-- notes: Mention the Japan launch date. -->

    ---

    <!-- layout: two-column -->
    ## Before and after

    ### Before
    - Manual reports
    - Weekly syncs

    ### After
    - Live dashboards
    - Async updates

    ---

    ## Numbers

    | Region | Q1 | Q2 |
    |:-------|---:|---:|
    | EMEA   | 1.2 | 1.6 |
    | APAC   | 0.8 | 1.1 |

    ---

    ## The fix

    ```swift
    let deck = SlideDeck.parse(markdown)
    print(deck.slides.count)
    ```

    Notes: Walk through the code slowly.
    Then take questions.

    ---

    > Simplicity is the ultimate sophistication.
    > — Leonardo da Vinci

    ---

    # Thank you
    """

    @Test func splitsSlidesAndSkipsFrontMatter() {
        let deck = SlideDeck.parse(Self.sample)
        #expect(deck.slides.count == 7)
        #expect(deck.title == "Quarterly Review")
        #expect(deck.slides.map(\.id) == Array(0..<7))
        #expect(deck.slides[0].title == "Quarterly Review")
        #expect(deck.slides[0].layout == .title)
        #expect(deck.slides[0].subtitle == "Where we are and where we're going")
        #expect(deck.slides[6].layout == .section)
    }

    @Test func titlesListsAndNotes() {
        let slide = SlideDeck.parse(Self.sample).slides[1]
        #expect(slide.title == "Highlights")
        #expect(slide.layout == .content)
        #expect(slide.notes == "Mention the Japan launch date.")
        guard case .list(let items) = slide.blocks.first else { Issue.record("no list"); return }
        #expect(items.map(\.level) == [0, 0, 1, 1, 0])
        #expect(items[0].text == "Revenue up **18%** year over year")
        #expect(items.allSatisfy { $0.number == nil })
    }

    @Test func notesLineEndsTheBody() {
        let slide = SlideDeck.parse(Self.sample).slides[4]
        #expect(slide.notes == "Walk through the code slowly.\nThen take questions.")
        #expect(slide.blocks.count == 1)
        #expect(slide.blocks.first == .code(language: "swift", "let deck = SlideDeck.parse(markdown)\nprint(deck.slides.count)"))
    }

    @Test func tablesQuotesAndInferredLayouts() {
        let deck = SlideDeck.parse(Self.sample)
        guard case .table(let table) = deck.slides[3].blocks.first else { Issue.record("no table"); return }
        #expect(table.header == ["Region", "Q1", "Q2"])
        #expect(table.rows == [["EMEA", "1.2", "1.6"], ["APAC", "0.8", "1.1"]])
        #expect(table.alignments == [.leading, .trailing, .trailing])
        #expect(deck.slides[5].layout == .quote)
        #expect(deck.slides[5].blocks == [.quote("Simplicity is the ultimate sophistication.", attribution: "Leonardo da Vinci")])
    }

    @Test func twoColumnSplitsAtTheSecondList() {
        let slide = SlideDeck.parse(Self.sample).slides[2]
        #expect(slide.layout == .twoColumn)
        let columns = slide.columns
        #expect(columns.left.first == .heading(level: 3, "Before"))
        #expect(columns.right.first == .heading(level: 3, "After"))
        #expect(columns.left.count == 2 && columns.right.count == 2)
    }

    @Test func twoColumnSplitsAtTheMarker() {
        let slide = SlideDeck.parse("## Compare\n\nLeft text\n\n|||\n\nRight text").slides[0]
        #expect(slide.layout == .twoColumn)
        #expect(slide.columns.left == [.paragraph("Left text")])
        #expect(slide.columns.right == [.paragraph("Right text")])
    }

    @Test func layoutHintsAndUnknownHints() {
        let deck = SlideDeck.parse("""
        <!-- layout: section -->
        ## Part two
        ---
        <!-- layout: sparkles -->
        ## Plain
        - one
        - two
        ---
        <!-- layout: quote -->
        ## No quote here
        Just text, so the hint is ignored and it's a section-like slide.
        - and a list
        ---
        <!-- layout: image -->
        ![A chart](https://example.com/chart.png)
        """)
        #expect(deck.slides.map(\.layout) == [.section, .content, .content, .image])
        #expect(deck.slides[3].blocks == [.image(alt: "A chart", url: URL(string: "https://example.com/chart.png"))])
    }

    @Test func numberedListsCountUp() {
        let slide = SlideDeck.parse("## Steps\n1. One\n1. Two\n   - detail\n1. Three").slides[0]
        guard case .list(let items) = slide.blocks.first else { Issue.record("no list"); return }
        #expect(items.map(\.number) == [1, 2, nil, 3])
        #expect(items.map(\.level) == [0, 0, 1, 0])
    }

    @Test func separatorsInsideCodeFencesDontSplit() {
        let deck = SlideDeck.parse("## Code\n```yaml\na: 1\n---\nb: 2\n```\n---\n## Next")
        #expect(deck.slides.count == 2)
        #expect(deck.slides[0].blocks == [.code(language: "yaml", "a: 1\n---\nb: 2")])
    }

    @Test func partialInputStillParses() {
        // An unclosed fence: the code so far.
        let fence = SlideDeck.parse("## Code\n```python\nprint(1)\nprint(")
        #expect(fence.slides[0].blocks == [.code(language: "python", "print(1)\nprint(")])
        // A half-written table: the header and a separator still being typed.
        let table = SlideDeck.parse("## T\n| A | B |\n|--")
        guard case .table(let t) = table.slides[0].blocks.first else { Issue.record("no table"); return }
        #expect(t.header == ["A", "B"])
        #expect(t.rows.isEmpty)
        // A row with fewer cells than the header is padded.
        let ragged = SlideDeck.parse("## T\n| A | B | C |\n|---|---|---|\n| 1 |")
        guard case .table(let r) = ragged.slides[0].blocks.first else { Issue.record("no table"); return }
        #expect(r.rows == [["1", "", ""]])
        // A trailing separator doesn't make an empty slide; an unclosed comment doesn't show.
        #expect(SlideDeck.parse("# A\n---\n").slides.count == 1)
        #expect(SlideDeck.parse("# A\n---\n<!-- notes: still typing").slides.count == 1)
        // Front matter still streaming in shows nothing yet.
        #expect(SlideDeck.parse("---\ntitle: Dra").slides.isEmpty)
        // Every prefix of the sample parses.
        let sample = Self.sample
        var index = sample.startIndex
        while index < sample.endIndex {
            _ = SlideDeck.parse(String(sample[..<index]))
            index = sample.index(index, offsetBy: 7, limitedBy: sample.endIndex) ?? sample.endIndex
        }
    }

    @Test func leadingSeparatorIsNotFrontMatter() {
        let deck = SlideDeck.parse("---\n# First\n---\n# Second")
        #expect(deck.slides.map(\.title) == ["First", "Second"])
    }

    @Test func slidesWithoutTitles() {
        let deck = SlideDeck.parse("Just a paragraph of text.\n\n- and\n- a list")
        #expect(deck.slides.count == 1)
        #expect(deck.slides[0].title == nil)
        #expect(deck.slides[0].layout == .content)
    }

    @Test func parsesFiftySlidesQuickly() {
        let body = Self.sample.components(separatedBy: "author: Linda\n---\n")[1]
        let deck = String(repeating: body + "\n---\n", count: 7)
        let start = Date()
        for _ in 0..<20 { _ = SlideDeck.parse(deck) }
        let each = Date().timeIntervalSince(start) / 20
        #expect(SlideDeck.parse(deck).slides.count == 49)
        #expect(each < 0.02, "parsing 49 slides took \(each * 1000) ms")
    }

    @Test func inlineRuns() {
        let runs = SlideInline.runs("Plain **bold** *it* `code`")
        #expect(runs.contains { $0.text == "bold" && $0.bold })
        #expect(runs.contains { $0.text == "it" && $0.italic })
        #expect(runs.contains { $0.text == "code" && $0.code })
        #expect(SlideInline.plain("**a** b") == "a b")
    }
}


// MARK: Themes, directives and layouts

/// Deck themes in front matter, per-slide directives and the layouts they pick.
extension SlideDeckTests {
    @Test func frontMatterThemeAndOverrides() {
        let deck = SlideDeck.parse("""
        ---
        title: Q3 Review
        theme: midnight            # a named preset
        accent: "#F59E0B"
        accent2: '#22C55E'
        background: #0B1020
        text: rgb(240, 240, 240)
        muted: "#9AA"
        surface: "#151B30"
        font: serif
        body-font: Avenir Next
        corners: round
        density: airy
        title-align: center
        sparkles: lots
        ---

        # Q3 Review
        A line
        """)
        #expect(deck.title == "Q3 Review")
        let theme = deck.theme
        #expect(theme.preset == .midnight)
        #expect(theme.accent == SlideColor(hex: 0xF59E0B))
        #expect(theme.accent2 == SlideColor(hex: 0x22C55E))
        #expect(theme.background == .color(SlideColor(hex: 0x0B1020)))
        #expect(theme.text == SlideColor(hex: 0xF0F0F0))
        #expect(theme.muted == SlideColor(hex: 0x99AAAA))
        #expect(theme.surface == SlideColor(hex: 0x151B30))
        #expect(theme.headingFont == .serif)
        #expect(theme.bodyFont == .avenir)
        #expect(theme.corners == .round)
        #expect(theme.density == .airy)
        #expect(theme.titleAlign == .center)
        // Every slide carries the deck's theme.
        #expect(deck.slides.count == 1)
        #expect(deck.slides[0].theme == theme)
        #expect(deck.slides[0].layout == .title)
    }

    @Test func everyPresetParsesAndUnknownValuesAreIgnored() {
        for preset in SlideThemePreset.allCases {
            #expect(SlideDeck.parse("---\ntheme: \(preset.rawValue)\n---\n# A").theme.preset == preset)
        }
        #expect(SlideDeck.parse("---\ntheme: Midnight\n---\n# A").theme.preset == .midnight)
        #expect(SlideDeck.parse("---\ntheme: default\n---\n# A").theme.preset == .linda)
        let odd = SlideDeck.parse("---\ntheme: neon-dreams\naccent: not-a-color\nfont: Comic Sans\ncorners: wobbly\n---\n# A")
        // An unknown theme is kept by name, for a saved theme to answer to; nothing else is taken.
        var named = SlideThemeSpec()
        named.name = "neon-dreams"
        #expect(odd.theme == named)
        #expect(odd.slides.count == 1)
        // A deck without front matter has the default theme, which looks as before.
        #expect(SlideDeck.parse("# A\nB").theme == SlideThemeSpec())
    }

    @Test func colorsAndBackgrounds() {
        #expect(SlideColor("#fff") == .white)
        #expect(SlideColor("000000") == .black)
        #expect(SlideColor("#11223380")?.alpha ?? 0 > 0.49)
        #expect(SlideColor("rgba(255, 0, 0, 0.5)") == SlideColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        #expect(SlideColor("navy") != nil)
        #expect(SlideColor("#12") == nil)
        #expect(SlideColor("#GGGGGG") == nil)
        #expect(SlideColor.white.hex == "FFFFFF")

        #expect(SlideBackground("linear-gradient(#000, #fff)") == .gradient([.black, .white], angle: 180))
        #expect(SlideBackground("linear-gradient(#000, #fff, 135)") == .gradient([.black, .white], angle: 135))
        #expect(SlideBackground("linear-gradient(90deg, #000 0%, #fff 100%)") == .gradient([.black, .white], angle: 90))
        #expect(SlideBackground("linear-gradient(to right, #000, #fff)") == .gradient([.black, .white], angle: 90))
        #expect(SlideBackground("image: https://example.com/a.jpg") == .image(URL(string: "https://example.com/a.jpg")!))
        #expect(SlideBackground("url(https://example.com/a.jpg)") == .image(URL(string: "https://example.com/a.jpg")!))
        #expect(SlideBackground("image: file:///etc/passwd") == nil)
        // A gradient still streaming in shows its first color.
        #expect(SlideBackground("linear-gradient(#000") == .color(.black))
        #expect(SlideBackground("linear-gradient(") == nil)
        #expect(SlideBackground("") == nil)
    }

    @Test func slideDirectivesIncludingCombinations() {
        let deck = SlideDeck.parse("""
        <!-- layout: big-number; background: #111111; accent: #F59E0B -->
        ## Growth
        ### 42%
        Year over year
        ---
        <!-- class: invert -->
        <!-- align: center -->
        ## Inverted
        - one
        ---
        <!-- _backgroundColor: linear-gradient(#0B1020, #312E81, 135) -->
        <!-- notes: keep; semicolons; in notes -->
        # Gradient
        A line
        ---
        <!--
        background: image: https://example.com/bg.jpg
        unknown: thing
        -->
        ## Photo
        Words
        """)
        #expect(deck.slides.count == 4)
        let big = deck.slides[0]
        #expect(big.layout == .bigNumber)
        #expect(big.style.background == .color(SlideColor(hex: 0x111111)))
        #expect(big.style.accent == SlideColor(hex: 0xF59E0B))
        #expect(big.bigNumber.value == "42%")
        #expect(big.bigNumber.label == "Growth")
        #expect(big.bigNumber.caption == "Year over year")
        #expect(deck.slides[1].style.invert)
        #expect(deck.slides[1].style.align == .center)
        #expect(deck.slides[2].style.background == .gradient([SlideColor(hex: 0x0B1020), SlideColor(hex: 0x312E81)], angle: 135))
        #expect(deck.slides[2].notes == "keep; semicolons; in notes")
        #expect(deck.slides[3].style.background == .image(URL(string: "https://example.com/bg.jpg")!))
    }

    @Test func newLayouts() {
        let deck = SlideDeck.parse("""
        <!-- layout: cards -->
        ## Pillars
        ### Fast
        Answers in a blink
        ### Calm
        Nothing shouts
        ### Yours
        - Runs locally
        ---
        <!-- layout: cards -->
        ## From a list
        - **Speed**: under 100 ms
        - **Privacy** — nothing leaves the Mac
          - not even logs
        - Plain item
        ---
        <!-- layout: timeline -->
        ## Roadmap
        - **2023**: Prototype
        - **2024**: Beta
        - 2025 — Launch
        ---
        <!-- layout: comparison -->
        ## Before and after
        ### Before
        - Slow
        |||
        ### After
        - Fast
        ---
        <!-- layout: image-right -->
        ## Photo
        ![Alt](https://example.com/p.png)
        - A point
        ---
        <!-- layout: image-left -->
        ## No image here
        Just text
        """)
        #expect(deck.slides.map(\.layout) == [.cards, .cards, .timeline, .comparison, .imageRight, .section])
        let cards = deck.slides[0].cards
        #expect(cards.items.map(\.title) == ["Fast", "Calm", "Yours"])
        #expect(cards.items[2].blocks == [.list([SlideListItem(text: "Runs locally", level: 0, number: nil)])])
        let listCards = deck.slides[1].cards.items
        #expect(listCards.map(\.title) == ["Speed", "Privacy", nil])
        #expect(listCards[0].blocks == [.paragraph("under 100 ms")])
        #expect(listCards[1].blocks == [.paragraph("nothing leaves the Mac"), .list([SlideListItem(text: "not even logs", level: 0, number: nil)])])
        let steps = deck.slides[2].timeline.steps
        #expect(steps.map(\.label) == ["2023", "2024", "2025"])
        #expect(steps.map(\.text) == ["Prototype", "Beta", "Launch"])
        let comparison = deck.slides[3].comparison
        #expect(comparison.left.title == "Before" && comparison.right.title == "After")
        let side = deck.slides[4].sideImage
        #expect(side.url == URL(string: "https://example.com/p.png"))
        #expect(side.blocks.count == 1)
        #expect(SlideLayout(name: "Big Number") == .bigNumber)
        #expect(SlideLayout(name: "two_column") == .twoColumn)
        #expect(SlideLayout(name: "nonsense") == nil)
    }

    @Test func streamedThemedDeckNeverFails() {
        let source = """
        ---
        title: "Launch"
        theme: ember
        accent: "#FF7A45"
        background: linear-gradient(#1B1311, #3A1F18, 160)
        font: futura
        ---

        <!-- layout: title; background: image: https://example.com/hero.jpg -->
        # Launch
        The plan

        ---

        <!-- layout: big-number; class: invert; align: left -->
        ## Signups
        ### 12,400
        In the first week

        ---

        <!-- layout: timeline -->
        ## Plan
        - **May**: Beta
        - **June**: Launch
        """
        var index = source.startIndex
        while index < source.endIndex {
            let deck = SlideDeck.parse(String(source[..<index]))
            for slide in deck.slides {
                _ = SlideResolvedTheme.resolve(slide.theme, style: slide.style, dark: false)
                _ = slide.bigNumber
                _ = slide.cards
                _ = slide.timeline
            }
            index = source.index(index, offsetBy: 3, limitedBy: source.endIndex) ?? source.endIndex
        }
        let deck = SlideDeck.parse(source)
        #expect(deck.slides.count == 3)
        #expect(deck.theme.preset == .ember)
        #expect(deck.slides[1].style.invert && deck.slides[1].style.align == .left)
    }
}
