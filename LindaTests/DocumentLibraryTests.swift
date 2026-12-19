import Foundation
import Testing
@testable import Linda

/// Documents the model writes with the documents tool: reading streamed arguments, building versions
/// from the calls on a branch, the person's edits in between, and what the model is told about them.
@MainActor
struct DocumentLibraryTests {
    private func args(_ fields: [String: String]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), encoding: .utf8)!
    }

    private func call(_ id: String, _ name: String, _ fields: [String: String], status: String = "completed") -> JSONValue {
        ["type": "function_call", "call_id": .string(id), "name": .string(name),
         "arguments": .string(args(fields)), "status": .string(status)]
    }

    private func reply(_ id: String, _ items: [JSONValue], done: Bool = true) -> ChatMessage {
        ChatMessage(json: ["id": .string(id), "role": "assistant", "content": "", "output": .array(items), "done": .bool(done)])!
    }

    private let user = ChatMessage(json: ["id": "u1", "role": "user", "content": "Write it"])!

    // MARK: Streamed arguments

    @Test func partialJSONReadsFieldsAsTheyArrive() {
        let full = ##"{"id": "plan", "title": "Q\"3\" plan", "content": "# Plan\nLine \u00e9 \ud83d\ude00 end"}"##
        let fields = PartialJSON.fields(full)
        #expect(fields["id"] == .init(value: "plan", complete: true))
        #expect(fields["title"]?.value == #"Q"3" plan"#)
        #expect(fields["content"]?.value == "# Plan\nLine é 😀 end")
        #expect(fields["content"]?.complete == true)

        let cut = String(full.prefix(full.count - 10))
        let partial = PartialJSON.fields(cut)
        #expect(partial["id"]?.complete == true)
        #expect(partial["content"]?.complete == false)
        #expect(partial["content"]?.value.hasPrefix("# Plan\nLine") == true)
        // An escape cut in half drops only that escape.
        #expect(PartialJSON.fields(#"{"content": "a\"#)["content"]?.value == "a")
        #expect(PartialJSON.fields(#"{"n": 3, "list": [1, {"x": "y"}], "content": "ok"}"#)["content"]?.value == "ok")
        #expect(PartialJSON.fields("").isEmpty)
    }

    // MARK: Versions

    @Test func createEditRewriteMakeVersions() {
        let path = [user, reply("a1", [
            call("c1", "create_document", ["id": "plan", "title": "Plan", "kind": "document", "content": "# Plan\n\nAlpha beta.\n"]),
            call("c2", "edit_document", ["id": "plan", "old_text": "Alpha", "new_text": "Gamma"]),
            call("c3", "linda_documents_rewrite_document", ["id": "plan", "content": "# New\n", "title": "New plan"]),
            call("c4", "edit_document", ["id": "plan", "old_text": "missing", "new_text": "x"]),
        ])]
        let docs = DocumentLibrary.build(path: path, edits: [])
        #expect(docs.count == 1)
        let doc = docs[0]
        #expect(doc.versions.map(\.number) == [1, 2, 3, 4])
        #expect(doc.versions[1].content == "# Plan\n\nGamma beta.\n")
        #expect(doc.versions[2].title == "New plan")
        #expect(doc.versions[3].failure != nil)
        #expect(doc.versions[3].content == "# New\n")
        #expect(doc.kind == .document)
    }

    /// A restyle whose quoted front matter isn't the deck's (it remembered a theme the deck never named) puts
    /// its new front matter in place of the deck's, or on top when there was none, instead of failing.
    @Test func frontMatterEditFromMemoryApplies() {
        let deck = "# Home Lab\nA plan\n\n---\n\n# Goals\n- One"
        let restyle = ["id": "lab", "old_text": "---\ntheme: midnight\naccent: \"#F59E0B\"\n---",
                       "new_text": "---\ntheme: mono\naccent: \"#2563EB\"\n---"]
        let docs = DocumentLibrary.build(path: [user, reply("a1", [
            call("c1", "create_document", ["id": "lab", "title": "Lab", "kind": "slides", "content": deck]),
            call("c2", "edit_document", restyle),
            call("c3", "edit_document", ["id": "lab", "old_text": "---\ntheme: paper\n---", "new_text": "---\ntheme: forest\n---"]),
        ])], edits: [])
        let versions = docs[0].versions
        #expect(versions[1].failure == nil)
        #expect(versions[1].content == "---\ntheme: mono\naccent: \"#2563EB\"\n---\n\n" + deck)
        #expect(SlideDeck.parse(versions[1].content).slides.count == 2)
        #expect(versions[2].failure == nil)
        #expect(versions[2].content == "---\ntheme: forest\n---\n\n" + deck)
        // A passage that isn't front matter still fails when it isn't there.
        #expect(DocumentEditing.replacingFrontMatter(old: "# Nope", new: "# Yes", in: deck) == nil)
    }

    /// A title with ">" or a quote stays inside its attribute, so the tool still reads which version the model was shown.
    @Test func contextEscapesTheTitle() throws {
        let docs = DocumentLibrary.build(path: [user, reply("a1", [
            call("c1", "create_document", ["id": "plan", "title": "Q3 -> Q4 \"final\"", "kind": "document", "content": "# Plan"]),
        ])], edits: [])
        let context = try #require(DocumentTool.context(docs, viewing: nil))
        #expect(context.contains(#"title="Q3 -&gt; Q4 &quot;final&quot;""#))
        // What LindaArtifacts.py's _context_versions matches.
        let regex = try Regex(#"<(?:current-)?document\s+id="([^"]+)"[^>]*?version_id="([^"]+)""#)
        #expect(context.contains(regex))
    }

    /// The model is told a deck's exact front matter, or that it has none, so it doesn't quote one from memory.
    @Test func contextStatesTheFrontMatter() {
        let plain = DocumentLibrary.build(path: [user, reply("a1", [
            call("c1", "create_document", ["id": "lab", "title": "Lab", "kind": "slides", "content": "# Lab\n\n---\n\n# Two"]),
        ])], edits: [])
        #expect(DocumentTool.context(plain, viewing: nil)?.contains("it has no front matter") == true)
        let themed = DocumentLibrary.build(path: [user, reply("a1", [
            call("c1", "create_document", ["id": "lab", "title": "Lab", "kind": "slides", "content": "---\ntheme: ocean\n---\n# Lab"]),
        ])], edits: [])
        #expect(DocumentTool.context(themed, viewing: nil)?.contains("its front matter is exactly:\n---\ntheme: ocean\n---") == true)
    }

    @Test func streamingCallShowsPartialContent() {
        let streaming: JSONValue = ["type": "function_call", "call_id": "c1", "name": "create_document", "status": "in_progress",
                                    "arguments": ##"{"id": "deck", "title": "Deck", "kind": "slides", "content": "# One\n\n---\n# Tw"##]
        let docs = DocumentLibrary.build(path: [user, reply("a1", [streaming], done: false)], edits: [])
        #expect(docs.first?.kind == .slides)
        #expect(docs.first?.latest.streaming == true)
        #expect(docs.first?.latest.content == "# One\n\n---\n# Tw")
        // Without its id finished there is nothing to show yet.
        let early: JSONValue = ["type": "function_call", "call_id": "c1", "name": "create_document", "status": "in_progress",
                                "arguments": #"{"id": "de"#]
        #expect(DocumentLibrary.build(path: [user, reply("a1", [early], done: false)], edits: []).isEmpty)
    }

    @Test func editAppliesWithLooseWhitespace() {
        let content = "Line one\nLine   two here\n"
        let range = DocumentEditing.range(of: "Line two\nhere", in: content)
        #expect(range.map { String(content[$0]) } == "Line   two here")
    }

    @Test func personEditsFollowTheirVersion() {
        let path = [user,
                    reply("a1", [call("c1", "create_document", ["id": "plan", "title": "Plan", "kind": "document", "content": "One two"])]),
                    ChatMessage(json: ["id": "u2", "role": "user", "content": "Change it"])!,
                    reply("a2", [call("c2", "edit_document", ["id": "plan", "old_text": "three", "new_text": "four"])])]
        let edit = PersonDocumentEdit(id: "e1", documentId: "plan", basedOn: "c1", title: "Plan", content: "One two three", date: 10)
        let doc = DocumentLibrary.build(path: path, edits: [edit])[0]
        #expect(doc.versions.map(\.id) == ["c1", "e1", "c2"])
        #expect(doc.versions[1].byPerson)
        // The model's edit applies to the person's version.
        #expect(doc.latest.content == "One two four")
        // An edit made from a version not on this branch doesn't show.
        let other = PersonDocumentEdit(id: "e2", documentId: "plan", basedOn: "elsewhere", title: "", content: "x", date: 11)
        #expect(DocumentLibrary.build(path: path, edits: [other])[0].versions.count == 2)
    }

    @Test func personEditsRoundTripThroughJSON() {
        let edit = PersonDocumentEdit(id: "e1", documentId: "plan", basedOn: "c1", title: "Plan", content: "Text", date: 12)
        #expect(PersonDocumentEdit.list(from: .array([edit.json])) == [edit])
    }

    // MARK: What the model is told

    @Test func contextIncludesTextOnlyWhenHistoryDoesNotShowIt() {
        let created = [user, reply("a1", [call("c1", "create_document", ["id": "plan", "title": "Plan", "kind": "document", "content": "Body"])])]
        let plain = DocumentTool.context(DocumentLibrary.build(path: created, edits: []), viewing: nil)!
        #expect(plain.contains(#"<document id="plan" kind="document" title="Plan" version="1" version_id="c1" />"#))
        #expect(!plain.contains("Body"))

        let edit = PersonDocumentEdit(id: "e1", documentId: "plan", basedOn: "c1", title: "Plan", content: "Edited body", date: 1)
        let edited = DocumentTool.context(DocumentLibrary.build(path: created, edits: [edit]), viewing: "plan")!
        #expect(edited.contains("Edited body"))
        #expect(edited.contains(#"last_edited_by="user""#))
        #expect(edited.contains(#"open_in_panel="true""#))
        #expect(DocumentTool.context([], viewing: nil) == nil)
    }

    /// Edits to one document in a row are one card, of the last edit, counting them; another document's edit
    /// or a create starts a card of its own.
    @Test func editsInARowAreOneCard() {
        var output: [JSONValue] = []
        for i in 1...3 {
            output.append(call("e\(i)", "edit_document", ["id": "plan", "old_text": "a", "new_text": "b"]))
            output.append(["type": "function_call_output", "call_id": .string("e\(i)"), "output": "Edited"])
        }
        output.append(call("o1", "edit_document", ["id": "other", "old_text": "a", "new_text": "b"]))
        let segments = OutputSegment.split(output)
        #expect(segments.count == 2)
        guard case .item(_, let first) = segments[0].kind else { Issue.record("not a row"); return }
        #expect(first["call_id"]?.string == "e3")
        #expect(first["_edits"]?.int == 3)
    }

    /// Open WebUI's manage_canvas is an ordinary tool call: it stays among the steps, with no card of its own.
    @Test func canvasCallsAreOrdinarySteps() {
        let created: JSONValue = ["type": "function_call", "name": "manage_canvas", "call_id": "k1",
                                  "arguments": #"{"method":"create","title":"Icons"}"#]
        let createdOut: JSONValue = ["type": "function_call_output", "call_id": "k1", "output": #"{"status":"success","id":"cv1","title":"Icons","applied":[]}"#]
        let segments = OutputSegment.split([created, createdOut])
        #expect(segments.count == 1)
        guard case .steps(let items) = segments[0].kind else { Issue.record("not steps"); return }
        #expect(items.count == 2)
    }

    @Test func toolNamesAndCards() {
        #expect(DocumentTool.operation(of: "create_document") == .create)
        #expect(DocumentTool.operation(of: "linda_documents_edit_document") == .edit)
        #expect(DocumentTool.operation(of: "documents") == nil)
        let item = call("c1", "rewrite_document", ["id": "x", "content": "y"])
        #expect(DocumentTool.isCall(item))
        // Document calls get their own row, with their output kept out of the steps.
        let output: JSONValue = ["type": "function_call_output", "call_id": "c1", "output": "Rewrote"]
        let segments = OutputSegment.split([item, output])
        #expect(segments.count == 1)
        if case .item(_, let shown) = segments[0].kind { #expect(DocumentTool.isCall(shown)) } else { Issue.record("not a row") }
    }

    // MARK: Documents written in the reply

    /// A ">" inside a quoted attribute doesn't end the tag.
    @Test func aGreaterThanInATitleStaysInTheTitle() {
        let pieces = DocumentTags.pieces("<document id=\"m\" kind=\"document\" title=\"Plan: v1 -> v2\">\n# Plan\n</document>")
        guard case .document(let block) = pieces.first else { Issue.record("no block"); return }
        #expect(block.attributes["title"] == "Plan: v1 -> v2")
        #expect(block.content == "# Plan")
    }

    /// A self-closing `<document … />` (how the model is shown its documents) is a mention, not a block that
    /// swallows the rest of the reply.
    @Test func aSelfClosingTagIsText() {
        let pieces = DocumentTags.pieces("See <document id=\"m\" />.\n<document id=\"m\" kind=\"document\" title=\"M\" />\nThe rest of the answer.")
        #expect(!pieces.contains { if case .document = $0 { true } else { false } })
    }

    @Test func tagBlocksSplitTheText() {
        let text = "Here it is.\n\n<document id=\"tides\" kind=\"document\" title=\"How Tides Work\">\n# Tides\n\nThe moon.\n</document>\n\nWant changes?"
        let pieces = DocumentTags.pieces(text)
        #expect(pieces.count == 3)
        guard case .document(let block) = pieces[1] else { Issue.record("no block"); return }
        #expect(block.attributes == ["id": "tides", "kind": "document", "title": "How Tides Work"])
        #expect(block.content == "# Tides\n\nThe moon.")
        #expect(block.closed)
        // Inside a code fence it's text.
        #expect(!DocumentTags.has("```\n<document id=\"x\">\n```"))
        // Still streaming: open, no close yet; the opening tag not finished yet.
        guard case .document(let open) = DocumentTags.pieces("<document id=\"a\" kind=\"slides\" title=\"A\">\n# One\n---\n# Tw").last
        else { Issue.record("no open block"); return }
        #expect(!open.closed && open.opened && open.content == "# One\n---\n# Tw")
        guard case .document(let partial) = DocumentTags.pieces("<document id=\"ab").last else { Issue.record("no partial"); return }
        #expect(!partial.opened)
    }

    @Test func tagBlocksBecomeDocuments() {
        let first = ChatMessage(json: ["id": "a1", "role": "assistant", "done": true,
                                       "content": "<document id=\"deck\" kind=\"slides\" title=\"Deck\">\n# One\n</document>\nDone."])!
        let items = first.displayOutput
        #expect(items.count == 2)
        #expect(DocumentTool.isCall(items[0]))
        let streaming = ChatMessage(json: ["id": "a2", "role": "assistant", "done": false,
                                           "content": "<document id=\"deck\" kind=\"slides\" title=\"Deck v2\">\n# One\n---\n# Two"])!
        let docs = DocumentLibrary.build(path: [user, first, streaming], edits: [])
        #expect(docs.count == 1)
        #expect(docs[0].kind == .slides)
        #expect(docs[0].versions.count == 2)
        #expect(docs[0].latest.streaming)
        #expect(docs[0].latest.title == "Deck v2")
        #expect(docs[0].latest.content == "# One\n---\n# Two")
        // A half-written opening tag shows nothing yet.
        let early = ChatMessage(json: ["id": "a3", "role": "assistant", "done": false, "content": "Sure.\n<document id=\"ne"])!
        #expect(DocumentLibrary.build(path: [user, early], edits: []).isEmpty)
    }
}
