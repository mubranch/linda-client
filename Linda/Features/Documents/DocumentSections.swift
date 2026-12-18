import Foundation

/// A Markdown document's sections as the Linda Artifacts tool reads them (LindaArtifacts.py `_sections`), and its
/// pending sections: a heading whose text is still `<!-- pending: what it will cover -->`, which the model
/// writes one call at a time and Linda shows as a quiet "writing…" block until then.
nonisolated enum DocumentSections {
    /// The marker a pending section holds, and what it will cover.
    static let pendingPattern = #"<!--\s*pending\s*:?(.*?)-->"#

    /// The intent of a pending marker in `text` (a comment's inside), or nil when it isn't one.
    static func pendingIntent(_ comment: String) -> String? {
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("pending") else { return nil }
        var rest = trimmed.dropFirst("pending".count)
        if rest.first == ":" { rest = rest.dropFirst() }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The headings (outside code fences) of the sections still pending, in order.
    static func pending(in text: String) -> [String] {
        guard text.contains("<!--") else { return [] }
        var result: [String] = []
        var heading: String?
        var fence: Substring?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.prefix(3)
                fence = fence == nil ? marker : (fence == marker ? nil : fence)
                continue
            }
            guard fence == nil else { continue }
            if trimmed.hasPrefix("#"), let space = trimmed.firstIndex(where: { $0 != "#" }), trimmed[space] == " " || trimmed[space] == "\t" {
                heading = trimmed[space...].trimmingCharacters(in: .whitespaces)
                continue
            }
            if let heading, line.range(of: pendingPattern, options: .regularExpression) != nil, result.last != heading {
                result.append(heading)
            }
        }
        return result
    }
}
