import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Every document and slide deck the model wrote, across all chats, as the Claude app's library shows its
/// artifacts: cards on the Mac (a deck's first slide, a document's first lines), a list on iPhone, newest first. Opening a document goes to its chat
/// with the document in the side panel.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var query = ""
    @State private var exportFile: ExportedFile?
    @State private var exporting = false
    @State private var exportError: String?

    private var store: LibraryStore { app.library }
    private var all: [LibraryItem] { store.items }
    private var shown: [LibraryItem] { LibraryIndex.shown(all, filter: filter, query: query) }
    private var filter: LibraryFilter {
        get { store.filter }
        nonmutating set { store.filter = newValue }
    }
    private var filters: [LibraryFilter] { LibraryFilter.allCases }
    private var account: String { LibraryStore.accountKey(server: app.serverURLString, userId: app.user?.id ?? "") }
    /// Changes when a chat does, so the page reads what changed while it's open.
    private var refreshKey: String { "\(account)|\(app.recentChats.first.map { "\($0.id):\($0.updatedAt)" } ?? "")" }

    var body: some View {
        page
            .background(Palette.canvas)
            .navigationTitle("Library")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search library")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            .refreshable { await refresh() }
            #else
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: Bindable(store).filter) {
                        ForEach(filters) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .uiTestID("library.filter")
                }
                ToolbarItem(placement: .primaryAction) {
                    ToolbarSearchField(text: $query, prompt: "Search library")
                        .frame(width: 220)
                        .uiTestID("library.search")
                }
            }
            #endif
            .task(id: refreshKey) { await refresh() }
            .fileExporter(isPresented: $exporting, document: exportFile, contentType: exportFile?.type ?? .plainText,
                          defaultFilename: exportFile?.name) { result in
                if case .failure(let error) = result { exportError = error.localizedDescription }
                exportFile = nil
            }
            .alert("Couldn't export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(exportError ?? "") }
    }

    private func refresh() async {
        await store.refresh(api: app.api, account: account)
    }

    // MARK: Page

    @ViewBuilder private var page: some View {
        if !store.loaded {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Finding documents in your chats…").font(look.uiFont).foregroundStyle(Palette.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .uiTestID("library.loading")
        } else if shown.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    errorNotice
                    if store.error == nil || !all.isEmpty {
                        notice(all.isEmpty ? "Documents and slide decks Linda writes in your chats show up here."
                               : query.trimmingCharacters(in: .whitespaces).isEmpty ? "No \(filter.rawValue.lowercased()) yet."
                               : "Nothing matches “\(query.trimmingCharacters(in: .whitespaces))”.")
                            .uiTestID("library.empty")
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, PageMetrics.horizontalInset)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
            }
        } else {
            #if os(macOS)
            grid
            #else
            list
            #endif
        }
    }

    @ViewBuilder private var errorNotice: some View {
        if let error = store.error {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                Text("Couldn't read your chats: \(error)").font(look.uiFont).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Try Again") { Task { await refresh() } }
                    .buttonStyle(HoverButtonStyle()).font(look.uiFont)
                    .disabled(store.refreshing)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .uiTestID("library.error")
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 10))
    }

    #if os(macOS)
    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                errorNotice
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20, alignment: .top)],
                          alignment: .leading, spacing: 24) {
                    ForEach(shown) { item in
                        Button { open(item) } label: { LibraryCard(item: item) }
                            .buttonStyle(CardButtonStyle(cornerRadius: 12))
                            .contextMenu { menu(item) }
                            .uiTestID("library.item.\(item.chatId).\(item.documentId)")
                    }
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(.horizontal, PageMetrics.horizontalInset)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
    }
    #else
    private var list: some View {
        List {
            if store.error != nil {
                errorNotice.listRowSeparator(.hidden)
            }
            ForEach(shown) { item in
                Button { open(item) } label: { LibraryRow(item: item) }
                    .buttonStyle(.plain)
                    .contextMenu { menu(item) }
                    .uiTestID("library.item.\(item.chatId).\(item.documentId)")
            }
        }
        .listStyle(.plain)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: Bindable(store).filter) {
                ForEach(filters) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Label("Show", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .uiTestID("library.filter")
    }
    #endif

    // MARK: Actions

    @ViewBuilder private func menu(_ item: LibraryItem) -> some View {
        Button("Open", systemImage: item.kind.icon) { open(item) }
        Button("Go to Chat", systemImage: "bubble.left") { app.selection = .chat(item.chatId) }
        Button("Copy", systemImage: "doc.on.doc") { copy(item.content) }
        Menu("Export") {
            ForEach(DocumentExportFormat.formats(for: item.kind), id: \.self) { format in
                Button(format.menuTitle) { Task { await export(item, as: format) } }
            }
        }
    }

    /// Goes to the chat and opens the document's latest version in the panel, once the chat has loaded
    /// (so the panel doesn't first say the document isn't there).
    private func open(_ item: LibraryItem) {
        let chat = app.controller(for: item.chatId)
        app.selection = .chat(item.chatId)
        Task {
            if chat.isEmpty { await chat.load() }
            guard app.selection == .chat(item.chatId) else { return }
            chat.openDocument(item.documentId)
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    private func export(_ item: LibraryItem, as format: DocumentExportFormat) async {
        do {
            exportFile = try await format.export(title: item.title, kind: item.kind, markdown: item.content, api: app.api)
            exporting = true
        } catch {
            exportError = error.localizedDescription
        }
    }
}

/// "Edited 2 hours ago · 3 versions".
private func librarySubtitle(_ item: LibraryItem) -> String {
    "Edited \(item.date.relativeDescription) · \(item.versionCount) version\(item.versionCount == 1 ? "" : "s")"
}

#if os(macOS)
/// A card in the Mac's grid: a preview (a deck's first slide, a document's first lines) over its title,
/// chat and when it was last edited.
private struct LibraryCard: View {
    @Environment(Look.self) private var look
    @Environment(\.colorScheme) private var scheme
    let item: LibraryItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                .padding([.horizontal, .top], 8)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: item.kind.icon)
                        .font(.system(size: 12, weight: .light))
                        .foregroundStyle(Palette.secondaryText)
                    Text(item.title).font(look.uiFont.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                }
                Text(SkillMentions.readable(item.chatTitle)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                Text(librarySubtitle(item)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var preview: some View {
        if item.kind == .slides {
            // An older Markdown deck as the HTML deck it becomes.
            HTMLDeckThumbnail(source: HTMLDeckParser.isHTMLDeck(item.content) ? item.content : MarkdownDeckConversion.shared.quick(item.content))
        } else {
            // The document's first lines in its theme: its page color, heading font and colors.
            let page = DocumentPage.parse(item.content, title: item.title)
            let theme = DocResolvedTheme.resolve(page.theme, dark: scheme == .dark, library: SlideThemeStore.shared.library)
            let style = DocPageStyle(theme: theme, base: 10.5)
            style.background.overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    if theme.headingStyle == .accentBar { Capsule().fill(style.accent).frame(width: 18, height: 3) }
                    Text(item.title).font(SlideTheme.font(theme.headingFont, size: 12, weight: .semibold))
                        .foregroundStyle(style.text).lineLimit(2)
                    Text(LibraryIndex.preview(item.content, title: item.title))
                        .font(SlideTheme.font(theme.bodyFont, size: 10.5, weight: .regular))
                        .foregroundStyle(style.muted)
                        .lineSpacing(2)
                }
                .padding(14)
            }
        }
    }
}

/// The Mac's native search field, for the window toolbar (the Library and Automations pages).
struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            text.wrappedValue = (notification.object as? NSTextField)?.stringValue ?? ""
        }
    }
}
#else
/// A row in iPhone's list: the kind's icon, the title, the chat and when it was last edited.
private struct LibraryRow: View {
    @Environment(Look.self) private var look
    let item: LibraryItem

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Palette.composerFill)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                Image(systemName: item.kind.icon)
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Palette.secondaryText)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                Text(SkillMentions.readable(item.chatTitle)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                Text(librarySubtitle(item)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

#endif
