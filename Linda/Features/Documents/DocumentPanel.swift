import SwiftUI
import UniformTypeIdentifiers

/// A document or slide deck beside the chat, as in the Claude app: it streams in as the model writes,
/// keeps every version (the model's and the person's), can be opened full screen or presented, copied, and
/// exported. Its latest version is always editable in place: click a text to change it, and a moment after the
/// changes stop they're saved as a new version the model sees. Its buttons are the window's toolbar items on the
/// Mac (one toolbar), and a header row in the iPhone sheet.
struct DocumentPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.inTitleBar) private var inTitleBar
    @Environment(\.scenePhase) private var scenePhase
    let state: DocumentPanelState

    /// The latest version, editable on its rendered slides or page; nil for an older version, while the model
    /// writes, and while the Markdown is open.
    @State private var live: DocumentLiveEdit?
    /// The Markdown source is open in the editor, with Save and Cancel.
    @State private var editingMarkdown = false
    @State private var draft = ""
    /// The latest version when the Markdown editor opened; a newer one arriving meanwhile is shown before a save.
    @State private var draftBase: String?
    @State private var saving = false
    @State private var saveError: String?
    @State private var fullScreen = false
    /// The slide a presentation starts from.
    @State private var presentFrom = 0
    @State private var exportFile: ExportedFile?
    @State private var exporting = false
    @State private var exportError: String?
    @State private var copied = false

    var body: some View {
        Group {
            if let document = state.document {
                content(document)
            } else {
                VStack(spacing: 6) {
                    Text("This document isn't in this branch of the chat.").font(look.uiFont).foregroundStyle(Palette.text)
                    Text("Switch back to the reply that made it to see it again.").font(look.labelFont).foregroundStyle(Palette.secondaryText)
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas)
        .modifier(PanelToolbar(icon: state.document?.kind.icon ?? "doc.text", title: state.title,
                               subtitle: subtitle, actionCount: live == nil ? 6 : 8, close: { app.openDocument = nil }) {
            ToolbarItemGroup { actions(style: .toolbar) }
        })
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: exportFile?.type ?? .plainText,
                      defaultFilename: exportFile?.name) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
            exportFile = nil
        }
        .alert("Couldn't export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportError ?? "") }
        .fullScreenArtifactSheet(isPresented: Binding(get: { fullScreen && state.document?.kind == .document },
                                                      set: { fullScreen = $0 }),
                                 title: state.title) {
            if let document = state.document {
                // The latest version stays editable here too: the same editing session as the panel's.
                if let page = live?.page {
                    DocumentPageView(markdown: page.markdown, title: document.title, session: page,
                                     comments: DocCommentsContext(store: state.chat.documentComments, documentId: document.id,
                                                                  documentTitle: document.title))
                    #if os(macOS)
                    .background { if let live { UndoShortcuts(live: live) } }
                    #endif
                } else {
                    DocumentReader(markdown: document.version(state.versionId).content, title: document.title, streaming: false)
                }
            }
        }
        .modifier(SlidesPresenter(isPresented: Binding(get: { fullScreen && state.document?.kind == .slides },
                                                       set: { fullScreen = $0 }),
                                  markdown: state.document.map { $0.version(state.versionId).content } ?? "",
                                  start: presentFrom))
        #if os(macOS)
        .background {
            // Escape puts the document back beside the chat (an open field takes Escape first, to close).
            if app.panelExpanded && live?.fieldOpen != true && !fullScreen {
                Button("Exit Full Screen") { withAnimation(.snappy(duration: 0.25)) { app.panelExpanded = false } }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        #endif
        .onAppear { sync() }
        .onChange(of: syncKey) { _, _ in sync() }
        .onChange(of: typing) { _, now in
            if now {
                state.chat.documentBeingEdited = state.documentId
            } else if state.chat.documentBeingEdited == state.documentId {
                state.chat.documentBeingEdited = nil
            }
        }
        .onChange(of: live?.fieldOpen ?? false) { _, open in
            // A field closed without a change (Esc): what was waiting is saved after the usual pause.
            if !open { live?.autosave.resume() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, let live { Task { await live.flush() } }
        }
        .onDisappear {
            end()
            if state.chat.documentBeingEdited == state.documentId { state.chat.documentBeingEdited = nil }
        }
    }

    /// What decides whether the latest version is editable here, and which version it is.
    private var syncKey: String {
        guard let document = state.document else { return "" }
        return "\(state.versionId ?? "")|\(document.latest.id)|\(document.latest.streaming)|\(editingMarkdown)"
    }

    /// Whether the person is typing in this document (a field open, or its Markdown), which keeps the panel here
    /// when the model starts writing another document.
    private var typing: Bool { editingMarkdown || live?.fieldOpen == true }

    /// Edits the latest version in place when it's shown and the model isn't writing it; keeps the session through
    /// the versions it saves itself, and starts a new one (saving what's waiting first) when another version comes.
    private func sync() {
        guard let document = state.document, !editingMarkdown, !document.latest.streaming,
              state.versionId == nil || state.versionId == document.latest.id else {
            end()
            return
        }
        if let live, live.documentId == document.id, live.follows(document.latest.id) { return }
        end()
        let chat = state.chat
        let id = document.id
        let fallbackTitle = document.title
        let session = DocumentLiveEdit(
            documentId: id, kind: document.kind, version: document.latest,
            currentTitle: { [weak chat] in chat?.documents.first { $0.id == id }?.title ?? fallbackTitle },
            save: { [weak chat] editId, base, title, content in
                guard let chat else { throw CancellationError() }
                try await chat.saveDocumentEdit(id: editId, documentId: id, basedOn: base, title: title, content: content)
            })
        live = session
        chat.liveDocumentEdit = session
    }

    /// Ends the editing session, keeping an open field's text and saving what's waiting.
    private func end() {
        guard let old = live else { return }
        live = nil
        if state.chat.liveDocumentEdit === old { state.chat.liveDocumentEdit = nil }
        old.commit()
        Task { await old.flush() }
    }

    private var version: DocumentVersion? { state.document.map { $0.version(state.versionId) } }

    private var subtitle: String? {
        guard let document = state.document, let version else { return nil }
        if version.streaming { return version.number == 1 ? "Writing…" : "Updating…" }
        if editingMarkdown { return "Editing Markdown" }
        let number = "Version \(version.number) of \(document.versions.count)"
        switch live?.autosave.status {
        case .pending?, .saving?: return number + " · Saving…"
        case .saved?: return number + " · Saved"
        default: return number
        }
    }

    // MARK: Content

    @ViewBuilder private func content(_ document: ChatDocument) -> some View {
        let version = document.version(state.versionId)
        VStack(spacing: 0) {
            if !inTitleBar {
                header(document)
                Divider()
            }
            if editingMarkdown {
                DocumentEditor(text: $draft, kind: document.kind)
            } else if let html = live?.html {
                HTMLDeckEditor(session: html) { index in present(from: index) }
            } else if let page = live?.page, fullScreen {
                // Edited in the sheet over it; one page with the open field, so its focus isn't fought over.
                DocumentReader(markdown: page.markdown, title: document.title, streaming: false)
            } else if let page = live?.page {
                DocumentPageView(markdown: page.markdown, title: document.title, session: page,
                                 comments: DocCommentsContext(store: state.chat.documentComments, documentId: document.id,
                                                              documentTitle: document.title))
            } else {
                switch document.kind {
                case .document:
                    DocumentReader(markdown: version.content, title: version.title, streaming: version.streaming)
                case .slides:
                    DocumentSlides(markdown: version.content, streaming: version.streaming)
                }
            }
            footer(document, version: version)
        }
        #if os(macOS)
        .background { if let live { UndoShortcuts(live: live) } }
        #endif
    }

    /// The bar under the page: the Markdown editor's Save and Cancel, an edit that couldn't be saved, a failed
    /// edit of the model's, or an older version with Restore. Nothing while the latest is read or edited.
    @ViewBuilder private func footer(_ document: ChatDocument, version: DocumentVersion) -> some View {
        if editingMarkdown {
            bar {
                if let saveError {
                    Text(saveError).font(look.captionFont).foregroundStyle(.red).lineLimit(2)
                } else {
                    Text("Your edits save as a new version the model sees.")
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Cancel") { editingMarkdown = false }
                    .buttonStyle(SoftFieldButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .uiTestID("document.cancel")
                Button { Task { await save(document) } } label: {
                    if saving { ProgressView().controlSize(.small) } else { Text("Save") }
                }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(saving || draft == version.content)
                .uiTestID("document.save")
            }
        } else if let live, let error = live.autosave.error {
            bar {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("Your edit wasn't saved: \(error)").font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(2)
                Spacer(minLength: 8)
                Button("Retry") { live.autosave.retry() }
                    .buttonStyle(SoftFieldButtonStyle())
                    .uiTestID("document.retry")
            }
        } else if let failure = version.failure {
            bar {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("This edit wasn't applied: \(failure)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                Spacer(minLength: 0)
            }
        } else if version.id != document.latest.id {
            bar {
                Text("Version \(version.number) of \(document.versions.count)\(version.byPerson ? " · your edit" : "")")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                Spacer(minLength: 8)
                Button("Latest") { state.chat.openDocument(document.id) }
                    .buttonStyle(SoftFieldButtonStyle())
                    .uiTestID("document.latest")
                Button("Restore") { Task { await restore(document, version: version) } }
                    .buttonStyle(PillButtonStyle())
                    .disabled(document.isStreaming)
                    .uiTestID("document.restore")
            }
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .background(Palette.canvas)
    }

    /// The iPhone sheet's header: title, then the same buttons the Mac puts in the toolbar.
    private func header(_ document: ChatDocument) -> some View {
        HStack(spacing: 8) {
            Image(systemName: document.kind.icon).foregroundStyle(Palette.secondaryText)
            VStack(alignment: .leading, spacing: 1) {
                Text(document.title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                if let subtitle { Text(subtitle).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1) }
            }
            Spacer(minLength: 8)
            actions(style: .header)
            Button { app.openDocument = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle()).tip("Close").accessibilityLabel("Close")
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Actions

    enum ActionStyle { case toolbar, header }

    @ViewBuilder private func actions(style: ActionStyle) -> some View {
        if let document = state.document, let version {
            let busy = version.streaming
            Group {
                Menu {
                    ForEach(document.versions.reversed()) { v in
                        Button {
                            state.chat.openDocument(document.id, version: v.id == document.latest.id ? nil : v.id)
                        } label: {
                            if v.id == version.id {
                                Label(versionLabel(v, latest: document.latest.id), systemImage: "checkmark")
                            } else {
                                Text(versionLabel(v, latest: document.latest.id))
                            }
                        }
                    }
                } label: {
                    Label("Versions", systemImage: "clock.arrow.circlepath")
                }
                .menuIndicator(.hidden)
                .help("Versions")
                .disabled(document.versions.count < 2 || editingMarkdown)
                .uiTestID("document.versions")

                // The iPhone's header shows them only when there's something to undo or redo.
                if let live, style == .toolbar || live.canUndo || live.canRedo {
                    // ⌘Z and ⇧⌘Z are UndoShortcuts' on the Mac, which leave them to text being typed elsewhere.
                    Button { live.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .help("Undo")
                        #if os(iOS)
                        .keyboardShortcut("z", modifiers: .command)
                        #endif
                        .disabled(!live.canUndo)
                        .uiTestID("document.undo")
                    Button { live.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .help("Redo")
                        #if os(iOS)
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                        #endif
                        .disabled(!live.canRedo)
                        .uiTestID("document.redo")
                }

                Button { copy(live?.markdown ?? version.content) } label: {
                    Label("Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help("Copy as Markdown")
                .uiTestID("document.copy")

                if document.kind == .slides {
                    Button { present(from: 0) } label: { Label("Present", systemImage: "play.rectangle") }
                        .help("Present")
                        .disabled(editingMarkdown)
                        .uiTestID("document.fullScreen")
                } else {
                    #if os(macOS)
                    // The document takes the chat's place in the window, still editable; again puts it back.
                    Button { withAnimation(.snappy(duration: 0.25)) { app.panelExpanded.toggle() } } label: {
                        Label(app.panelExpanded ? "Exit Full Screen" : "Full Screen",
                              systemImage: app.panelExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .help(app.panelExpanded ? "Back beside the chat" : "Fill the window")
                    .uiTestID("document.fullScreen")
                    #else
                    Button { present(from: 0) } label: { Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                        .help("Open full screen")
                        .disabled(editingMarkdown)
                        .uiTestID("document.fullScreen")
                    #endif
                }

                Menu {
                    ForEach(DocumentExportFormat.formats(for: document.kind), id: \.self) { format in
                        Button(format.menuTitle) { Task { await export(document.id, as: format) } }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .help("Export")
                .disabled(busy || editingMarkdown)
                .uiTestID("document.export")

                Menu {
                    Button { Task { await editMarkdown() } } label: {
                        Label("Edit Markdown", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .disabled(busy || editingMarkdown)
                    .uiTestID("document.editMarkdown")
                    #if os(macOS)
                    if document.kind == .document {
                        Button { present(from: 0) } label: { Label("Open in Sheet", systemImage: "macwindow") }
                            .disabled(editingMarkdown)
                            .uiTestID("document.openSheet")
                    }
                    #endif
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .menuIndicator(.hidden)
                .help("More")
                .uiTestID("document.more")
            }
            .labelStyle(.iconOnly)
            .modifier(HeaderButtons(active: style == .header))
        }
    }

    private func versionLabel(_ v: DocumentVersion, latest: String) -> String {
        var parts = ["Version \(v.number)"]
        switch v.source {
        case .person: parts.append("your edit")
        case .converted: parts.append("made HTML")
        case .model(let op): parts.append(op.label)
        }
        if let date = v.date { parts.append(date.formatted(date: .omitted, time: .shortened)) }
        if v.id == latest { parts.append("latest") }
        return parts.joined(separator: " · ")
    }

    /// Opens the deck's presentation (from a slide) or the document full screen, once the edits are saved.
    private func present(from index: Int) {
        Task {
            await live?.flush()
            presentFrom = index
            fullScreen = true
        }
    }

    /// Opens the shown version's Markdown in the source editor, once the edits on the page are saved.
    private func editMarkdown() async {
        await live?.flush()
        guard let document = state.document else { return }
        draft = document.version(state.versionId).content
        draftBase = document.latest.id
        saveError = nil
        editingMarkdown = true
    }

    private func save(_ document: ChatDocument) async {
        // A version came in while editing (the model edited or rewrote it): saving the draft as the latest would
        // undo that silently, so say so first; a second Save keeps the draft over it.
        if let base = draftBase, base != document.latest.id {
            draftBase = document.latest.id
            saveError = "A newer version arrived while you were editing. Save again to put your edit after it."
            return
        }
        saving = true
        defer { saving = false }
        do {
            try await state.chat.saveDocumentEdit(documentId: document.id, basedOn: document.latest.id,
                                                  title: DocumentTitle.afterEdit(current: document.title, old: document.latest.content,
                                                                                 new: draft, kind: document.kind),
                                                  content: draft)
            editingMarkdown = false
            state.chat.openDocument(document.id)
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Makes an older version the latest again, as a new version.
    private func restore(_ document: ChatDocument, version: DocumentVersion) async {
        do {
            try await state.chat.saveDocumentEdit(documentId: document.id, basedOn: document.latest.id,
                                                  title: version.title, content: version.content)
            state.chat.openDocument(document.id)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    /// Exports the shown version, once the edits on the page are saved (so the latest has them).
    private func export(_ documentId: String, as format: DocumentExportFormat) async {
        await live?.flush()
        guard let document = state.chat.documents.first(where: { $0.id == documentId }) else { return }
        let version = document.version(state.versionId)
        do {
            exportFile = try await format.export(title: version.title, kind: document.kind, markdown: version.content, api: app.api)
            exporting = true
        } catch {
            exportError = error.localizedDescription
        }
    }
}

#if os(macOS)
/// ⌘Z and ⇧⌘Z for the document's edits. The toolbar is there while the person types elsewhere (the chat bar,
/// speaker notes), so the keys undo the document only from its own fields or when the text that has the keyboard
/// has nothing to undo; otherwise they go to that text as usual.
private struct UndoShortcuts: View {
    let live: DocumentLiveEdit

    var body: some View {
        ZStack {
            Button("Undo") { perform(undo: true) }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!live.canUndo)
            Button("Redo") { perform(undo: false) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!live.canRedo)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func perform(undo: Bool) {
        if !live.fieldOpen, let text = NSApp.keyWindow?.firstResponder as? NSTextView,
           let manager = text.undoManager, undo ? manager.canUndo : manager.canRedo {
            undo ? manager.undo() : manager.redo()
            return
        }
        if undo { live.undo() } else { live.redo() }
    }
}
#endif

/// The header's buttons take the app's icon style; the toolbar's keep the system's.
private struct HeaderButtons: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.buttonStyle(IconButtonStyle()) } else { content }
    }
}

/// A document as a page in its theme, at the person's reading size; while the model writes it, the page follows
/// the end so the newest text stays in view.
struct DocumentReader: View {
    let markdown: String
    var title: String?
    let streaming: Bool

    var body: some View {
        DocumentPageView(markdown: markdown, title: title, streaming: streaming)
    }
}

/// The Markdown source, edited in place, in the reading type at a comfortable measure. Smart quotes and
/// dashes are off, so `---` between slides and code stay as typed.
struct DocumentEditor: View {
    @Environment(Look.self) private var look
    @Binding var text: String
    let kind: DocumentKind

    var body: some View {
        SourceTextView(text: $text, font: .systemFont(ofSize: look.bodySize))
            .frame(maxWidth: 760)
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .uiTestID("document.editor")
    }
}

#if os(macOS)
private struct SourceTextView: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.font = font
        view.textColor = NSColor(Palette.text)
        view.textContainerInset = NSSize(width: 0, height: 4)
        view.string = text
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
        view.font = font
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}
#else
private struct SourceTextView: UIViewRepresentable {
    @Binding var text: String
    let font: UIFont

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.autocorrectionType = .no
        view.autocapitalizationType = .sentences
        view.font = font
        view.textColor = UIColor(Palette.text)
        view.text = text
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        view.font = font
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }
}
#endif

/// A file to save from Export.
struct ExportedFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    let type: UTType
    let name: String

    init(data: Data, type: UTType, name: String) {
        self.data = data
        self.type = type
        self.name = name
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
