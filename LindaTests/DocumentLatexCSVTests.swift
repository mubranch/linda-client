import CoreGraphics
import Foundation
import Testing
@testable import Linda

/// LaTeX and CSV blocks in documents: their languages, formulas read out of the wrappers models add, typeset by
/// SwiftMath, CSV read with quotes and other separators, and the exports showing a formula as its picture and
/// CSV as a table.
@MainActor
struct DocumentLatexCSVTests {
    // MARK: Languages

    @Test func knowsTheBlocksLanguages() {
        #expect(DocExtraBlock(language: "latex") == .latex)
        #expect(DocExtraBlock(language: "TeX") == .latex)
        #expect(DocExtraBlock(language: "math") == .latex)
        #expect(DocExtraBlock(language: "csv") == .csv)
        #expect(DocExtraBlock(language: "tsv") == .csv)
        #expect(DocExtraBlock(language: "swift") == nil)
        #expect(DocRichBlock(language: "latex") == nil, "slides leave formulas as code")
    }

    @Test func pageKeepsTheBlockForEditing() throws {
        let page = DocumentPage.parse("# T\n\n```latex\nE = mc^2\n```\n")
        guard case .code(let language, let text)? = page.blocks.last?.kind else { Issue.record("no code block"); return }
        #expect(language == "latex")
        #expect(text.text == "E = mc^2")
    }

    // MARK: LaTeX

    @Test func readsFormulasOutOfTheirWrappers() {
        #expect(DocLatex.formulas("$$ a^2 + b^2 = c^2 $$") == ["a^2 + b^2 = c^2"])
        #expect(DocLatex.formulas("\\[ x \\]") == ["x"])
        #expect(DocLatex.formulas("\\begin{equation}\\label{eq:1}\n  e^{i\\pi} + 1 = 0\n\\end{equation}") == ["e^{i\\pi} + 1 = 0"])
        #expect(DocLatex.formulas("x = 1 % the first\n\ny = 2 \\% of z") == ["x = 1", "y = 2 \\% of z"])
        // A blank line inside an environment doesn't split it.
        let aligned = DocLatex.formulas("\\begin{aligned}\na &= b \\\\\n\nc &= d\n\\end{aligned}")
        #expect(aligned.count == 1)
        #expect(DocLatex.formulas("  \n ").isEmpty)
    }

    @Test func typesetsAFormula() throws {
        let black = SlideColor(hex: 0x111111)
        guard case .drawn(let drawn) = DocLatexRenderer.render("\\frac{a}{b} = \\sqrt{x^2 + 1}", fontSize: 16, color: black) else {
            Issue.record("the formula wasn't drawn")
            return
        }
        #expect(drawn.size.width > 40 && drawn.size.height > 16)
        #expect(drawn.image.width >= Int(drawn.size.width * 2) - 1, "drawn at twice its size")
        guard case .failed(let reason) = DocLatexRenderer.render("\\frac{a}{", fontSize: 16, color: black) else {
            Issue.record("a broken formula should fail")
            return
        }
        #expect(!reason.isEmpty)
    }

    @Test func stacksABlocksFormulasForExport() throws {
        let one = try #require(DocLatexRenderer.asset("x^2", fontSize: 13, color: SlideColor(hex: 0)))
        let two = try #require(DocLatexRenderer.asset("x^2\n\n\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}", fontSize: 13, color: SlideColor(hex: 0)))
        #expect(two.size.height > one.size.height * 1.5)
        #expect(DocImageData.cgImage(two.png) != nil)
        #expect(DocLatexRenderer.asset("\\frac{", fontSize: 13, color: SlideColor(hex: 0)) == nil)
    }

    // MARK: CSV

    @Test func readsCSV() throws {
        let csv = try #require(DocCSV.parse("Name, Amount ,Note\nTea,3,\"Green, loose\"\n\"Big \"\"Mug\"\"\",12.5,\"two\nlines\"\nShort\n"))
        #expect(csv.header == ["Name", "Amount", "Note"])
        #expect(csv.rows == [["Tea", "3", "Green, loose"], ["Big \"Mug\"", "12.5", "two\nlines"], ["Short", "", ""]])
        #expect(csv.numericColumns == [false, true, false])
    }

    @Test func readsOtherSeparators() throws {
        #expect(try #require(DocCSV.parse("a;b\n1,5;2")).rows == [["1,5", "2"]])
        #expect(try #require(DocCSV.parse("a\tb\nx, y\tz")).rows == [["x, y", "z"]])
        #expect(try #require(DocCSV.parse("\u{FEFF}a,b\r\n1,2\r\n")).header == ["a", "b"])
        #expect(DocCSV.parse("") == nil)
        #expect(DocCSV.parse("\n\n") == nil)
        // A longer row widens the table.
        #expect(try #require(DocCSV.parse("a\n1,2")).header == ["a", ""])
    }

    // MARK: Exports

    static let doc = """
    # Notes

    ```latex
    $$E = mc^2$$
    ```

    ```csv
    Item,Cost
    Tea,3
    ```
    """

    @Test func exportsFormulasAndTables() async throws {
        let assets = await DocumentAssets.prepare(title: "Notes", markdown: Self.doc, api: nil)
        let key = DocAssetKey.block("latex", "$$E = mc^2$$")
        let formula = try #require(assets[key])
        #expect(formula.size.width > 20)

        let html = DocumentExport.html(title: "Notes", markdown: Self.doc, assets: assets)
        #expect(html.contains(#"<figure class="formula"><img src="data:image/png;base64,"#))
        #expect(html.contains(#"alt="E = mc^2""#))
        #expect(html.contains("<th>Item</th>"))
        #expect(html.contains(#"<td class="num" style="text-align: right">3</td>"#))

        let plain = DocumentExport.html(title: "Notes", markdown: Self.doc)
        #expect(plain.contains(#"<pre class="formula-source"><code>$$E = mc^2$$"#))

        let docx = DocumentExport.docx(title: "Notes", markdown: Self.doc, assets: assets)
        for needle in ["word/media/image1.png", "<wp:inline", "E = mc^2", ">Tea<", ">Item<"] {
            #expect(docx.range(of: Data(needle.utf8)) != nil, "\(needle)")
        }
    }
}
