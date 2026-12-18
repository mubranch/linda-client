import Foundation

/// One cited document, grouped the way Open WebUI's web client groups a message's `sources`.
struct Citation: Identifiable, Hashable {
    struct Paragraph: Hashable {
        let id: Int
        let start: Int
        let end: Int
    }

    struct Passage: Hashable {
        let text: String
        let page: Int?          // 1-based
        let paragraphs: [Paragraph]
    }

    let id: String
    let number: Int
    let title: String
    let url: URL?
    let fileId: String?
    let external: Bool
    let sourceType: String?
    var passages: [Passage]

    /// Opens beside the chat as the file itself (PDF and other documents) rather than as retrieved text.
    var previewsFile: Bool {
        guard let fileId, !fileId.isEmpty, !external, url == nil else { return false }
        if ["note", "chat"].contains(sourceType ?? "") { return false }
        let lower = title.lowercased()
        return ![".doc", ".ppt", ".odt", ".ods", ".odp", ".rtf", ".epub", ".msg"].contains { lower.hasSuffix($0) }
    }

    /// A whole uploaded file, shown in the source panel without a cited passage.
    static func file(id: String, name: String) -> Citation {
        Citation(id: id, number: 0, title: name, url: nil, fileId: id, external: false, sourceType: "file", passages: [])
    }

    static func from(_ sources: [JSONValue]) -> [Citation] {
        var citations: [Citation] = []
        for source in sources {
            let documents = source["document"]?.array ?? []
            for (index, document) in documents.enumerated() {
                let metadata = source["metadata"]?[index]
                let id = metadata?["source"]?.string ?? source["source"]?["id"]?.string ?? "N/A"
                let paragraphs = (source["paragraphs"]?[index]?.array ?? []).compactMap { p -> Paragraph? in
                    guard let pid = p["id"]?.int, let start = p["start"]?.int, let end = p["end"]?.int else { return nil }
                    return Paragraph(id: pid, start: start, end: end)
                }
                let page = metadata?["page"]?.int.map { $0 + 1 }
                let passage = Passage(text: document.string ?? "", page: page, paragraphs: paragraphs)

                if let existing = citations.firstIndex(where: { $0.id == id }) {
                    citations[existing].passages.append(passage)
                    continue
                }

                let isURL = id.hasPrefix("http://") || id.hasPrefix("https://")
                let external = metadata?["external"]?.bool ?? false
                let saved = source["citation_ids"]?[index]?.int
                let name = metadata?["name"]?.string
                    ?? (isURL ? id : source["source"]?["name"]?.string ?? id)
                citations.append(Citation(
                    id: id,
                    number: saved.flatMap { $0 > 0 ? $0 : nil } ?? citations.count + 1,
                    title: name,
                    url: isURL ? URL(string: id) : nil,
                    fileId: metadata?["file_id"]?.string,
                    external: external,
                    sourceType: source["source"]?["type"]?.string,
                    passages: [passage]
                ))
            }
        }
        return citations
    }
}

/// What the source panel shows: a citation and the passages a reference like `[2#7]` points at.
struct SourceSelection: Identifiable, Hashable {
    let citation: Citation
    let passages: [Citation.Passage]   // the highlighted passages (empty → whole source)
    var id: String { citation.id + "|" + passages.map { String($0.text.prefix(40)) }.joined() }

    var page: Int? { passages.first?.page }

    /// Resolves an identifier list such as "2#7" or "1, 3#4" against a message's citations.
    static func resolve(_ identifier: String, in citations: [Citation]) -> SourceSelection? {
        let parts = identifier.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, let number = Int(first.split(separator: "#").first ?? ""),
              let citation = citations.first(where: { $0.number == number }) else { return nil }
        let paragraphIds = Set(parts.compactMap { part -> Int? in
            let pieces = part.split(separator: "#")
            return pieces.count == 2 && Int(pieces[0]) == number ? Int(pieces[1]) : nil
        })
        var marked: [Citation.Passage] = []
        if !paragraphIds.isEmpty {
            for passage in citation.passages {
                for paragraph in passage.paragraphs where paragraphIds.contains(paragraph.id) {
                    // The server's offsets count Unicode code points (Python string indexes).
                    let scalars = Array(passage.text.unicodeScalars)
                    let start = max(0, min(paragraph.start, scalars.count))
                    let end = max(start, min(paragraph.end, scalars.count))
                    var slice = String.UnicodeScalarView()
                    slice.append(contentsOf: scalars[start..<end])
                    marked.append(.init(text: String(slice), page: passage.page, paragraphs: []))
                }
            }
        }
        return SourceSelection(citation: citation, passages: marked.isEmpty ? citation.passages : marked)
    }
}
