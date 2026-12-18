import Foundation

/// The latest version of a document or deck as the panel shows it, always editable (an older Markdown deck once it's
/// been made HTML): the deck's or page's editing session, and the autosave that turns each burst of changes into one "your edit" version the model
/// sees, after the version the editing started from (then after each version it saved).
@MainActor @Observable final class DocumentLiveEdit {
    let documentId: String
    let kind: DocumentKind
    /// A deck's session.
    let html: HTMLDeckEditSession?
    let page: DocumentEditSession?
    let autosave: DocumentAutosave
    /// The version the next save follows: the one editing started from, then each one saved here.
    private(set) var base: String
    /// The versions saved here, so the panel keeps this session when one of them becomes the latest.
    @ObservationIgnored private(set) var savedIds: Set<String> = []

    /// Saves a version: its id, the version it follows, its title and its Markdown.
    typealias Save = @MainActor (_ id: String, _ basedOn: String, _ title: String, _ content: String) async throws -> Void
    @ObservationIgnored private let saveVersion: Save
    /// The document's title now, which an edit to its own title changes (DocumentTitle.afterEdit).
    @ObservationIgnored private let currentTitle: @MainActor () -> String

    init(documentId: String, kind: DocumentKind, version: DocumentVersion, autosave: DocumentAutosave? = nil,
         currentTitle: @escaping @MainActor () -> String, save: @escaping Save) {
        self.documentId = documentId
        self.kind = kind
        base = version.id
        let autosave = autosave ?? DocumentAutosave()
        self.autosave = autosave
        self.currentTitle = currentTitle
        saveVersion = save
        switch kind {
        case .slides:
            // A Markdown deck isn't edited until it has been made HTML (ChatController.convertMarkdownDecks).
            html = HTMLDeckParser.isHTMLDeck(version.content) ? HTMLDeckEditSession(source: version.content) : nil
            page = nil
        case .document:
            html = nil
            page = DocumentEditSession(markdown: version.content, title: version.title)
        }
        html?.onChange = { [weak self] in self?.autosave.changed() }
        page?.onChange = { [weak self] in self?.autosave.changed() }
        autosave.perform = { [weak self] in try await self?.save() ?? false }
        autosave.isBusy = { [weak self] in self?.fieldOpen ?? false }
    }

    var markdown: String { html?.source ?? page?.markdown ?? "" }
    private var savedMarkdown: String { html?.savedSource ?? page?.savedMarkdown ?? "" }

    /// Whether a text field is open (its text isn't kept until it closes).
    var fieldOpen: Bool { html?.fieldOpen ?? page?.fieldOpen ?? false }
    var canUndo: Bool { html?.canUndo ?? page?.canUndo ?? false }
    var canRedo: Bool { html?.canRedo ?? page?.canRedo ?? false }
    func undo() { html?.undo(); page?.undo() }
    func redo() { html?.redo(); page?.redo() }

    /// Keeps what's typed in an open field.
    func commit() { html?.commit(); page?.commit() }

    /// Whether this session still edits the document whose latest version is `latestId`: the version it started
    /// from or one it saved. Another (the model's, or one restored) starts a new session.
    func follows(_ latestId: String) -> Bool { latestId == base || savedIds.contains(latestId) }

    /// Keeps an open field's text and saves everything now, for when the saved text is needed (closing, exporting,
    /// presenting, sending a message) or the session ends.
    func flush() async {
        commit()
        await autosave.flush()
    }

    /// Saves the working copy as a new version after the last; false when it's what was saved last.
    private func save() async throws -> Bool {
        let content = markdown
        let old = savedMarkdown
        guard content != old else { return false }
        let title = DocumentTitle.afterEdit(current: currentTitle(), old: old, new: content, kind: kind)
        // Known before it's saved: the chat shows the version as the latest at once, while it goes to the server.
        let id = PersonDocumentEdit.newId()
        savedIds.insert(id)
        do {
            try await saveVersion(id, base, title, content)
        } catch {
            savedIds.remove(id)
            throw error
        }
        base = id
        html?.markSaved(content)
        page?.markSaved(content)
        return true
    }
}
