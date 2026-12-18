import Foundation
import Testing
@testable import Linda

/// Markdown decks as HTML decks that look and read the same.
struct HTMLDeckConvertTests {
    static let layouts = """
    ---
    title: Layouts
    theme: midnight
    ---

    # Launch plan
    Where we're **going**

    ---

    <!-- layout: cards; accent: #FF0000 -->
    ## Cards

    - **Fast**: loads in a second
    - **Calm** — no noise
    - Plain card

    ---

    <!-- layout: big-number -->
    ## Growth

    ### 3×

    Revenue since last year

    ---

    <!-- layout: timeline -->
    ## Roadmap

    1. **Q1**: Ship it
    2. **Q2**: Grow it

    ---

    <!-- layout: comparison; invert -->
    ## Old and new

    ### Old
    - Slow

    ### New
    - Fast

    ---

    <!-- layout: image-left; background: #102030 -->
    ## Photo

    ![Beach](https://example.com/beach.jpg)

    Some words beside it.

    ---

    ## A chart

    ```chart
    {"type": "bar", "data": [{"label": "A", "value": 1}, {"label": "B", "value": 2}]}
    ```

    ```mermaid
    graph LR; A-->B
    ```
    """

    @Test func galleryKeepsEverySlideTitleNoteAndTable() {
        let markdown = SlideRenderTests.gallery
        let html = HTMLDeckConvert.html(fromMarkdown: markdown, library: ThemeLibrary())
        let deck = HTMLDeckParser.parse(html)
        let original = SlideDeck.parse(markdown)
        #expect(HTMLDeckParser.isHTMLDeck(html))
        #expect(deck.slides.count == original.slides.count)
        #expect(deck.slides.allSatisfy { $0.complete })
        for (converted, slide) in zip(deck.slides, original.slides) {
            if let title = slide.title { #expect(converted.title == SlideInline.plain(title), "\(title)") }
        }
        #expect(deck.slides[1].notes == "Open with the story about the first prototype.")
        #expect(html.contains("<table>"))
        #expect(html.contains(#"<th style="text-align: right;">Before</th>"#))
        #expect(html.contains("<strong>Quiet interfaces</strong>"))
        #expect(html.contains("</li><li>Every control should earn its place<ul><li>Fewer modes, fewer surprises</li><li>Defaults that just work</li></ul></li><li>Speed"))
        #expect(html.contains("<ol>"))
        #expect(html.contains(#"class="grid-2"#))
        #expect(html.contains(#"<p class="quote">The details are not the details. They make the design.</p>"#))
        #expect(html.contains("let deck = SlideDeck.parse(markdown)"))
    }

    @Test func layoutsDirectivesAndThemesCarryOver() {
        let html = HTMLDeckConvert.html(fromMarkdown: Self.layouts, library: ThemeLibrary())
        let deck = HTMLDeckParser.parse(html)
        #expect(deck.title == "Layouts")
        #expect(deck.theme == SlideDeck.parse(Self.layouts).theme)
        #expect(deck.slides.count == 7)
        #expect(deck.slides[0].classes.contains("center"))
        #expect(html.contains("--accent: #FF0000"))
        #expect(html.contains(#"class="card stack gap-sm""#))
        #expect(html.contains(#"class="stat-value""#) && html.contains(">3×<"))
        #expect(html.contains(#"class="steps""#))
        #expect(deck.slides[4].classes.contains("invert"))
        #expect(deck.slides[5].classes.contains("split"))
        #expect(html.contains("background: #102030"))
        #expect(html.contains("https://example.com/beach.jpg"))
        // Without pictures, charts and diagrams keep their source.
        #expect(html.contains("graph LR; A--&gt;B"))
    }

    @Test func chartsAndDiagramsBecomePictures() throws {
        let deck = SlideDeck.parse(Self.layouts)
        let slide = try #require(deck.slides.last)
        var pictures: [URL: Data] = [:]
        for case .code(let language, let code) in slide.blocks {
            if let url = SlideAssets.url(slide: slide.id, language: language, code: code) { pictures[url] = Data([0x89, 0x50]) }
        }
        let html = HTMLDeckConvert.html(fromMarkdown: Self.layouts, pictures: pictures, library: ThemeLibrary())
        #expect(html.components(separatedBy: #"class="chart-picture" src="data:image/png;base64,"#).count - 1 == 2)
        #expect(!html.contains("```"))
    }

    @Test func sanitizedOutputIsSafeAndEditable() {
        let html = HTMLDeckConvert.html(fromMarkdown: "# Hi <script>alert(1)</script>\n\n---\n\n## Two\n\n- a", library: ThemeLibrary())
        let deck = HTMLDeckParser.parse(html)
        // The title's tag is text on the slide, never markup.
        let body = html.components(separatedBy: "</style>").last ?? html
        #expect(!body.contains("<script>"))
        #expect(html.contains("Hi &lt;script&gt;"))
        let units = HTMLSanitizer.sanitize(Array(deck.source.utf8), range: deck.slides[1].inner, idPrefix: "s1-").units
        #expect(units.count >= 2)
    }
}
