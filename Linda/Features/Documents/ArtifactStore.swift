import Foundation

/// One version the Linda Artifacts tool made on the server: the document's whole text after the call, as the tool
/// stored it in the chat (`chat.linda_artifacts`). The call's result in the reply names it (`[artifact av-…]`), which
/// is how a version finds its place on a branch.
nonisolated struct ArtifactRecord: Equatable, Sendable {
    var id: String
    var doc: String
    var kind: DocumentKind?
    var title: String
    var content: String
    /// The reply the call was made in.
    var message: String?
    /// The function that made it (`replace_section`, `create_deck`…).
    var op: String
    /// The version it was made from.
    var basedOn: String?
    var date: Double
    /// What the call did, in a few words.
    var summary: String
    /// The comment thread the change answers, when it answers one.
    var answering: String?

    init?(json: JSONValue?) {
        guard let json, let id = json["id"]?.string, let doc = json["doc"]?.string, let content = json["content"]?.string
        else { return nil }
        self.id = id
        self.doc = doc
        kind = json["kind"]?.string.flatMap(DocumentKind.init(rawValue:))
        title = json["title"]?.string ?? ""
        self.content = content
        message = json["message"]?.string
        op = json["op"]?.string ?? ""
        basedOn = json["based_on"]?.string
        date = json["date"]?.double ?? 0
        summary = json["summary"]?.string ?? ""
        answering = json["answering"]?.string
    }
}

/// The versions the Linda Artifacts tool stored in a chat. The tool alone writes them (Linda writes the person's
/// edits to `chat.linda_documents`, so the two never write the same key); Linda reads them when it loads the chat
/// and as each call finishes (the tool's `linda:artifact` event).
nonisolated struct ArtifactStore: Equatable, Sendable {
    static let chatKey = "linda_artifacts"
    /// What a tool result ends with: the version it made, or that nothing changed.
    enum Marker: Equatable { case version(String), unchanged }

    var versions: [String: ArtifactRecord] = [:]

    init() {}

    init(json: JSONValue?) {
        for item in json?["versions"]?.array ?? [] {
            if let record = ArtifactRecord(json: item) { versions[record.id] = record }
        }
    }

    mutating func merge(_ record: ArtifactRecord) { versions[record.id] = record }

    /// This store with the versions of `other` it doesn't have (ones that arrived by event since a load).
    func merging(_ other: ArtifactStore) -> ArtifactStore {
        var merged = self
        for (id, record) in other.versions where merged.versions[id] == nil { merged.versions[id] = record }
        return merged
    }

    /// The marker at the end of a tool result, if it has one (a result of the Linda Artifacts tool always does; the
    /// old Linda Documents tool's never did).
    static func marker(in text: String?) -> Marker? {
        guard let text, let range = text.range(of: #"\[artifact (av-[0-9a-f]+|unchanged)\]"#, options: [.regularExpression, .backwards])
        else { return nil }
        let inner = text[range].dropFirst("[artifact ".count).dropLast()
        return inner == "unchanged" ? .unchanged : .version(String(inner))
    }

    /// A call's result text among a reply's items.
    static func output(of item: JSONValue, in items: [JSONValue]) -> String? {
        guard let id = item["call_id"]?.string ?? item["id"]?.string,
              let out = items.first(where: { $0["type"]?.string == "function_call_output" && $0["call_id"]?.string == id })
        else { return nil }
        if let text = out["output"]?.string { return text }
        let parts = (out["output"]?.array ?? []).compactMap { $0["text"]?.string }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// The result without its marker, for showing.
    static func readable(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*\[artifact (av-[0-9a-f]+|unchanged)\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Versions the replies on `path` name that this store doesn't have yet.
    func missing(on path: [ChatMessage]) -> Set<String> {
        var ids: Set<String> = []
        for message in path where !message.isUser {
            let items = message.displayOutput
            for item in items where DocumentTool.isCall(item) {
                if case .version(let id)? = Self.marker(in: Self.output(of: item, in: items)), versions[id] == nil { ids.insert(id) }
            }
        }
        return ids
    }
}
