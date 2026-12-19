import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var columns: NavigationSplitViewVisibility = .all
    #if DEBUG
    @State private var debugValves: ValvesTarget?
    #endif

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
                .environment(\.sidebarHidden, columns == .detailOnly)
                #endif
        } detail: {
            NavigationStack {
                detail
                    .background(Palette.canvas)
                    .themedToolbar()
                    #if os(macOS)
                    // Pages that name themselves override this; otherwise the app's name would sit under the side pane's title.
                    .navigationTitle("")
                    .toolbar {
                        // The sidebar's Back and Forward, beside the sidebar button while the sidebar is hidden.
                        if columns == .detailOnly {
                            ToolbarItem(placement: .navigation) { BackForwardButtons() }
                        }
                    }
                    #endif
            }
        }
        #if os(macOS)
        .frame(minWidth: 760, minHeight: 480)
        #endif
        #if DEBUG
        .task {
            // Screenshot hooks: LINDA_SHOW=new|search|settings[:pane].
            #if os(macOS)
            if ProcessInfo.processInfo.environment["LINDA_SECRETS_CHECK"] != nil {
                // Reports only whether things work, never values or item names.
                print("CHECK sandboxed:", ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil,
                      "signedIn:", app.phase == .signedIn, "server set:", app.serverURL != nil,
                      "token saved:", app.secrets.hasToken, "vault:", app.secrets.vault)
                if app.secrets.hasToken {
                    await app.secrets.refresh()
                    switch app.secrets.status {
                    case .connected(let summary): print("CHECK op:", summary)
                    case .failed(let message): print("CHECK op failed:", message)
                    default: print("CHECK op:", app.secrets.status)
                    }
                    if let item = app.secrets.items.first {
                        await app.secrets.loadFields(item)
                        if let ref = app.secrets.items.first?.fields?.first?.reference {
                            do { let v = try await app.secrets.resolve(ref); print("CHECK read reference: ok,", v.isEmpty ? "empty" : "non-empty") }
                            catch { print("CHECK read reference failed:", error.localizedDescription) }
                        }
                    }
                }
                let config = try? Secrets.configDirectory()
                let mode = (try? FileManager.default.attributesOfItem(atPath: config?.path ?? ""))?[.posixPermissions] as? Int
                print("CHECK op config:", config?.path ?? "nil", String(mode ?? 0, radix: 8))
            }
            #endif
            if ProcessInfo.processInfo.environment["LINDA_SIDEBAR"] == "hidden" { columns = .detailOnly }
            guard let show = ProcessInfo.processInfo.environment["LINDA_SHOW"] else { return }
            try? await Task.sleep(for: .seconds(2))
            switch show {
            case "new": app.selection = .newChat
            case "search": app.selection = .search
            case "plugins": app.openSettings(.tools)
            case "firstchat":
                try? await Task.sleep(for: .seconds(2))
                if let first = app.chats.first { app.selection = .chat(first.id) }
            case let value where value.hasPrefix("valves:"):
                let id = String(value.dropFirst(7))
                debugValves = ValvesTarget(collection: "tools", id: id, name: id, user: true)
            case "web":
                app.openSource = SourceSelection(citation: Citation(id: "sample", number: 1, title: "Example Domain", url: URL(string: "https://example.com"),
                                                                    fileId: nil, external: true, sourceType: "web", passages: []), passages: [])
            case "artifact":
                app.openArtifact = Artifact(title: "Sample page", language: "html", code: "<h1>Hello</h1><p>A sample artifact.</p>")
            case "dumpchat":
                let query = ProcessInfo.processInfo.environment["LINDA_DUMP_QUERY"] ?? ""
                let out = ProcessInfo.processInfo.environment["LINDA_DUMP_OUT"] ?? "/tmp/chat.json"
                if let api = app.api, let found = try? await api.searchChats(query) {
                    print("DUMP found", found.map { "\($0.id) \($0.title)" })
                    let index = Int(ProcessInfo.processInfo.environment["LINDA_DUMP_INDEX"] ?? "") ?? 0
                    if found.indices.contains(index), let record = try? await api.chat(found[index].id),
                       let data = try? JSONEncoder().encode(record.chat) {
                        try? data.write(to: URL(fileURLWithPath: out))
                        print("DUMP wrote", data.count)
                    }
                    if found.indices.contains(index) { app.selection = .chat(found[index].id) }
                }
            case "subagents":
                // Opens the first chat matching LINDA_DUMP_QUERY and its first sub-agent's thread.
                let query = ProcessInfo.processInfo.environment["LINDA_DUMP_QUERY"] ?? ""
                if let api = app.api, let found = try? await api.searchChats(query), let first = found.first {
                    app.selection = .chat(first.id)
                    let chat = app.controller(for: first.id)
                    await chat.load()
                    let threads = SubAgentThread.threads(in: chat)
                    print("SUBAGENTS", first.title, threads.map { "\($0.id) \($0.title) \($0.status)" })
                    if ProcessInfo.processInfo.environment["LINDA_SUBAGENT_LIST"] != nil { app.showSubAgents() }
                    else if let thread = threads.first { app.openSubAgentThread(thread.id) }
                }
            case "chat":
                for _ in 0..<40 where app.chats.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                if let first = app.chats.first { app.selection = .chat(first.id) }
                if let seed = ProcessInfo.processInfo.environment["LINDA_TOOLS_SEED"], let first = app.chats.first {
                    app.controller(for: first.id).machineId = seed
                    print("LINDA tools seeded", first.id)
                }
            default:
                if show.hasPrefix("settings") {
                    app.openSettings(SettingsPane(rawValue: String(show.dropFirst(9))) ?? .general)
                }
            }
        }
        #endif
        .overlay {
            if app.showingSearch {
                SearchPalette().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: app.showingSearch)
        .overlay {
            if let editor = app.workspaceEditor {
                WorkspaceEditorOverlay(editor: editor).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: app.workspaceEditor?.id)
        .background {
            Button("Search") { app.showingSearch.toggle() }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
        }
        .sheet(isPresented: $app.showingSettings) {
            #if os(macOS)
            SettingsView()
            #else
            NavigationStack { SettingsView() }
            #endif
        }
        #if os(iOS)
        .inspector(isPresented: Binding(get: { app.hasPanel },
                                        set: { if !$0 { app.openSource = nil; app.openArtifact = nil; app.openSubAgents = nil; app.openDocument = nil } })) {
            sidePanel.inspectorColumnWidth(min: 360, ideal: 450, max: 1400)
        }
        #endif
        #if DEBUG
        .sheet(item: $debugValves) { ValvesSheet(target: $0) }
        #endif
        // Plugins' toasts (`notification` events).
        .overlay(alignment: .top) { NoticeStack().padding(.horizontal, 16) }
        .alert("Delete chat?", isPresented: Binding(
            get: { app.deleteAsk != nil }, set: { if !$0 { app.deleteAsk = nil } }
        ), presenting: app.deleteAsk) { id in
            Button("Delete", role: .destructive) { Task { await app.delete(id) } }
            Button("Cancel", role: .cancel) {}
        } message: { id in
            Text("This deletes \u{201C}\(app.chatSummary(id)?.title ?? app.loadedController(for: id)?.title ?? "this chat")\u{201D} and its threads. It can't be undone.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.lastError ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        #if DEBUG
        if let sample = ProcessInfo.processInfo.environment["LINDA_SAMPLE"] {
            ScrollView { MarkdownText(sample).frame(width: 680).padding(40) }
                .task {
                    if let code = sample.components(separatedBy: "```html\n").dropFirst().first?.components(separatedBy: "```").first {
                        app.openArtifact = Artifact(title: CodeBlock.title(of: code, language: "html"), language: "html", code: code)
                    }
                }
        } else { realDetail }
        #else
        realDetail
        #endif
    }

    @ViewBuilder private var realDetail: some View {
        #if os(macOS)
        // The artifact or source beside the page. Its buttons are real toolbar items
        // (so they click in the title bar); a page wider than its share gives way instead of pushing.
        PanelSplit(showing: app.hasPanel && !app.panelCollapsed, expanded: app.panelExpanded && app.openDocument != nil) {
            pageDetail.frame(minWidth: 0).clipped()
        } panel: {
            sidePanel.environment(\.inTitleBar, true)
        }
        .toolbar {
            if app.hasPanel && app.panelCollapsed {
                ToolbarItem(placement: .primaryAction) {
                    Button { withAnimation(.snappy) { app.panelCollapsed = false } } label: {
                        Label("Show Panel", systemImage: "sidebar.right")
                    }
                    .help("Show \(app.panelTitle)")
                }
            }
        }
        #else
        pageDetail
        #endif
    }

    /// The artifact, source or sub-agent thread beside the page.
    @ViewBuilder private var sidePanel: some View {
        if let artifact = app.openArtifact {
            ArtifactPanel(artifact: artifact).id(artifact.id).uiTestContainer("artifact.panel")
        } else if let selection = app.openSource {
            SourcePanel(selection: selection).id(selection.id)
        } else if let subAgents = app.openSubAgents {
            SubAgentPanel(state: subAgents)
        } else if let document = app.openDocument {
            DocumentPanel(state: document).id(document.panelId)
        }
    }

    private var chatController: ChatController {
        // Made when the chat was opened; making it here would change state during the view update.
        if case .chat(let id) = app.selection { return app.loadedController(for: id) ?? app.controller(for: id) }
        return app.draft
    }

    @ViewBuilder private var pageDetail: some View {
        switch app.selection {
        case .search:
            SearchView()
        case .library:
            LibraryView()
        case .automations:
            AutomationsView()
        default:
            // One place for a chat, keyed by its controller: a new chat that gets its id stays the same
            // page (same composer, focus and scroll position) instead of being rebuilt mid-reply.
            let chat = chatController
            ChatView(chat: chat)
                .id(chat.id)
        }
    }
}

#if os(macOS)
/// The page and a panel beside it, split by a divider you can drag. The panel's width is remembered,
/// and it gives way when the window narrows so the page keeps a readable width; it never holds the window open.
private struct PanelSplit<Page: View, Panel: View>: View {
    let showing: Bool
    /// The panel takes the whole width, as when the window is too narrow for both.
    var expanded = false
    @ViewBuilder var page: Page
    @ViewBuilder var panel: Panel
    @AppStorage("panel.width") private var stored: Double = 560
    @State private var dragStart: Double?
    @State private var hoveringHandle = false

    private static var pageMin: CGFloat { 520 }
    private static var panelMin: CGFloat { 340 }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            let maxPanel = max(Self.panelMin, total - Self.pageMin)
            let width = min(max(CGFloat(stored), Self.panelMin), maxPanel)
            // Too narrow for both: the panel takes the whole width until the window grows again.
            let onlyPanel = showing && (expanded || total < Self.pageMin + Self.panelMin)
            HStack(spacing: 0) {
                if !onlyPanel {
                    page.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                }
                if showing {
                    if !onlyPanel { handle(maxPanel: maxPanel) }
                    panel
                        .frame(width: onlyPanel ? total : width)
                        .frame(maxHeight: .infinity)
                        // Whatever the panel holds stays inside it: content wider than the panel (a wide picture)
                        // must not spill over the page and cover the chat bar.
                        .clipped()
                        .transition(.move(edge: .trailing))
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: showing)
        .animation(.snappy(duration: 0.25), value: expanded)
    }

    private func handle(maxPanel: CGFloat) -> some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .onHover { inside in
                        hoveringHandle = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = dragStart ?? min(stored, Double(maxPanel))
                            dragStart = start
                            stored = min(max(start - value.translation.width, Double(Self.panelMin)), Double(maxPanel))
                        }
                        .onEnded { _ in dragStart = nil })
                    .onTapGesture(count: 2) { stored = 560 }
            }
    }
}
#endif

#if os(macOS)
/// The window's title while a pane fills it (the chat, which names the window otherwise, is set aside).
private struct ExpandedPanelTitle: ViewModifier {
    let active: Bool
    let title: String
    let subtitle: String?
    func body(content: Content) -> some View {
        if active { content.navigationTitle(title).navigationSubtitle(subtitle ?? "") } else { content }
    }
}
#endif

extension EnvironmentValues {
    /// A side pane whose header shares the window's title bar.
    @Entry var inTitleBar = false
}

/// The title-bar items over the side pane on the Mac: its title, then Hide and Close as native toolbar buttons.
struct PanelToolbar<Actions: ToolbarContent>: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.inTitleBar) private var inTitleBar
    let icon: String
    let title: String
    var subtitle: String? = nil
    /// How many of the pane's own buttons sit in the toolbar over the title, so the title stops short of them.
    var actionCount = 0
    var close: () -> Void
    @ToolbarContentBuilder var actions: () -> Actions

    func body(content: Content) -> some View {
        #if os(macOS)
        if inTitleBar {
            VStack(spacing: 0) {
                // Level with the window controls; the pane's buttons are toolbar items above it.
                // Filling the window, the pane is under the window's own title, which then says what it shows.
                HStack(spacing: 6) {
                    if !app.panelExpanded {
                        Image(systemName: icon).foregroundStyle(Palette.secondaryText)
                        Text(title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                        if let subtitle { Text(subtitle).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .padding(.trailing, 16 + CGFloat(actionCount + 2) * 38)
                .frame(height: 52)
                .allowsHitTesting(false)
                Divider()
                content
            }
            .toolbar {
                if !app.panelCollapsed {
                    actions()
                    ToolbarItemGroup {
                        Button { withAnimation(.snappy) { app.panelCollapsed = true } } label: { Label("Hide Panel", systemImage: "sidebar.right") }
                            .help("Hide panel")
                        Button(action: close) { Label("Close", systemImage: "xmark") }
                            .help("Close")
                            .uiTestID("panel.close")
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .modifier(ExpandedPanelTitle(active: app.panelExpanded, title: title, subtitle: subtitle))
        } else {
            content
        }
        #else
        content
        #endif
    }
}
