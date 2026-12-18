import Foundation
import Testing
@testable import Linda

/// Editing a document on its rendered page: every text knows where it came from in the Markdown, and each
/// kind of edit rewrites just that text, keeping the markers around it.
@MainActor
struct DocumentEditingTests {
    static let sample = """
    ---
    theme: report
    cover: true
    title: Plan
    subtitle: For Q3
    ---
    # Heading One

    A paragraph that runs
    over two lines.

    - First item
    - Second item
      - Nested item
    - [ ] Open task

    3. Third
    4. Fourth

    > [!NOTE] Heads up
    > Callout text
    > continues here.
    >
    > Second callout paragraph.

    | Name | Count |
    |:--|--:|
    | Apples | 3 |
    | Pears |  |

    ```swift
    let a = 1
    let b = 2
    ```

    ## Last heading ##
    """

    static func slice(_ markdown: String, _ range: Range<Int>) -> String { SlideMarkdownEdit.text(markdown, range) ?? "<out of range>" }

    func blockIndex(_ page: DocumentPage, where match: (DocBlock.Kind) -> Bool) -> Int {
        page.blocks.firstIndex { match($0.kind) } ?? -1
    }

    // MARK: Source ranges

    @Test func everyTextMapsToItsExactSpan() throws {
        let md = Self.sample
        let page = DocumentPage.parse(md)
        for element in DocumentEditSession(markdown: md).order {
            let source = try #require(DocMarkdownEdit.source(of: element, in: page), "\(element)")
            let raw = Self.slice(md, source.range)
            switch element {
            case .cover: #expect(raw == source.text)
            default:
                // The span holds the text, with only the markers between its lines around it.
                let collapsed = raw.replacingOccurrences(of: "\n> ", with: " ").replacingOccurrences(of: "\n", with: " ")
                if !DocMarkdownEdit.isCode(element, in: page) {
                    #expect(collapsed == source.text.replacingOccurrences(of: "\n", with: " "), "\(element)")
                }
            }
        }
        #expect(DocMarkdownEdit.text(of: .block(0), in: page) == "Heading One")
        #expect(DocMarkdownEdit.text(of: .block(1), in: page) == "A paragraph that runs\nover two lines.")
        let last = page.blocks.count - 1
        #expect(DocMarkdownEdit.text(of: .block(last), in: page) == "Last heading")
        let code = blockIndex(page) { if case .code = $0 { true } else { false } }
        #expect(DocMarkdownEdit.text(of: .block(code), in: page) == "let a = 1\nlet b = 2")
        let nested = blockIndex(page) { if case .item(let item) = $0 { item.text.text == "Nested item" } else { false } }
        #expect(page.blocks[nested].level == 1)
        let task = blockIndex(page) { if case .item(let item) = $0 { item.checked == false } else { false } }
        #expect(DocMarkdownEdit.text(of: .block(task), in: page) == "Open task")
        let quote = blockIndex(page) { if case .quote = $0 { true } else { false } }
        #expect(DocMarkdownEdit.text(of: .calloutTitle(quote), in: page) == "Heads up")
        #expect(DocMarkdownEdit.text(of: .quote(quote, 0), in: page) == "Callout text\ncontinues here.")
        #expect(DocMarkdownEdit.text(of: .quote(quote, 1), in: page) == "Second callout paragraph.")
        let table = blockIndex(page) { if case .table = $0 { true } else { false } }
        #expect(DocMarkdownEdit.text(of: .cell(table, row: 0, column: 1), in: page) == "Count")
        #expect(DocMarkdownEdit.text(of: .cell(table, row: 2, column: 1), in: page) == "")
        #expect(DocMarkdownEdit.text(of: .cover(.subtitle), in: page) == "For Q3")
    }

    @Test func windowsLineEndingsCountAsOne() {
        let page = DocumentPage.parse("# A\r\n\r\nText here.\r\n")
        let md = SlideDeckParser.normalized("# A\r\n\r\nText here.\r\n")
        #expect(DocMarkdownEdit.source(of: .block(1), in: page).map { Self.slice(md, $0.range) } == "Text here.")
    }

    // MARK: Each kind of edit

    func edit(_ md: String, _ element: DocElement, _ text: String) -> String {
        DocMarkdownEdit.replacing(element, in: DocumentPage.parse(md), of: SlideDeckParser.normalized(md), with: text) ?? "<nil>"
    }

    @Test func headingsAndParagraphsKeepTheirMarkers() {
        #expect(edit("## Old ##\n\nText", .block(0), "New\nline") == "## New line ##\n\nText")
        #expect(edit("# A\n\nOne\ntwo", .block(1), "Changed *text*") == "# A\n\nChanged *text*")
        // A line break typed in a paragraph is a hard break.
        #expect(edit("Para", .block(0), "One\nTwo") == "One\\\nTwo")
        // An emptied paragraph takes its block with it.
        #expect(edit("# A\n\nGone\n\nKept", .block(1), "  ") == "# A\n\nKept")
        #expect(edit("# A\n\nLast", .block(1), "") == "# A\n")
        #expect(edit("Same", .block(0), "Same") == "Same")
    }

    @Test func itemsCellsQuotesCodeAndCoverKeepTheirMarkers() {
        #expect(edit("- One\n- Two", .block(1), "Deux") == "- One\n- Deux")
        #expect(edit("1. One\n   more\n2. Two", .block(0), "Uno\nsecond") == "1. Uno\\\n   second\n2. Two")
        #expect(edit("- [x] Done", .block(0), "Finished") == "- [x] Finished")
        #expect(edit("| A | B |\n|---|---|\n| 1 | 2 |", .cell(0, row: 1, column: 1), "x|y") == "| A | B |\n|---|---|\n| 1 | x\\|y |")
        #expect(edit("| A | B |\n|---|---|\n| 1 |  |", .cell(0, row: 1, column: 1), "new") == "| A | B |\n|---|---|\n| 1 | new |")
        #expect(edit("> Quoted\n> text", .quote(0, 0), "One\nTwo") == "> One\\\n> Two")
        #expect(edit("> [!TIP] Old\n> Body", .calloutTitle(0), "New title") == "> [!TIP] New title\n> Body")
        #expect(edit("> [!TIP]\n> Body", .quote(0, 0), "New body") == "> [!TIP]\n> New body")
        #expect(edit("```\na\n```", .block(0), "x\ny\n") == "```\nx\ny\n```")
        #expect(edit("- item\n\n  ```\n  a\n  ```", .block(1), "b\nc") == "- item\n\n  ```\n  b\n  c\n  ```")
        #expect(edit("```\n```", .block(0), "code") == "```\ncode\n```")
        #expect(edit("---\ncover: true\ntitle: Old\n---\nText", .cover(.title), "New: name") == "---\ncover: true\ntitle: \"New: name\"\n---\nText")
        // A cover whose title is the first heading edits the heading.
        #expect(edit("---\ncover: true\n---\n# Old\n\nText", .cover(.title), "New") == "---\ncover: true\n---\n# New\n\nText")
    }

    @Test func listItemsComeAndGoALineAtATime() throws {
        let md = "3. Three\n4. Four\n\n- [x] Done"
        let page = DocumentPage.parse(md)
        let (added, at) = try #require(DocMarkdownEdit.insertingItem(after: 0, in: page, of: md))
        #expect(added == "3. Three\n4. \n4. Four\n\n- [x] Done")
        #expect(DocMarkdownEdit.block(at: at, in: DocumentPage.parse(added)) == 1)
        let task = try #require(DocMarkdownEdit.insertingItem(after: 2, in: page, of: md)).0
        #expect(task.hasSuffix("- [x] Done\n- [ ] "))
        #expect(DocMarkdownEdit.removingItem(1, in: page, of: md) == "3. Three\n\n- [x] Done")
        #expect(DocMarkdownEdit.togglingTask(2, in: page, of: md) == "3. Three\n4. Four\n\n- [ ] Done")
    }

    @Test func newBlocksAreWrittenAsTheModelWritesThem() throws {
        let md = "# A\n\nText\n- item"
        let page = DocumentPage.parse(md)
        #expect(try #require(DocMarkdownEdit.insertingBlock(.paragraph, text: "New", after: 0, in: page, of: md)).0 == "# A\n\nNew\n\nText\n- item")
        #expect(try #require(DocMarkdownEdit.insertingBlock(.heading, text: "Sub\nhead", after: 2, in: page, of: md)).0 == "# A\n\nText\n- item\n\n## Sub head")
        #expect(try #require(DocMarkdownEdit.insertingBlock(.bullets, text: "One", after: -1, in: page, of: md)).0 == "- One\n\n# A\n\nText\n- item")
        #expect(DocMarkdownEdit.insertingBlock(.paragraph, text: " ", after: 0, in: page, of: md) == nil)
        let fm = "---\ntheme: memo\n---\n"
        #expect(try #require(DocMarkdownEdit.insertingBlock(.paragraph, text: "First", after: -1, in: DocumentPage.parse(fm), of: fm)).0 == fm + "\nFirst\n")
        let two = "One\n\nTwo"
        #expect(try #require(DocMarkdownEdit.insertingBlock(.numbers, text: "Item", after: 0, in: DocumentPage.parse(two), of: two)).0 == "One\n\n1. Item\n\nTwo")
    }

    // MARK: The session

    @Test func aSessionEditsUndoesAndRedoes() {
        let session = DocumentEditSession(markdown: "# Title\n\n- One\n- Two")
        #expect(!session.hasChanges)
        session.begin(.block(1))
        session.draft = "Uno"
        #expect(session.hasChanges && session.canUndo)
        session.submit()  // Return in an item: a new item after it, open
        #expect(session.markdown == "# Title\n\n- Uno\n- \n- Two")
        #expect(session.editing == .block(2) && session.draft.isEmpty)
        #expect(session.deleteEmptyItem())  // Backspace in it: gone, the one before opens
        #expect(session.markdown == "# Title\n\n- Uno\n- Two")
        #expect(session.editing == .block(1))
        session.cancel()
        session.undo()
        #expect(session.markdown == "# Title\n\n- Uno\n- \n- Two")
        session.undo()
        #expect(session.markdown == "# Title\n\n- Uno\n- Two")
        session.undo()
        #expect(session.markdown == "# Title\n\n- One\n- Two" && !session.hasChanges)
        session.redo()
        #expect(session.markdown == "# Title\n\n- Uno\n- Two")
        // Return in an empty item ends the list.
        session.begin(.block(2))
        session.submit()
        session.draft = ""
        session.submit()
        #expect(session.markdown == "# Title\n\n- Uno\n- Two")
    }

    @Test func aSessionAddsBlocksAndMovesWithTab() {
        let session = DocumentEditSession(markdown: "# Title\n\nText")
        session.beginInsert(.bullets, after: 1)
        session.draft = "Point"
        session.submit()
        #expect(session.markdown == "# Title\n\nText\n\n- Point\n- ")
        #expect(session.editing == .block(3))
        session.cancel()
        session.beginInsert(.heading, after: 0)
        session.draft = "Section"
        session.commit()
        #expect(session.markdown.hasPrefix("# Title\n\n## Section\n\nText"))
        session.begin(.block(0))
        session.move(1)
        #expect(session.editing == .block(1))
        session.move(-1)
        #expect(session.editing == .block(0))
        session.toggleTask(0)  // not a task: nothing
        #expect(session.markdown.hasPrefix("# Title"))
    }
}
