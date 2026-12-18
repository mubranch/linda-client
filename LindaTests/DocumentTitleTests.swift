import Foundation
import Testing
@testable import Linda

@Suite struct DocumentTitleTests {
    @Test func deckTitleFollowsFirstSlide() {
        let old = "# Bicycles\nA short history\n\n---\n\n# Early days\n- Wood"
        let new = "# Bikes Through Time\nA short history\n\n---\n\n# Early days\n- Wood"
        #expect(DocumentTitle.afterEdit(current: "Bicycles", old: old, new: new, kind: .slides) == "Bikes Through Time")
    }

    @Test func modelChosenTitleIsKept() {
        let old = "# Bicycles\n\n---\n\n# Early days"
        let new = "# Bikes\n\n---\n\n# Early days"
        #expect(DocumentTitle.afterEdit(current: "A Short History of the Bicycle", old: old, new: new, kind: .slides)
                == "A Short History of the Bicycle")
    }

    @Test func documentTitleFollowsFrontMatterOrHeading() {
        #expect(DocumentTitle.afterEdit(current: "Q3 Report", old: "# Q3 Report\n\nText", new: "# Q3 **Operating** Report\n\nText",
                                        kind: .document) == "Q3 Operating Report")
        #expect(DocumentTitle.afterEdit(current: "Memo", old: "---\ntitle: Memo\n---\n# Body", new: "---\ntitle: Board memo\n---\n# Body",
                                        kind: .document) == "Board memo")
    }

    @Test func removedTitleKeepsCurrent() {
        #expect(DocumentTitle.afterEdit(current: "Notes", old: "# Notes\n\nText", new: "Text only", kind: .document) == "Notes")
    }

    @Test func singleLineBreaksStayOnTheirOwnLines() {
        let page = DocumentPage.parse("To: Board\nFrom: Finance\nDate: Today")
        guard case .paragraph(let text)? = page.blocks.first?.kind else { Issue.record("no paragraph"); return }
        #expect(text.text == "To: Board\nFrom: Finance\nDate: Today")
    }
}
