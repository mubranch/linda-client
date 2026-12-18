import Foundation

/// The title a document's own text gives it, to keep the document's name in step with an edit the person
/// makes: a deck's front matter `title:` or its first slide's title, a document's front matter `title:` or
/// its first heading.
nonisolated enum DocumentTitle {
    /// The title the Markdown gives itself, plain text; nil when it gives none.
    static func derived(from markdown: String, kind: DocumentKind) -> String? {
        let raw: String?
        switch kind {
        case .slides where HTMLDeckParser.isHTMLDeck(markdown):
            raw = HTMLDeckParser.parse(markdown).title
        case .slides:
            raw = SlideDeck.parse(markdown).title
        case .document:
            let page = DocumentPage.parse(markdown)
            if let title = page.fields["title"], !title.isEmpty {
                raw = title
            } else {
                raw = page.blocks.lazy.compactMap { block -> String? in
                    if case .heading(_, let text) = block.kind { return text.text }
                    return nil
                }.first
            }
        }
        guard let raw else { return nil }
        let plain = DocumentMarkdown.plainText(DocumentMarkdown.parseInlines(raw))
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? nil : plain
    }

    /// The document's title after its text changes from `old` to `new`: the new text's own title when the
    /// current title was the old text's own (so the person renamed it by editing it), else the current title,
    /// which the model chose apart from the text.
    static func afterEdit(current: String, old: String, new: String, kind: DocumentKind) -> String {
        guard let before = derived(from: old, kind: kind),
              before.compare(current.trimmingCharacters(in: .whitespacesAndNewlines),
                             options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame,
              let after = derived(from: new, kind: kind) else { return current }
        return after
    }
}
