import Foundation

/// Older Markdown decks as the HTML decks they become (HTMLDeckConvert): Linda draws, presents, exports and edits
/// only HTML decks. A chat's Markdown deck is converted once and saved as a version of Linda's own (ChatController
/// `convertMarkdownDecks`), so the model then edits HTML; meanwhile, and for older versions and other chats'
/// decks in the Library, the conversion is kept here by text.
@MainActor @Observable final class MarkdownDeckConversion {
    static let shared = MarkdownDeckConversion()

    private var converted: [String: String] = [:]
    @ObservationIgnored private var running: Set<String> = []

    /// The HTML deck for `markdown`, with its charts and diagrams drawn, or nil while that's being made (it starts
    /// it, and the views showing it update when it's done).
    func html(for markdown: String) -> String? {
        if let html = converted[markdown] { return html }
        start(markdown)
        return nil
    }

    /// The HTML deck for `markdown`, waiting for it.
    func convert(_ markdown: String) async -> String {
        if let html = converted[markdown] { return html }
        let html = await HTMLDeckConvert.convert(markdown: markdown)
        remember(markdown, html)
        return html
    }

    /// The HTML now: the finished conversion, else one without charts drawn (they show as their source).
    func quick(_ markdown: String) -> String {
        converted[markdown] ?? HTMLDeckConvert.html(fromMarkdown: markdown)
    }

    private func start(_ markdown: String) {
        guard !running.contains(markdown) else { return }
        running.insert(markdown)
        Task {
            let html = await HTMLDeckConvert.convert(markdown: markdown)
            running.remove(markdown)
            remember(markdown, html)
        }
    }

    private func remember(_ markdown: String, _ html: String) {
        if converted.count > 40 { converted.removeAll() }
        converted[markdown] = html
    }
}
