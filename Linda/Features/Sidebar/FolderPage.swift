import SwiftUI

/// A folder's page, as Open WebUI 0.14 opens one: a place of its own with its tabs in the window's toolbar
/// (Overview, Chats, Knowledge), the folder's chats in one list, newest first, and a chat bar whose
/// message starts a chat in the folder, on the folder's model, machine, instructions and knowledge. Its settings
/// open from the gear, in a pane of their own on the Mac and on their own screen on the iPhone.
struct FolderPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let folderId: String
    /// The optional tabs that are hidden, as the web app's ⋯ menu beside its tabs hides them; kept on this device.
    @AppStorage("folder.tabs.hidden") private var hiddenTabs = ""
    @State private var showingVoice = false
    @State private var renaming: ChatSummary?
    @State private var newTitle = ""

    private var page: FolderPageModel { app.folderPage(for: folderId) }
    private var folder: ChatFolder? { app.folders.first { $0.id == folderId } }
    private var readOnly: Bool { folder.map { $0.isShared && !$0.writeAccess } ?? true }
    private var tabs: [FolderTab] { FolderTab.shown(hidden: hiddenTabs) }
    private var subfolders: [ChatFolder] { app.folders.filter { $0.parentId == folderId } }
    /// Changes when a chat anywhere does, or one moves in or out, so the page's list follows.
    private var refreshKey: String {
        "\(folderId)|\(app.recentChats.first.map { "\($0.id):\($0.updatedAt)" } ?? "")|\(app.folderChats[folderId]?.map(\.id).joined(separator: ",") ?? "-")"
    }

    var body: some View {
        @Bindable var page = page
        Group {
            if folder == nil {
                Text("This folder isn't here anymore.")
                    .font(look.uiFont).foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    content
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, Self.inset)
                        .padding(.vertical, 28)
                        .frame(maxWidth: .infinity)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { if folder?.takesChats == true { bar } }
            }
        }
        .background(Palette.canvas)
        .pageTitle(folder?.name ?? "Folder")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Bindable(app).showingFolderSettings) {
            FolderSettingsForm(page: page).navigationTitle("Folder Settings").navigationBarTitleDisplayMode(.inline)
        }
        #endif
        .toolbar {
            if folder != nil {
                // Its tabs are the middle of the toolbar.
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $page.tab) {
                        ForEach(tabs) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .uiTestID("folder.tabs")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    // What the web app's ⋯ beside its tabs holds: which tabs show.
                    Menu("Tabs", systemImage: "ellipsis") {
                        Section("Show Tabs") {
                            ForEach(FolderTab.optional) { tab in
                                Toggle(tab.title, isOn: Binding(
                                    get: { tabs.contains(tab) },
                                    set: { hiddenTabs = FolderTab.hiddenRaw(hiddenTabs, setting: tab, shown: $0) }))
                            }
                        }
                    }
                    .menuIndicator(.hidden)
                    .help("Choose which tabs this page shows")
                    .uiTestID("folder.tabsMenu")
                    Button { app.showingFolderSettings.toggle() } label: {
                        Label("Folder Settings", systemImage: "gearshape")
                    }
                    .help("Change name, instructions, model and knowledge for this folder")
                    .uiTestID("folder.settings.button")
                }
            }
        }
        .onChange(of: hiddenTabs) { if !tabs.contains(page.tab) { page.tab = .overview } }
        .task(id: folderId) {
            if !tabs.contains(page.tab) { page.tab = .overview }
            await page.load()
            prepareDraft()
        }
        .task(id: refreshKey) { await page.loadChats() }
        .onChange(of: page.settings.modelId) { prepareDraft() }
        .onChange(of: folder?.name) { _, name in if let name { page.noteName(name) } }
        .onDisappear {
            // A draft left on the folder's model goes back to the usual one with a chat started elsewhere.
            let draft: ChatController = app.draft
            if draft.chatId == nil, draft.isEmpty, draft.newChatFolderId != folderId,
               !page.settings.modelId.isEmpty, draft.composer.model == page.settings.modelId {
                draft.composer.model = app.selectedModelId
            }
            Task { await page.saveNow() }
        }
        .sheet(isPresented: $showingVoice) {
            VoiceModeView(chat: app.draft, model: app.draft.composer.model, codeInterpreter: app.draft.composer.codeInterpreter)
        }
        .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Rename") { if let chat = renaming { Task { await app.rename(chat.id, to: newTitle); await page.loadChats() } } }
            Button("Cancel", role: .cancel) {}
        }
        .uiTestContainer("folder.page")
    }

    private static var inset: CGFloat {
        #if os(macOS)
        PageMetrics.horizontalInset
        #else
        20
        #endif
    }

    /// The new chat this page's bar writes is the folder's: saved in it, on its model when it has one.
    private func prepareDraft() {
        let draft: ChatController = app.draft
        guard draft.chatId == nil, draft.isEmpty, app.selection == .folder(folderId) else { return }
        if draft.newChatFolderId != folderId { draft.newChatFolderId = folderId }
        let model = page.settings.modelId
        if !model.isEmpty, app.models.contains(where: { $0.id == model }) {
            draft.composer.model = model
        } else if draft.composer.model.isEmpty {
            draft.composer.model = app.selectedModelId
            draft.composer.codeInterpreter = app.codeInterpreterDefault
        }
    }

    // MARK: Tabs

    @ViewBuilder private var content: some View {
        switch page.tab {
        case .overview: overview
        case .chats: chatsTab
        case .knowledge: knowledgeTab
        }
    }

    private var overview: some View {
        @Bindable var page = page
        return VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: folder?.symbol ?? "folder")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Palette.secondaryText)
                    Text(folder?.name ?? "")
                        .font(look.uiFont.weight(.medium))
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                        .uiTestID("folder.name")
                }
                if let owner = folder?.ownerName {
                    Text("Shared by \(owner)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
                // One line about the folder, typed in place as on the web.
                if !readOnly || !page.settings.summary.isEmpty {
                    TextField("Summary", text: $page.settings.summary, prompt: Text("Add a short summary…"), axis: .vertical)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .font(look.uiFont)
                        .foregroundStyle(Palette.text)
                        .lineLimit(1...4)
                        .disabled(!page.loaded || readOnly)
                        .uiTestID("folder.summary")
                }
            }
            if !readOnly || !page.settings.description.isEmpty {
                section("Description") {
                    TextField("Description", text: $page.settings.description, prompt: Text("What this folder is for"), axis: .vertical)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .font(look.uiFont)
                        .foregroundStyle(Palette.text)
                        .lineLimit(1...8)
                        .disabled(!page.loaded || readOnly)
                        .uiTestID("folder.description")
                }
            }
            section("Chats", more: page.chats.count > Self.recentCount && tabs.contains(.chats) ? { page.tab = .chats } : nil) {
                chatList(Array(page.chats.prefix(Self.recentCount)))
            }
            if !subfolders.isEmpty {
                section("Folders") {
                    rows(subfolders) { sub in
                        Button { app.openFolder(sub.id) } label: {
                            row(symbol: sub.symbol, title: sub.name, detail: nil)
                        }
                        .buttonStyle(RowHoverButtonStyle())
                        .uiTestID("folder.subfolder.\(sub.id)")
                    }
                }
            }
            if !page.settings.files.isEmpty {
                section("Knowledge", more: tabs.contains(.knowledge) ? { page.tab = .knowledge } : nil) {
                    rows(Array(page.settings.files.prefix(Self.recentCount).enumerated()), id: \.offset) { _, file in
                        row(symbol: FolderKnowledge.symbol(file), title: file["name"]?.string ?? "File", detail: FolderKnowledge.kind(file))
                    }
                }
            }
        }
    }

    /// How many chats the Overview lists before Show All.
    private static let recentCount = 5

    private var chatsTab: some View {
        chatList(page.chats)
    }

    @ViewBuilder private func chatList(_ chats: [ChatSummary]) -> some View {
        if chats.isEmpty {
            notice(!page.chatsLoaded ? "Loading chats…"
                   : folder?.takesChats == true ? "No chats in this folder yet. Write a message below to start one."
                   : "No chats in this folder yet.")
                .uiTestID("folder.chats.empty")
        } else {
            rows(chats) { chat in
                FolderChatRow(chat: chat, onRename: { newTitle = chat.title; renaming = chat })
            }
        }
    }

    private var knowledgeTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            if page.settings.files.isEmpty {
                notice(page.loaded ? "Chats in this folder can use the knowledge added here." : "Loading knowledge…")
                    .uiTestID("folder.knowledge.empty")
            } else {
                rows(Array(page.settings.files.enumerated()), id: \.offset) { _, file in
                    HStack(spacing: 0) {
                        row(symbol: FolderKnowledge.symbol(file), title: file["name"]?.string ?? "File", detail: FolderKnowledge.kind(file))
                        if !readOnly {
                            Button("Remove", systemImage: "minus.circle") { page.settings.files.removeAll { $0 == file } }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                                .help("Remove from folder")
                                .padding(.trailing, 10)
                        }
                    }
                    .iconContextMenu {
                        if !readOnly {
                            Button("Remove from Folder", systemImage: "minus.circle") { page.settings.files.removeAll { $0 == file } }
                        }
                    }
                }
            }
            let addable = app.knowledge.filter { !page.settings.has($0) }
            if !readOnly, page.loaded, !addable.isEmpty {
                Menu("Add Knowledge", systemImage: "plus") {
                    ForEach(addable) { base in
                        Button(base.name, systemImage: "book.closed") { page.settings.set(base, on: true) }
                    }
                }
                .fixedSize()
                .uiTestID("folder.knowledge.add")
            }
        }
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, more: (() -> Void)? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(look.titleFont).foregroundStyle(Palette.secondaryText)
                Spacer()
                if let more {
                    Button("Show All", action: more).buttonStyle(.plain).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
            }
            content()
        }
    }

    /// Rows of one list; their hover fill reaches a little past the text on each side, so the text lines up with
    /// the headings.
    private func rows<Data: RandomAccessCollection, Row: View>(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row) -> some View
    where Data.Element: Identifiable {
        VStack(spacing: 0) { ForEach(data) { row($0) } }.padding(.horizontal, -FolderChatRow.padding)
    }

    private func rows<Data: RandomAccessCollection, ID: Hashable, Row: View>(_ data: Data, id: KeyPath<Data.Element, ID>,
                                                                             @ViewBuilder row: @escaping (Data.Element) -> Row) -> some View {
        VStack(spacing: 0) { ForEach(data, id: id) { row($0) } }.padding(.horizontal, -FolderChatRow.padding)
    }

    private func row(symbol: String, title: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Palette.secondaryText).frame(width: 18)
            Text(title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
            Spacer(minLength: 8)
            if let detail {
                Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
        }
        .padding(.horizontal, FolderChatRow.padding).padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The chat bar under the page: its message starts a chat in this folder.
    private var bar: some View {
        ChatBar(style: .inline, state: app.draft.composer, chat: app.draft,
                placeholder: "New chat in \(folder?.name ?? "this folder")", onVoice: { showingVoice = true })
            .frame(maxWidth: look.composerWidth)
            .padding(.bottom)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(Palette.canvas)
            .uiTestID("folder.bar")
    }
}

/// One chat in a folder's list: its title, a dot when it has news, and when it last changed. A click opens it;
/// its actions are in its right-click menu, as in the sidebar.
struct FolderChatRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let chat: ChatSummary
    var onRename: () -> Void
    static let padding: CGFloat = 10

    var body: some View {
        Button { app.selection = .chat(chat.id) } label: {
            HStack(spacing: 8) {
                if chat.pendingApproval == true {
                    SidebarChatDot(kind: .approval)
                } else if app.isUnread(chat) {
                    SidebarChatDot(kind: .unread)
                }
                Text(SkillMentions.readable(chat.title)).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 8)
                if app.isWorking(chat.id) {
                    SidebarWorkingIndicator()
                } else {
                    Text(chat.updatedDate.relativeDescription).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
            }
            .padding(.horizontal, Self.padding).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHoverButtonStyle())
        .iconContextMenu { ChatActions(chatId: chat.id, title: chat.title, onRename: onRename) }
        .uiTestID("folder.chat.\(chat.id)")
    }
}
