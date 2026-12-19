import Foundation
import Testing
@testable import Linda

/// The Linda Artifacts tool: its stored versions and the results that name them, building a chat's documents from
/// them (with the old tool's calls and the person's edits), pending sections, the cards, what the model is told, and
/// the tool's Python itself against a fake Open WebUI chat.
@MainActor
struct ArtifactToolTests {
    private func call(_ id: String, _ name: String, _ fields: [String: Any], status: String = "completed") -> JSONValue {
        let args = String(data: try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), encoding: .utf8)!
        return ["type": "function_call", "call_id": .string(id), "name": .string(name), "arguments": .string(args), "status": .string(status)]
    }

    private func output(_ id: String, _ text: String) -> JSONValue {
        ["type": "function_call_output", "call_id": .string(id), "output": .array([["type": "input_text", "text": .string(text)]])]
    }

    private func reply(_ id: String, _ items: [JSONValue], done: Bool = true) -> ChatMessage {
        ChatMessage(json: ["id": .string(id), "role": "assistant", "content": "", "output": .array(items), "done": .bool(done)])!
    }

    private let user = ChatMessage(json: ["id": "u1", "role": "user", "content": "Write it"])!

    private func record(_ id: String, doc: String, kind: String = "document", title: String = "Plan", content: String,
                        message: String, op: String, basedOn: String? = nil) -> JSONValue {
        var object: [String: JSONValue] = ["id": .string(id), "doc": .string(doc), "kind": .string(kind), "title": .string(title),
                                           "content": .string(content), "message": .string(message), "op": .string(op),
                                           "date": 1, "summary": "x"]
        if let basedOn { object["based_on"] = .string(basedOn) }
        return .object(object)
    }

    // MARK: Store and results

    @Test func storeReadsVersionsAndResultsNameThem() {
        let store = ArtifactStore(json: ["version": 1, "versions": [
            record("av-0000000001", doc: "plan", content: "# Plan\n", message: "a1", op: "create_document"),
            ["id": "broken"],
        ]])
        #expect(store.versions.count == 1)
        #expect(store.versions["av-0000000001"]?.kind == .document)
        #expect(ArtifactStore.marker(in: "Replaced section \"Goals\" of \"plan\" (version 2).\n[artifact av-00ff12ab34]") == .version("av-00ff12ab34"))
        #expect(ArtifactStore.marker(in: "Not applied: no such passage.\n[artifact unchanged]") == .unchanged)
        #expect(ArtifactStore.marker(in: "Edited \"plan\".") == nil)
        #expect(ArtifactStore.readable("Done.\n[artifact av-0a]") == "Done.")
        let items = [call("c1", "replace_section", ["id": "plan"]), output("c1", "Done.\n[artifact av-0a]")]
        #expect(ArtifactStore.output(of: items[0], in: items) == "Done.\n[artifact av-0a]")
    }

    @Test func storeMergeKeepsVersionsFromEvents() {
        var fromEvent = ArtifactStore()
        fromEvent.merge(ArtifactRecord(json: record("av-2", doc: "plan", content: "B", message: "a1", op: "edit_document"))!)
        let loaded = ArtifactStore(json: ["versions": [record("av-1", doc: "plan", content: "A", message: "a1", op: "create_document")]])
        #expect(Set(loaded.merging(fromEvent).versions.keys) == ["av-1", "av-2"])
    }

    // MARK: Building documents

    /// A document written in tags, changed by the tool (versions from the store, in call order), a call that changed
    /// nothing, and a person's edit of a stored version.
    @Test func storedVersionsFollowTheirCalls() {
        let tagged = ChatMessage(json: ["id": "a1", "role": "assistant", "done": true,
                                        "content": "<document id=\"plan\" kind=\"document\" title=\"Plan\">\n# Plan\n\n## Goals\n\nShip.\n</document>"])!
        let user2 = ChatMessage(json: ["id": "u2", "role": "user", "content": "Change it"])!
        let a2 = reply("a2", [
            call("c1", "replace_section", ["id": "plan", "section": "Goals", "content": "Ship in May."]),
            output("c1", "Replaced.\n[artifact av-0000000001]"),
            call("c2", "edit_document", ["id": "plan", "old_text": "missing", "new_text": "x"]),
            output("c2", "Not applied: \"missing\" isn't in plan.\n[artifact unchanged]"),
            call("c3", "linda_documents_insert_section", ["id": "plan", "content": "## Risks\n\nTime."]),
            output("c3", "Added.\n[artifact av-0000000002]"),
        ])
        let store = ArtifactStore(json: ["versions": [
            record("av-0000000001", doc: "plan", content: "# Plan\n\n## Goals\n\nShip in May.\n", message: "a2", op: "replace_section"),
            record("av-0000000002", doc: "plan", content: "# Plan\n\n## Goals\n\nShip in May.\n\n## Risks\n\nTime.\n", message: "a2", op: "insert_section"),
        ]])
        let edit = PersonDocumentEdit(id: "e1", documentId: "plan", basedOn: "av-0000000001", title: "Plan",
                                      content: "# Plan\n\n## Goals\n\nShip in June.\n", date: 5)
        let doc = DocumentLibrary.build(path: [user, tagged, user2, a2], edits: [edit], store: store)[0]
        #expect(doc.versions.map(\.id) == ["a1-document-0", "av-0000000001", "e1", "av-0000000002"])
        #expect(doc.versions[1].source == .model(.replaceSection))
        #expect(doc.versions[1].callId == "c1")
        #expect(doc.version("c3").id == "av-0000000002")
        #expect(doc.latest.content.hasSuffix("## Risks\n\nTime.\n"))
    }

    /// A running call of the tool shows the document being written, with the text it had; once the reply is done
    /// a version that hasn't arrived yet adds nothing, and the chat knows to fetch it.
    @Test func runningAndMissingVersions() {
        let created = reply("a1", [call("c0", "create_document", ["id": "plan", "title": "Plan", "kind": "document", "content": "# Plan\n"]),
                                   output("c0", "Created \"plan\".")])
        let running = reply("a2", [call("c1", "replace_section", ["id": "plan", "section": "Plan", "content": "x"], status: "in_progress")], done: false)
        let docs = DocumentLibrary.build(path: [user, created, running], edits: [])
        #expect(docs[0].versions.count == 2)
        #expect(docs[0].latest.streaming)
        #expect(docs[0].latest.content == "# Plan\n")

        let finished = reply("a2", [call("c1", "replace_section", ["id": "plan", "section": "Plan", "content": "x"]),
                                    output("c1", "Done.\n[artifact av-00000000aa]")])
        #expect(DocumentLibrary.build(path: [user, created, finished], edits: [])[0].versions.count == 1)
        #expect(ArtifactStore().missing(on: [user, created, finished]) == ["av-00000000aa"])
    }

    /// The old Linda Documents tool's calls, whose results have no marker, are still applied here.
    @Test func oldToolCallsStillApply() {
        let path = [user, reply("a1", [
            call("c1", "create_document", ["id": "plan", "title": "Plan", "kind": "document", "content": "Alpha beta"]),
            output("c1", "Created"),
            call("c2", "edit_document", ["id": "plan", "old_text": "Alpha", "new_text": "Gamma"]),
            output("c2", "Edited"),
        ])]
        let doc = DocumentLibrary.build(path: path, edits: [])[0]
        #expect(doc.latest.content == "Gamma beta")
    }

    @Test func createDeckMakesASlidesDocumentWithASluggedId() {
        let html = "---\ntitle: Q3\n---\n<section class=\"slide\"><h1>Hi</h1></section>\n"
        let path = [user, reply("a1", [call("c1", "create_deck", ["id": "Q3 Deck", "title": "Q3", "html": html]),
                                       output("c1", "Created.\n[artifact av-0000000003]")])]
        let store = ArtifactStore(json: ["versions": [record("av-0000000003", doc: "q3-deck", kind: "slides", title: "Q3",
                                                              content: html, message: "a1", op: "create_deck")]])
        let doc = DocumentLibrary.build(path: path, edits: [], store: store)[0]
        #expect(doc.id == "q3-deck")
        #expect(doc.kind == .slides)
        #expect(DocumentLibrary.slug("Café Plan  2") == "cafe-plan-2")
        // As LindaArtifacts.py's _slug (NFKD, then what isn't ASCII dropped): ids the tool makes match.
        #expect(DocumentLibrary.slug("café–menu") == "cafemenu")
        #expect(DocumentLibrary.slug("Straße Plan") == "strae-plan")
        #expect(DocumentLibrary.slug("ﬁnal Ⅳ") == "final-iv")
        #expect(DocumentLibrary.slug("日本 plan") == "plan")
    }

    @Test func convertedDecksAreLindasOwnVersions() {
        let edit = PersonDocumentEdit(id: "e1", documentId: "d", basedOn: "c1", title: "D", content: "html", date: 1, origin: "converted")
        #expect(PersonDocumentEdit.list(from: .array([edit.json])) == [edit])
        let path = [user, reply("a1", [call("c1", "create_document", ["id": "d", "title": "D", "kind": "slides", "content": "# One"]),
                                       output("c1", "Created")])]
        #expect(DocumentLibrary.build(path: path, edits: [edit])[0].latest.source == .converted)
    }

    // MARK: Pending sections

    @Test func pendingSectionsAreFoundAndDrawn() {
        let text = "# Report\n\n## Summary\n\n<!-- pending: the gist -->\n\n## Details\n\nDone.\n\n```\n## Code\n<!-- pending: no -->\n```\n"
        #expect(DocumentSections.pending(in: text) == ["Summary"])
        #expect(DocumentSections.pendingIntent(" pending: the gist ") == "the gist")
        #expect(DocumentSections.pendingIntent(" page-break ") == nil)
        let page = DocumentPage.parse(text)
        #expect(page.blocks.contains { if case .pending("the gist") = $0.kind { true } else { false } })
    }

    // MARK: Cards and what the model is told

    @Test func sectionAndSlideEditsInARowAreOneCard() {
        let a = call("c1", "replace_section", ["id": "plan", "section": "A", "content": "x"])
        let b = call("c2", "insert_section", ["id": "plan", "content": "## B"])
        let other = call("c3", "replace_section", ["id": "other", "section": "A", "content": "x"])
        let deck = call("c4", "create_deck", ["id": "plan", "title": "x", "html": "x"])
        #expect(OutputSegment.mergedDocumentEdit(a, b)?["_edits"]?.int == 2)
        #expect(OutputSegment.mergedDocumentEdit(a, other) == nil)
        #expect(OutputSegment.mergedDocumentEdit(a, deck) == nil)
    }

    @Test func toolFunctionsAreKnown() {
        #expect(DocumentTool.operation(of: "linda_documents_move_slide") == .moveSlide)
        #expect(DocumentTool.isToolName("read_document"))
        #expect(DocumentTool.isToolName("reply_comment"))
        #expect(!DocumentTool.isCall(call("c1", "read_document", ["id": "x"])))
        #expect(DocumentTool.Operation.replaceSection.label == "section replaced")
    }

    @Test func contextNamesVersionsAndPendingSections() {
        let path = [user, reply("a1", [call("c1", "create_document", ["id": "r", "title": "R", "kind": "document",
                                                                       "content": "# R\n\n## One\n\n<!-- pending: first -->\n"]),
                                       output("c1", "Created.\n[artifact av-00000000bb]")])]
        let store = ArtifactStore(json: ["versions": [record("av-00000000bb", doc: "r", title: "R", content: "# R\n\n## One\n\n<!-- pending: first -->\n",
                                                              message: "a1", op: "create_document")]])
        let context = DocumentTool.context(DocumentLibrary.build(path: path, edits: [], store: store), viewing: nil)!
        #expect(context.contains(#"version_id="av-00000000bb""#))
        #expect(context.contains("pending sections to fill with replace_section, in order: One"))
        let instructions = DocumentTool.instructions(canEdit: true)
        #expect(instructions.contains("replace_section(id, section, content)"))
        #expect(instructions.contains("<section class=\"slide"))
        #expect(instructions.contains("Not applied"))
    }

    // MARK: The tool's source

    @Test func sourceIsFilledFromLindasThemes() throws {
        let template = "DATA = \"{{DATA}}\"\n\"\"\"{{DECK_GUIDE}}\"\"\"\n"
        let filled = ArtifactToolSource.fill(template)
        #expect(!filled.contains("{{"))
        let payload = ArtifactToolSource.payload()
        let slides = payload["slide_presets"] as? [String: [String: String]]
        #expect(slides?["midnight"]?["--accent"]?.hasPrefix("#") == true)
        #expect((payload["doc_presets"] as? [String: Any])?.count == DocThemePreset.allCases.count)
        #expect((payload["standalone_template"] as? String)?.contains("{{SLIDES}}") == true)
    }

    #if os(macOS)
    /// The tool's Python, as Linda installs it, run against a fake Open WebUI chat (Fixtures/linda_artifacts_harness.py).
    @Test func pythonToolPassesItsHarness() throws {
        // Not /usr/bin/python3: that runs xcrun, which won't run in the app's sandbox.
        let python = ["/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/Current/bin/python3",
                      "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let python, let source = ArtifactToolSource.source else {
            Issue.record("python3 or the tool's source is missing")
            return
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "linda-artifacts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appending(path: "tool.py")
        try source.write(to: tool, atomically: true, encoding: .utf8)
        let harness = Bundle(for: BundleToken.self).url(forResource: "linda_artifacts_harness", withExtension: "py")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/linda_artifacts_harness.py")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", harness.path, tool.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(text.split(separator: "\n").filter { !$0.hasPrefix("PASS") }.joined(separator: "\n"))")
    }
    #endif

    /// The tool's revision, and the formula and CSV blocks in the document instructions.
    @Test func toolRevisionAndInstructions() {
        let instructions = DocumentTool.instructions(canEdit: true)
        #expect(instructions.contains("```latex") && instructions.contains("```csv"))
        #expect(DocumentTool.revision == 12)
        // The revision rides in the front matter, which Open WebUI keeps as the tool's manifest.
        #expect((DocumentTool.source ?? "").contains("revision: \(DocumentTool.revision)\n"))
    }
}

private final class BundleToken {}
