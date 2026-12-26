import Testing
@testable import Linda

/// A reply written when Linda had documents and decks still reads: its `<document>` block is shown as the
/// reply's own text.
struct OldDocumentTagsTests {
    @Test func aDocumentReadsAsPartOfTheReply() {
        let reply = "Here it is.\n\n<document id=\"plan\" kind=\"document\" title=\"Lisbon plan\">\n# Lisbon\n\nTake tram 28.\n</document>\n\nWant changes?"
        let plain = OldDocumentTags.plain(reply)
        #expect(!plain.contains("<document") && !plain.contains("</document>"))
        #expect(plain.contains("**Lisbon plan**") && plain.contains("# Lisbon") && plain.contains("Take tram 28."))
        #expect(plain.hasPrefix("Here it is.") && plain.hasSuffix("Want changes?"))
    }

    @Test func anOldDeckIsShownAsCode() {
        let plain = OldDocumentTags.plain("<document id=\"d\" kind=\"slides\" title=\"Tides\">\n<section><h1>Tides</h1></section>\n</document>")
        #expect(plain.contains("**Tides**") && plain.contains("````html\n<section><h1>Tides</h1></section>\n````"))
    }

    @Test func otherTextIsLeftAlone() {
        let code = "```\n<document id=\"a\" title=\"T\">\nx\n</document>\n```"
        #expect(OldDocumentTags.plain(code) == code)
        #expect(OldDocumentTags.plain("No tags, a < b.") == "No tags, a < b.")
    }
}
