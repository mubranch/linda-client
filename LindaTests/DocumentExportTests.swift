import Foundation
import PDFKit
import Testing
@testable import Linda

/// Exporting a Markdown document as a web page, a Word file and a PDF keeps its structure, and
/// export file names are safe to save.
@MainActor
struct DocumentExportTests {
    static let sample = """
    ---
    title: Front matter
    author: Someone
    ---
    # Quarterly Report

    An opening paragraph with **bold**, *italic*, _also italic_, `inline code`, ~~struck~~ text
    and a [link](https://example.com/a?b=1&c=2) joined across lines.
    Tom & Jerry <script>alert(1)</script> \\*not italic\\*.

    ## Lists

    - First bullet
    - Second bullet
      - Nested bullet
        - Deeper bullet
    - Third bullet

    1. One
    2. Two
       1. Two point one
    3. Three

    A paragraph between lists.

    5. Five
    6. Six

    - [ ] Open task
    - [x] Done task

    ### Code

    ```swift
    let greeting = "Hello"
    \tprint(greeting)  // two  spaces
    ```

    ~~~
    plain fence
    ~~~

    > A quoted line
    > that continues.

    ---

    | Name | Count | Note |
    |:-----|------:|:----:|
    | Apples | 3 | Red \\| green |
    | Pears | 10 | `code` |

    ![A chart](https://example.com/chart.png)

    #### Heading four
    ##### Heading five
    ###### Heading six
    Line one with a hard break\\
    line two.
    """

    // MARK: - Markdown

    @Test func parsesBlocks() throws {
        let blocks = DocumentMarkdown.parse(Self.sample)
        guard case .heading(1, let title)? = blocks.first else {
            Issue.record("Front matter wasn't skipped: \(String(describing: blocks.first))")
            return
        }
        #expect(DocumentMarkdown.plainText(title) == "Quarterly Report")
        let lists = blocks.compactMap { block -> DocumentMarkdown.List? in
            if case .list(let list) = block { return list } else { return nil }
        }
        try #require(lists.count == 4)
        #expect(lists[0].items.count == 3)
        #expect(lists[1].ordered && lists[1].items.count == 3)
        #expect(lists[2].ordered && lists[2].start == 5)
        #expect(lists[3].items.map(\.checked) == [false, true])
        guard case .list(let nested)? = lists[0].items[1].blocks.last else {
            Issue.record("No nested list")
            return
        }
        #expect(nested.items.count == 1)
        #expect(blocks.contains { if case .code("swift", _) = $0 { return true } else { return false } })
        #expect(blocks.contains { if case .table(let header, let alignments, let rows, _) = $0 {
            return header.count == 3 && alignments == [.left, .right, .center] && rows.count == 2
        } else { return false } })
    }

    @Test func parsesInlines() {
        let spans = DocumentMarkdown.parseInlines("a **b *c* d** `e*f*` [g](h) \\*i\\* ***j*** ~~k~~ snake_case_name")
        #expect(spans.contains(.strong([.text("b "), .emphasis([.text("c")]), .text(" d")])))
        #expect(spans.contains(.code("e*f*")))
        #expect(spans.contains(.link(text: [.text("g")], url: "h")))
        #expect(spans.contains(.strong([.emphasis([.text("j")])])))
        #expect(spans.contains(.strike([.text("k")])))
        #expect(DocumentMarkdown.plainText(spans).contains("*i*"))
        #expect(DocumentMarkdown.plainText(spans).hasSuffix("snake_case_name"))
        #expect(DocumentMarkdown.parseInlines("2 * 3 * 4") == [.text("2 * 3 * 4")])
        #expect(DocumentMarkdown.parseInlines("see https://example.com/x.") ==
                [.text("see "), .link(text: [.text("https://example.com/x")], url: "https://example.com/x"), .text(".")])
    }

    // MARK: - HTML

    @Test func htmlHasEveryConstruct() {
        let html = DocumentExport.html(title: "Report <Q3>", markdown: Self.sample)
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<title>Report &lt;Q3&gt;</title>"))
        #expect(!html.contains("Front matter"))
        for tag in ["<h1>Quarterly Report</h1>", "<h2>Lists</h2>", "<h3>Code</h3>", "<h4>", "<h5>", "<h6>",
                    "<strong>bold</strong>", "<em>italic</em>", "<em>also italic</em>", "<code>inline code</code>",
                    "<del>struck</del>", "<a href=\"https://example.com/a?b=1&amp;c=2\">link</a>",
                    "<ul>", "<ol>", "<ol start=\"5\">", "<li>First bullet</li>", "type=\"checkbox\" disabled checked",
                    "<pre><code class=\"language-swift\">", "plain fence", "<blockquote>", "<hr>", "<table>",
                    "<th style=\"text-align: left\">Name</th>", "<td class=\"num\" style=\"text-align: right\">3</td>",
                    "Red | green", "<img src=\"https://example.com/chart.png\" alt=\"A chart\">", "<br>"] {
            #expect(html.contains(tag), "Missing \(tag)")
        }
        #expect(html.contains("Tom &amp; Jerry &lt;script&gt;"))
        #expect(!html.contains("<script>"))
        #expect(html.contains("*not italic*"))
        #expect(html.contains("text<br>\nand a"), "A single line break stays a line break, as in Open WebUI's chat")
        #expect(html.contains("\tprint(greeting)  // two  spaces"))
        // Nested lists sit inside their parent item.
        #expect(html.contains("Second bullet\n<ul>\n<li>Nested bullet"))
    }

    // MARK: - DOCX

    @Test func docxIsAWordPackage() throws {
        let data = DocumentExport.docx(title: "Quarterly Report", markdown: Self.sample)
        let files = try ZipReader.entries(data)
        for part in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/numbering.xml",
                     "word/_rels/document.xml.rels", "docProps/core.xml"] {
            #expect(files[part] != nil, "Missing \(part)")
        }
        for (name, contents) in files where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            let parser = XMLParser(data: contents)
            #expect(parser.parse(), "\(name) isn't well-formed: \(String(describing: parser.parserError))")
        }
        let document = String(decoding: files["word/document.xml"] ?? Data(), as: UTF8.self)
        #expect(document.contains("<w:pStyle w:val=\"Heading1\"/></w:pPr><w:r><w:t xml:space=\"preserve\">Quarterly Report</w:t>"))
        #expect(document.contains("w:val=\"Heading6\""))
        #expect(document.contains("<w:numId w:val=\"1\"/>"))
        #expect(document.contains("<w:ilvl w:val=\"2\"/>"), "The deeper bullet sits at level 2")
        #expect(document.contains("<w:tbl>"))
        #expect(document.contains("<w:tblHeader/>"))
        #expect(document.contains("<w:b/><w:bCs/></w:rPr><w:t xml:space=\"preserve\">Name</w:t>"))
        #expect(document.contains("w:val=\"SourceCode\""))
        #expect(document.contains("<w:tab/>"))
        #expect(document.contains("w:val=\"Quote\""))
        #expect(document.contains("<w:hyperlink r:id="))
        #expect(document.contains("[A chart]"))
        #expect(document.contains("Tom &amp; Jerry &lt;script&gt;"))
        #expect(!document.contains("Front matter"))

        let numbering = String(decoding: files["word/numbering.xml"] ?? Data(), as: UTF8.self)
        #expect(numbering.contains("w:val=\"bullet\""))
        #expect(numbering.contains("w:val=\"decimal\""))
        // Each numbered list restarts: three of them, the third from 5.
        #expect(numbering.components(separatedBy: "<w:startOverride").count - 1 == 3)
        #expect(numbering.contains("<w:startOverride w:val=\"5\"/>"))

        let rels = String(decoding: files["word/_rels/document.xml.rels"] ?? Data(), as: UTF8.self)
        #expect(rels.contains("Target=\"https://example.com/a?b=1&amp;c=2\" TargetMode=\"External\""))
        let core = String(decoding: files["docProps/core.xml"] ?? Data(), as: UTF8.self)
        #expect(core.contains("<dc:title>Quarterly Report</dc:title>"))
        let styles = String(decoding: files["word/styles.xml"] ?? Data(), as: UTF8.self)
        for style in ["Normal", "Title", "Heading1", "Heading6", "SourceCode", "Quote", "ListParagraph", "DocumentTable", "Hyperlink"] {
            #expect(styles.contains("w:styleId=\"\(style)\""), "Missing style \(style)")
        }

        #if os(macOS)
        let folder = Self.outputFolder
        let url = folder.appendingPathComponent(DocumentExport.fileName("Quarterly Report", ext: "docx"))
        try data.write(to: url)
        try String(decoding: files["word/document.xml"] ?? Data(), as: UTF8.self)
            .write(to: folder.appendingPathComponent("document.xml"), atomically: true, encoding: .utf8)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-tq", url.path]
        unzip.standardOutput = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        #endif
    }

    // MARK: - PDF

    @Test func pdfHasPagesWithTheText() async throws {
        var long = Self.sample
        for n in 1...40 {
            long += "\n\n## Section \(n)\n\nParagraph \(n) talks about pineapples and harbours at some length, "
                + "so the document runs over several pages of US Letter paper when printed."
        }
        let data = try await DocumentExport.pdf(title: "Long Report", markdown: long)
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount > 1)
        let page = try #require(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        #expect(abs(bounds.width - 612) < 1 && abs(bounds.height - 792) < 1)
        let first = page.string ?? ""
        #expect(first.contains("Quarterly Report"))
        #expect(first.contains("bold"))
        let last = document.page(at: document.pageCount - 1)?.string ?? ""
        #expect(last.contains("pineapples"))
        #if os(macOS)
        try data.write(to: Self.outputFolder.appendingPathComponent("Long Report.pdf"))
        try DocumentExport.html(title: "Quarterly Report", markdown: Self.sample)
            .write(to: Self.outputFolder.appendingPathComponent("Quarterly Report.html"), atomically: true, encoding: .utf8)
        #endif
    }

    /// Browsers drop tabs and newlines inside a URL and leading control characters and spaces, so those
    /// can't hide a script URL from the export's filter.
    @Test func scriptLinksAreDroppedHoweverTheyAreSpelled() {
        for url in ["javascript:alert(1)", "JavaScript:alert(1)", "java\tscript:alert(1)",
                    "\u{01}javascript:alert(1)", "vb\tscript:x", "jav\rascript:alert(1)"] {
            let html = DocumentExport.html(title: "T", markdown: "[x](\(url)) ![i](\(url))")
            // Every link and image address, as a browser would read it.
            let addresses = html.matches(of: /(?:href|src)="([^"]*)"/).map {
                String($0.1).filter { !"\t\n\r".contains($0) }.trimmingCharacters(in: .whitespaces).lowercased()
            }
            #expect(!addresses.contains { $0.contains("script:") }, "\(url.debugDescription): \(addresses)")
        }
        #expect(DocumentExport.html(title: "T", markdown: "[x](https://example.com/a?b=c)").contains("href=\"https://example.com/a?b=c\""))
    }

    // MARK: - File names

    @Test func fileNamesAreSafe() {
        #expect(DocumentExport.fileName("Quarterly Report", ext: "pdf") == "Quarterly Report.pdf")
        #expect(DocumentExport.fileName("a/b:c*d?\"e\"<f>|g\\h", ext: "docx") == "a b c d e f g h.docx")
        #expect(DocumentExport.fileName("   ", ext: "html") == "Untitled.html")
        #expect(DocumentExport.fileName("", ext: ".md") == "Untitled.md")
        #expect(DocumentExport.fileName("..hidden.", ext: "pdf") == "hidden.pdf")
        #expect(DocumentExport.fileName("Line\nbreak\ttab", ext: "pdf") == "Line break tab.pdf")
        let long = DocumentExport.fileName(String(repeating: "word ", count: 40), ext: "pdf")
        #expect(long.count <= 84)
        #expect(long.hasSuffix("word.pdf"))
    }

    #if os(macOS)
    static var outputFolder: URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("linda-exports")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    #endif
}

/// Reads the stored (uncompressed) entries of a ZIP archive from its central directory.
enum ZipReader {
    struct Malformed: Error {}

    static func entries(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 22 else { throw Malformed() }
        guard let end = stride(from: bytes.count - 22, through: 0, by: -1).first(where: { u32($0) == 0x06054b50 })
        else { throw Malformed() }
        let count = u16(end + 10)
        var at = u32(end + 16)
        var files: [String: Data] = [:]
        for _ in 0..<count {
            guard at + 46 <= bytes.count, u32(at) == 0x02014b50 else { throw Malformed() }
            let method = u16(at + 10)
            let crc = UInt32(u32(at + 16))
            let size = u32(at + 20)
            let nameLength = u16(at + 28), extra = u16(at + 30), comment = u16(at + 32)
            let local = u32(at + 42)
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            guard method == 0, u32(local) == 0x04034b50 else { throw Malformed() }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            let contents = Data(bytes[start..<(start + size)])
            guard ZipWriter.crc32(contents) == crc else { throw Malformed() }
            files[name] = contents
            at += 46 + nameLength + extra + comment
        }
        return files
    }
}
