import Foundation

/// The document shown in the side panel: which chat's, which document, and which version (nil follows
/// the latest, so a version streaming in shows as it's written).
struct DocumentPanelState: Equatable {
    let chat: ChatController
    var documentId: String
    var versionId: String?

    /// Rebuilds the panel only for another document, not for another version of the same one.
    var panelId: String { "\(ObjectIdentifier(chat).hashValue)-\(documentId)" }

    var document: ChatDocument? { chat.documents.first { $0.id == documentId } }
    var title: String { document?.title ?? "Document" }

    static func == (a: Self, b: Self) -> Bool {
        a.chat === b.chat && a.documentId == b.documentId && a.versionId == b.versionId
    }
}

extension ChatController {
    /// The chat's documents and slide decks on the visible branch, with every version.
    var documents: [ChatDocument] {
        let key = DocumentCacheKey(path: path.map { "\($0.id):\($0.content.utf8.count):\($0.output.count):\($0.done)" + Self.argumentsSize($0) },
                                   edits: documentEdits.count, stored: artifactStore.versions.count)
        if let cached = documentCache, cached.key == key { return cached.documents }
        let built = DocumentLibrary.build(path: path, edits: documentEdits, store: artifactStore)
        documentCache = (key, built)
        return built
    }

    /// Takes a version the Linda Artifacts tool just stored (its `linda:artifact` event), so the panel shows it at once.
    func receiveArtifact(_ data: JSONValue) {
        guard let record = ArtifactRecord(json: data["version"]) else { return }
        if let chatId, let eventChat = data["chat_id"]?.string, eventChat != chatId { return }
        artifactStore.merge(record)
        if let message = record.message { announceDocuments(in: message) }
    }

    /// Fetches the tool's stored versions again when a reply names one this chat doesn't have (its event was missed,
    /// or arrived before the chat was loaded). Once per missing version.
    func refreshArtifactsIfNeeded() {
        let missing = artifactStore.missing(on: path).subtracting(requestedArtifacts)
        guard !missing.isEmpty, let chatId, let api = app?.api else { return }
        requestedArtifacts.formUnion(missing)
        Task { [weak self] in
            guard let record = try? await api.chat(chatId) else { return }
            guard let self else { return }
            self.artifactStore = ArtifactStore(json: record.chat[ArtifactStore.chatKey]).merging(self.artifactStore)
        }
    }

    /// How much tool-call text a reply holds, so a cache key changes as arguments stream in.
    private static func argumentsSize(_ m: ChatMessage) -> String {
        guard !m.done else { return "" }
        let size = m.output.reduce(0) { sum, item in
            sum + (item["arguments"]?.string?.utf8.count ?? 0)
                + (item["content"]?.array ?? []).reduce(0) { $0 + ($1["text"]?.string?.utf8.count ?? 0) }
                + (item["status"]?.string?.count ?? 0)
        }
        return ":\(size)"
    }

    /// Opens a document in the side panel at a version (nil: the latest, following new ones).
    func openDocument(_ id: String, version: String? = nil) {
        app?.openDocument = DocumentPanelState(chat: self, documentId: id, versionId: version)
        Task { await convertMarkdownDecks(only: id) }
    }

    /// Makes the chat's older Markdown decks HTML decks that look the same (HTMLDeckConvert), each saved as a
    /// version of Linda's own after its latest, so the panel edits them and the model changes them as HTML. When one
    /// is opened, and before each message (the model is then shown the HTML).
    func convertMarkdownDecks(only id: String? = nil) async {
        for doc in documents where doc.kind == .slides && (id == nil || doc.id == id) {
            let latest = doc.latest
            guard !latest.streaming, !HTMLDeckParser.isHTMLDeck(latest.content),
                  !latest.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  convertingDecks.insert(latest.id).inserted else { continue }
            defer { convertingDecks.remove(latest.id) }
            let html = await MarkdownDeckConversion.shared.convert(latest.content)
            // Only when it's still the latest (the person or the model may have changed it meanwhile).
            guard documents.first(where: { $0.id == doc.id })?.latest.id == latest.id else { continue }
            _ = try? await saveDocumentEdit(documentId: doc.id, basedOn: latest.id, title: latest.title, content: html,
                                            origin: "converted")
        }
    }

    /// Opens the panel on a document as soon as the model starts writing it, as the Claude app does, when
    /// this chat is on screen. Each call opens it once, so closing the panel mid-reply keeps it closed.
    func announceDocuments(in messageId: String) {
        #if os(macOS)
        guard let app, let message = messages[messageId], !message.done, isOnScreen else { return }
        for item in message.displayOutput where DocumentTool.isCall(item) {
            guard let callId = item["call_id"]?.string ?? item["id"]?.string,
                  !announcedDocumentCalls.contains(callId) else { continue }
            let args = DocumentTool.fields(of: item)
            guard let rawId = args["id"], rawId.complete,
                  case let docId = PartialJSON.Field(value: DocumentTool.documentId(rawId.value, of: item), complete: true),
                  !docId.value.isEmpty else { continue }
            announcedDocumentCalls.insert(callId)
            if let editing = documentBeingEdited, editing != docId.value, app.openDocument?.chat === self,
               app.openDocument?.documentId == editing {
                // The person is typing in another document there: it stays, and this one is in the chat. (A new
                // version of the document they're in shows there: the panel saves their edits first.)
            } else if app.openDocument?.chat === self, app.openDocument?.documentId == docId.value {
                app.openDocument?.versionId = nil
            } else {
                openDocument(docId.value)
            }
        }
        #endif
    }

    private var isOnScreen: Bool {
        guard let app else { return false }
        if case .chat(let id) = app.selection, let chatId { return id == chatId }
        return app.selection == .newChat && app.draft === self
    }

    /// Saves the person's edit as a new version after `basedOn`, in the chat on the server; returns the
    /// new version's id.
    @discardableResult
    func saveDocumentEdit(id: String = PersonDocumentEdit.newId(), documentId: String, basedOn: String, title: String,
                          content: String, origin: String? = nil) async throws -> String {
        let edit = PersonDocumentEdit(id: id, documentId: documentId,
                                      basedOn: basedOn, title: title, content: content,
                                      date: Date().timeIntervalSince1970, origin: origin)
        documentEdits.append(edit)
        guard let chatId, let api = app?.api else { return edit.id }
        // A reload while this saves replaces documentEdits with the server's list: it keeps this edit meanwhile.
        savingDocumentEdits.append(edit)
        defer { savingDocumentEdits.removeAll { $0.id == edit.id } }
        do {
            // The server replaces the whole list: edits saved since this chat was read (on another device) are
            // kept by merging with its copy first.
            let server = PersonDocumentEdit.list(from: try await api.chat(chatId).chat[PersonDocumentEdit.chatKey])
            let known = Set(documentEdits.map(\.id))
            var merged = server.filter { !known.contains($0.id) } + documentEdits
            if !merged.contains(where: { $0.id == edit.id }) { merged.append(edit) }
            try await api.updateChatFields(chatId, [PersonDocumentEdit.chatKey: .array(merged.map(\.json))])
            noteDocumentSaved(edit)
            // Kept with any edit added here meanwhile.
            let now = Set(documentEdits.map(\.id))
            documentEdits = server.filter { !now.contains($0.id) } + documentEdits
            if !documentEdits.contains(where: { $0.id == edit.id }) { documentEdits.append(edit) }
            return edit.id
        } catch {
            // Only this edit comes off: a reload meanwhile may have brought the server's newer list.
            documentEdits.removeAll { $0.id == edit.id }
            throw error
        }
    }
}

extension DocumentTool {
    /// Whether Linda offers documents to the model (Settings › Personalization). On unless switched off.
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "documents.enabled") as? Bool ?? true
    }
}

struct DocumentCacheKey: Equatable {
    var path: [String]
    var edits: Int
    var stored: Int
}
