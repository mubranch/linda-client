import Foundation
import Testing
@testable import Linda

/// Rich blocks in documents and slides: chart specs read forgivingly, a palette that reads on the page, tables
/// with alignment and captions, figures with captions, widths and side-by-side images, their source ranges for
/// editing, and exports that embed charts and images as pictures.
@MainActor
struct DocumentRichBlockTests {
    // MARK: Chart specs

    static let barSpec = """
    {"type": "bar", "title": "Revenue by quarter", "x": ["Q1", "Q2", "Q3", "Q4"],
     "series": [{"name": "2025", "values": [12, 15.5, 18, 21]}, {"name": "2024", "values": [10, 11, 13, null]}],
     "unit": "$", "y_min": 0, "source": "Finance", "caption": "Unaudited"}
    """

    @Test func readsAChartSpec() throws {
        let chart = try #require(DocChart.parse(Self.barSpec))
        #expect(chart.kind == .bar)
        #expect(chart.title == "Revenue by quarter")
        #expect(chart.labels == ["Q1", "Q2", "Q3", "Q4"])
        #expect(chart.series.map(\.name) == ["2025", "2024"])
        #expect(chart.series[0].values == [12, 15.5, 18, 21])
        #expect(chart.series[1].values == [10, 11, 13, nil])
        #expect(chart.format.prefix == "$")
        #expect(chart.yMin == 0)
        #expect(chart.source == "Finance")
        #expect(chart.caption == "Unaudited")
        #expect(chart.showsLegend)
        #expect(chart.format.string(1250) == "$1,250")
        #expect(chart.format.string(-3) == "−$3")
    }

    @Test func readsAliasesAndForgivingJSON() throws {
        let column = try #require(DocChart.parse("{type: 'column', labels: ['a', 'b',], datasets: [{label: 'Share', data: ['12%', '30%']},],} // done"))
        #expect(column.kind == .bar)
        #expect(column.labels == ["a", "b"])
        #expect(column.series == [DocChart.Series(name: "Share", values: [12, 30])])

        #expect(DocChart.parse(#"{"type": "doughnut", "labels": ["A", "B"], "values": [1, 2]}"#)?.kind == .donut)
        #expect(DocChart.parse(#"{"type": "hbar", "x": ["A"], "values": [1]}"#)?.kind == .horizontalBar)
        #expect(DocChart.parse(#"{"type": "bar", "stacked": true, "x": ["A"], "series": [{"name": "s", "values": [1]}]}"#)?.kind == .stackedBar)
        #expect(DocChart.parse(#"{"type": "Stacked-Bar", "x": ["A"], "values": [1]}"#)?.kind == .stackedBar)
        #expect(DocChart.parse(#"{"type": "line chart", "x": [2023, 2024], "values": ["$1.2k", "3,400"]}"#)?.series.first?.values == [1200, 3400])
        // Years stay labels, without grouping.
        #expect(DocChart.parse(#"{"type": "line", "x": [2023, 2024], "values": [1, 2]}"#)?.labels == ["2023", "2024"])
        // A pie from an object of slices.
        let pie = try #require(DocChart.parse(#"{"type": "pie", "data": {"Rent": 40, "Food": 25, "Fun": 0}}"#))
        #expect(pie.slices.map(\.label) == ["Rent", "Food"])
        #expect(pie.showsLegend)
        // A format word.
        #expect(DocChart.parse(#"{"x": ["a"], "values": [5], "format": "percent"}"#)?.format.string(5) == "5%")
        #expect(DocValueFormat(unit: nil, format: "compact").string(1_234_000) == "1.2M")
    }

    @Test func readsRowsOfObjects() throws {
        let chart = try #require(DocChart.parse("""
        {"type": "line", "data": [{"month": "Jan", "revenue": 10, "cost": 4}, {"month": "Feb", "revenue": 12, "cost": 5}]}
        """))
        #expect(chart.labels == ["Jan", "Feb"])
        #expect(chart.series.map(\.name) == ["revenue", "cost"])
        #expect(chart.series[1].values == [4, 5])

        let years = try #require(DocChart.parse(#"{"data": [{"year": 2023, "value": 3}, {"year": 2024, "value": 5}]}"#))
        #expect(years.labels == ["2023", "2024"])
        #expect(years.series.first?.values == [3, 5])

        let scatter = try #require(DocChart.parse(#"{"type": "scatter", "series": [{"name": "Runs", "points": [[1, 2], [3, 4]]}]}"#))
        #expect(scatter.kind == .scatter)
        #expect(scatter.series.first?.points == [DocChart.Point(x: 1, y: 2), DocChart.Point(x: 3, y: 4)])
    }

    @Test func readsYAML() throws {
        let chart = try #require(DocChart.parse("""
        type: area
        title: "Signups: weekly"
        x: [W1, W2, W3]
        unit: users
        series:
          - name: Organic
            values: [10, 14, 19]
          - name: Paid  # campaigns
            values: [3, 5, 8]
        colors: ["#FF0000", "#00AA00"]
        """))
        #expect(chart.kind == .area)
        #expect(chart.title == "Signups: weekly")
        #expect(chart.labels == ["W1", "W2", "W3"])
        #expect(chart.series.map(\.name) == ["Organic", "Paid"])
        #expect(chart.series[1].values == [3, 5, 8])
        #expect(chart.format.suffix == " users")
        #expect(chart.colors.count == 2)
    }

    @Test func malformedAndStreamingSpecsAreNil() {
        #expect(DocChart.parse("") == nil)
        #expect(DocChart.parse("not a chart") == nil)
        #expect(DocChart.parse(#"{"type": "bar"}"#) == nil)
        #expect(DocChart.parse(#"{"type": "bar", "x": ["a"], "values": [null]}"#) == nil)
        #expect(DocChart.parse(#"{"type": "pie", "labels": ["a"], "values": [-1]}"#) == nil)
        // Every prefix of a spec still streaming in reads as nothing (and nothing crashes).
        let spec = Self.barSpec
        var index = spec.startIndex
        while index < spec.endIndex {
            let prefix = String(spec[..<index])
            if !prefix.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("}") {
                #expect(DocChart.parse(prefix) == nil, "\(prefix)")
            }
            index = spec.index(after: index)
        }
        // And YAML cut off anywhere doesn't crash.
        let yaml = "type: bar\nx: [a, b]\nseries:\n  - name: s\n    values: [1, 2]\n"
        for n in 0...yaml.count { _ = DocChart.parse(String(yaml.prefix(n))) }
    }

    @Test func blockLanguages() {
        #expect(DocRichBlock(language: "chart") == .chart)
        #expect(DocRichBlock(language: "Mermaid") == .mermaid)
        #expect(DocRichBlock(language: "swift") == nil)
    }

    // MARK: Palette

    @Test func paletteReadsOnEveryBackground() {
        let palettes = DocThemePreset.allCases.flatMap { [$0.palette(dark: false), $0.palette(dark: true)] }
            + SlideThemePreset.allCases.map { preset in
                var spec = SlideThemeSpec()
                spec.preset = preset
                return SlideResolvedTheme.resolve(spec, dark: false).palette
            }
        for palette in palettes {
            let background = palette.background.withAlpha(1)
            let colors = DocChartPalette.colors(count: 8, palette: palette)
            #expect(colors.count == 8)
            for color in colors {
                #expect(color.contrast(with: background) >= DocChartPalette.contrast - 0.01, Comment(rawValue: color.hex + " on " + background.hex))
            }
            // The first six can be told apart.
            for (n, a) in colors.prefix(6).enumerated() {
                for b in colors.prefix(6).dropFirst(n + 1) { #expect(DocChartPalette.distance(a, b) >= 0.1, Comment(rawValue: a.hex + " " + b.hex)) }
            }
        }
        // A light accent on white is darkened until it reads.
        let pale = SlidePalette(background: .white, text: .black, muted: .black, accent: SlideColor(hex: 0xFFE680), accent2: SlideColor(hex: 0xFFF2B3),
                                surface: .white, hairline: .black)
        #expect(DocChartPalette.colors(count: 1, palette: pale)[0].contrast(with: .white) >= 3)
    }

    // MARK: Tables

    static let tableDoc = """
    | Region | Revenue | Growth | Note |
    |:--|--:|:-:|---|
    | North | $1,200 | 12% | Strong |
    | South | 980 | -3% | |

    Table: Revenue by region, FY25

    After.
    """

    @Test func tablesReadAlignmentNumbersAndCaptions() throws {
        let page = DocumentPage.parse(Self.tableDoc)
        guard case .table(let table)? = page.blocks.first?.kind else { Issue.record("no table"); return }
        #expect(table.alignments == [.left, .right, .center, .none])
        #expect(table.numericColumns == [false, true, true, false])
        #expect(table.alignment(3) == .none)
        #expect(table.caption?.text == "Revenue by region, FY25")
        let caption = try #require(table.caption)
        #expect(DocumentEditingTests.slice(Self.tableDoc, caption.range) == "Revenue by region, FY25")
        #expect(page.blocks.count == 2)
        #expect(DocMarkdownEdit.text(of: .caption(0, 0), in: page) == "Revenue by region, FY25")
        let edited = try #require(DocMarkdownEdit.replacing(.caption(0, 0), in: page, of: Self.tableDoc, with: "Revenue | by region"))
        #expect(edited.contains("Table: Revenue | by region\n"))

        // A caption right under the rows, and numbers with no alignment of their own.
        let tight = DocumentPage.parse("| A | B |\n|---|---|\n| x | 1.5 |\nTable: Tight")
        guard case .table(let t)? = tight.blocks.first?.kind else { Issue.record("no table"); return }
        #expect(t.rows.count == 1)
        #expect(t.caption?.text == "Tight")
        #expect(t.alignment(1) == .right)

        // The exporter's parser agrees.
        let blocks = DocumentMarkdown.parse(Self.tableDoc)
        guard case .table(_, _, let rows, let exportCaption)? = blocks.first else { Issue.record("no table"); return }
        #expect(rows.count == 2)
        #expect(exportCaption.map(DocumentMarkdown.plainText) == "Revenue by region, FY25")
        #expect(DocTable.isNumeric("(12)") && DocTable.isNumeric("−4.5 pts") && !DocTable.isNumeric("Q3 2024"))
    }

    // MARK: Figures

    @Test func figuresReadCaptionsWidthsAndRows() throws {
        let md = """
        ![Team](https://example.com/a.png "The team \\"in\\" Lisbon"){width=60%}

        ![One](a.png "First") ![Two](<b c.png> 'Second')
        ![Three](c.png)

        ![Solo](d.png)
        <!-- width: 40% -->

        Text with ![inline](e.png) image.
        """
        let page = DocumentPage.parse(md)
        guard case .figure(let single)? = page.blocks[safe: 0]?.kind else { Issue.record("no figure"); return }
        #expect(single.images.count == 1)
        #expect(single.images[0].url == "https://example.com/a.png")
        #expect(single.images[0].alt == "Team")
        #expect(single.images[0].caption?.text == "The team \"in\" Lisbon")
        #expect(single.images[0].width == .fraction(0.6))
        let caption = try #require(single.images[0].caption)
        #expect(DocumentEditingTests.slice(md, caption.range) == #"The team \"in\" Lisbon"#)

        guard case .figure(let row)? = page.blocks[safe: 1]?.kind else { Issue.record("no row"); return }
        #expect(row.images.map(\.url) == ["a.png", "b c.png", "c.png"])
        #expect(row.images.map { $0.caption?.text } == ["First", "Second", nil])

        guard case .figure(let sized)? = page.blocks[safe: 2]?.kind else { Issue.record("no sized figure"); return }
        #expect(sized.images[0].width == .fraction(0.4))
        guard case .paragraph? = page.blocks[safe: 3]?.kind else { Issue.record("inline image isn't a paragraph"); return }

        // Editing a caption keeps it inside its quotes.
        let edited = try #require(DocMarkdownEdit.replacing(.caption(1, 1), in: page, of: md, with: "Isn't it"))
        #expect(edited.contains(#"![Two](<b c.png> 'Isn\'t it')"#))
        let reparsed = DocumentPage.parse(edited)
        guard case .figure(let again)? = reparsed.blocks[safe: 1]?.kind else { Issue.record("no row"); return }
        #expect(again.images[1].caption?.text == "Isn't it")

        // Widths in other units.
        #expect(DocImageWidth("320px") == .points(320))
        #expect(DocImageWidth("2in") == .points(144))
        #expect(DocImageWidth("0.5") == .fraction(0.5))
        #expect(DocImageWidth("wide") == nil)
        #expect(DocFigureParser.parse("![a](b) and text") == nil)

        // The exporter's parser agrees.
        let blocks = DocumentMarkdown.parse(md)
        guard case .figure(let images)? = blocks.first else { Issue.record("no export figure"); return }
        #expect(images.first?.caption.map(DocumentMarkdown.plainText) == "The team \"in\" Lisbon")
        guard case .figure(let exportRow)? = blocks[safe: 1] else { Issue.record("no export row"); return }
        #expect(exportRow.count == 3)
        guard case .figure(let exportSized)? = blocks[safe: 2] else { Issue.record("no export sized figure"); return }
        #expect(exportSized.first?.width == .fraction(0.4))
    }

    // MARK: Editing drawn blocks

    @Test func chartAndDiagramSourcesEditInPlace() throws {
        let md = "Intro.\n\n```chart\n{\"x\": [\"a\"], \"values\": [1]}\n```\n\n```mermaid\nflowchart LR\n  A --> B\n```\n"
        let page = DocumentPage.parse(md)
        #expect(DocMarkdownEdit.isCode(.block(1), in: page))
        #expect(DocMarkdownEdit.text(of: .block(1), in: page) == #"{"x": ["a"], "values": [1]}"#)
        #expect(DocMarkdownEdit.text(of: .block(2), in: page) == "flowchart LR\n  A --> B")
        let edited = try #require(DocMarkdownEdit.replacing(.block(1), in: page, of: md, with: "{\"x\": [\"a\", \"b\"],\n \"values\": [1, 2]}"))
        #expect(edited.contains("```chart\n{\"x\": [\"a\", \"b\"],\n \"values\": [1, 2]}\n```"))
        let reparsed = DocumentPage.parse(edited)
        guard case .code("chart", let text)? = reparsed.blocks[safe: 1]?.kind else { Issue.record("no chart"); return }
        #expect(DocChart.parse(text.text)?.labels == ["a", "b"])
        // Tab visits captions too.
        let session = DocumentEditSession(markdown: Self.tableDoc)
        #expect(session.order.contains(.caption(0, 0)))
    }

    // MARK: Exports

    static let exportDoc = """
    # Report

    ```chart
    {"type": "bar", "title": "Sales", "x": ["A", "B"], "values": [3, 5]}
    ```

    ```mermaid
    flowchart LR
      A --> B
    ```

    ![Logo](\(pixel) "Our logo"){width=50%}

    | Item | Cost |
    |---|---|
    | Tea | 3 |

    Table: Costs
    """

    /// A 2 × 2 PNG as a data URL.
    static let pixel = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEUlEQVR4nGOwzr/xH4QZYAwAVMwKBRj72wkAAAAASUVORK5CYII="

    @Test func exportsEmbedChartsAndImages() async throws {
        var assets = await DocumentAssets.prepare(title: "Report", markdown: Self.exportDoc, api: nil)
        let chartKey = DocAssetKey.block("chart", #"{"type": "bar", "title": "Sales", "x": ["A", "B"], "values": [3, 5]}"#)
        let chart = try #require(assets[chartKey])
        #expect(chart.size.width > 300 && chart.size.height > 100)
        #expect(assets[Self.pixel] != nil)
        // Leave the diagram to its fallback (drawing it needs the network).
        assets = assets.filter { !$0.key.contains("mermaid") }

        let html = DocumentExport.html(title: "Report", markdown: Self.exportDoc, assets: assets)
        #expect(html.contains(#"<figure class="chart"><img src="data:image/png;base64,"#))
        #expect(html.contains(#"alt="Sales""#))
        #expect(html.contains(#"<pre class="diagram-source"><code>flowchart LR"#))
        #expect(html.contains("<figcaption>Our logo</figcaption>"))
        #expect(html.contains("width: 50%"))
        #expect(html.contains("<caption>Costs</caption>"))
        #expect(html.contains(#"<td class="num" style="text-align: right">3</td>"#))

        let docx = DocumentExport.docx(title: "Report", markdown: Self.exportDoc, assets: assets)
        for needle in ["word/media/image1.png", "word/media/image2.png", "relationships/image", "<wp:inline", #"w:styleId="Caption""#, "Our logo", "Costs"] {
            #expect(docx.range(of: Data(needle.utf8)) != nil, "\(needle)")
        }

        // Without pictures, a chart is still its numbers.
        let plain = DocumentExport.html(title: "Report", markdown: Self.exportDoc)
        #expect(plain.contains("<caption>Sales</caption>"))
        #expect(plain.contains(">5</td>"))
    }

    @Test func slidesDrawChartsAndExportThem() async throws {
        let md = "# Results\n\n```chart\n{\"type\": \"line\", \"x\": [\"Jan\", \"Feb\"], \"values\": [1, 2]}\n```\n"
        let deck = SlideDeck.parse(md)
        guard case .code("chart", let code)? = deck.slides.first?.blocks.first else { Issue.record("no chart block"); return }
        let pictures = await SlideAssets.pictures(for: deck)
        let url = try #require(SlideAssets.url(slide: 0, language: "chart", code: code))
        #expect(pictures[url] != nil)
        // The HTML deck it becomes shows the chart as that picture.
        #expect(HTMLDeckConvert.html(fromMarkdown: md, pictures: pictures).contains("data:image/png;base64,"))
    }
}
