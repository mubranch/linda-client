import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var columns: NavigationSplitViewVisibility = .all
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    #endif
    #if os(macOS)
    /// The usable width of the screen the window is on, so the pane beside the page can't hold the window wider
    /// than the screen (the inspector keeps the width it was dragged to, and the window can't go under it).
    @State private var screenWidth: CGFloat = 0
    /// The page and sidebar's least width beside the pane.
    private static let pageRoom: CGFloat = 640
    /// The page's width while no pane is open: what the two sides of a split share.
    @State private var pageRoomNow: CGFloat = 0
    /// A second chat opens on half of that; anything else (a source, settings) on its own 500 pt.
    private var paneIdeal: CGFloat {
        guard app.openSubAgents != nil, pageRoomNow > 0 else { return min(500, paneMax) }
        return min(max(340, (pageRoomNow / 2).rounded()), paneMax)
    }
    private var paneMax: CGFloat { screenWidth > 0 ? max(340, screenWidth - Self.pageRoom) : 1400 }
    #endif
    #if DEBUG
    @State private var debugValves: ValvesTarget?
    #endif

    /// On the Mac an editor opened from Settings (a prompt, a skill) shows over the Settings window, not under it here.
    private var editorShowsInSettings: Bool {
        #if os(macOS)
        app.showingSettings
        #else
        false
        #endif
    }

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 280, ideal: 300, max: 360)
                .environment(\.sidebarHidden, columns == .detailOnly)
                #endif
        } detail: {
            NavigationStack {
                detail
                    .background(Palette.canvas)
                    .themedToolbar()
                    .bareWindowToolbar()
                    #if os(macOS)
                    // Pages that name themselves override this; otherwise the app's name would sit under the side pane's title.
                    .navigationTitle("")
                    .toolbar {
                        // The sidebar's Back and Forward, beside the sidebar button while the sidebar is hidden.
                        if columns == .detailOnly { BackForwardItems(placement: .navigation, gapAfter: false) }
                    }
                    #endif
            }
        }
        #if os(macOS)
        // Search is in the page's part of the title bar, so it stays when the sidebar is hidden and when a pane
        // is open (the page's toolbar places it). A page with its
        // own search field (Automations) shows that one instead.
        #if os(macOS)
        .frame(minWidth: Self.pageRoom, minHeight: 480)
        #else
        .frame(minWidth: 760, minHeight: 480)
        #endif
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
            if let editor = app.workspaceEditor, !editorShowsInSettings {
                WorkspaceEditorOverlay(editor: editor).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: app.workspaceEditor?.id)
        #if os(macOS)
        // Settings is a window of its own on the Mac (the "settings" scene in LindaApp).
        .onChange(of: app.settingsRequests) { openWindow(id: "settings") }
        .onChange(of: app.showingSettings) { _, shown in
            if shown { openWindow(id: "settings") } else { dismissWindow(id: "settings") }
        }
        #else
        .sheet(isPresented: $app.showingSettings) {
            NavigationStack { SettingsView() }
        }
        #endif
        #if os(iOS)
        .inspector(isPresented: Binding(get: { app.hasPanel },
                                        set: { if !$0 { app.openSource = nil; app.openArtifact = nil; app.openSubAgents = nil } })) {
            sidePanel.inspectorColumnWidth(min: 360, ideal: 450, max: 1400)
        }
        #elseif os(macOS)
        // The pane beside the page is the window's inspector, so the toolbar over it is its own: the page's
        // buttons stay over the page and the pane's over the pane.
        .inspector(isPresented: Binding(get: { app.hasPanel && !app.panelCollapsed },
                                        set: { _ in })) {
            // Filling the window, the pane is the page: it must not also be here, or its toolbar shows twice.
            sidePanel.environment(\.inTitleBar, true)
                .inspectorColumnWidth(min: 340, ideal: paneIdeal, max: paneMax)
        }
        .background(ScreenFit(screenWidth: $screenWidth, pane: app.hasPanel, need: Self.pageRoom + paneIdeal))
        .background(HalfPane(open: app.openSubAgents != nil && !app.panelCollapsed))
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
        .alert("Delete \(app.deleteAskMany?.count ?? 0) chats?", isPresented: Binding(
            get: { app.deleteAskMany != nil }, set: { if !$0 { app.deleteAskMany = nil } }
        ), presenting: app.deleteAskMany) { ids in
            Button("Delete", role: .destructive) { Task { await app.delete(ids) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This deletes the selected chats and their threads. It can't be undone.")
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
        // A click in the main column makes it the one in use again (the sidebar marks its chat).
        pageDetail.onClickInside { if app.splitFocused { app.splitFocused = false } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !app.hasPanel { pageRoomNow = $0 } }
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
        } else if app.chatSettingsShown {
            #if os(macOS)
            ChatSettingsPanel(chat: chatController)
            #endif
        } else if let folderId = app.folderSettingsShown {
            // A folder's settings: a pane of their own, never the chat's.
            #if os(macOS)
            FolderSettingsPanel(folderId: folderId).id(folderId)
            #endif
        }
    }

    private var chatController: ChatController {
        // Made when the chat was opened; making it here would change state during the view update.
        if case .chat(let id) = app.selection { return app.loadedController(for: id) ?? app.controller(for: id) }
        return app.draft
    }

    @ViewBuilder private var pageDetail: some View {
        switch app.selection {
        case .automations:
            AutomationsView()
        case .notifications:
            NotificationsView()
        case .folder(let id):
            FolderPage(folderId: id).id(id)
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
/// Reports the usable width of the window's screen, and brings a window that is wider than its screen back onto it
/// (one restored from, or moved off, a larger display).
/// Opens a sub-agent's pane at half of the room beside the sidebar (he asked for 50/50 by default). The
/// inspector takes its ideal width only the first time it shows and after that the width it last had, so
/// the divider is moved here each time the pane opens; it can still be dragged afterwards.
private struct HalfPane: NSViewRepresentable {
    var open: Bool

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        guard view.open != open else { return }
        view.open = open
        guard open else { return }
        // Once the pane is in, and again when its slide has ended.
        for delay in [0.05, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak view] in view?.halve() }
        }
    }

    final class Probe: NSView {
        var open = false

        func halve() {
            guard open, let root = window?.contentView, let split = Self.widestSplit(in: root) else { return }
            let panes = split.arrangedSubviews.filter { !$0.isHidden && $0.frame.width > 1 }
            guard panes.count >= 2, let index = split.arrangedSubviews.firstIndex(of: panes[panes.count - 1]), index > 0 else { return }
            let page = panes[panes.count - 2], pane = panes[panes.count - 1]
            let middle = page.frame.minX + ((page.frame.width + pane.frame.width) / 2).rounded()
            guard abs(pane.frame.minX - middle) > 2 else { return }
            split.setPosition(middle, ofDividerAt: index - 1)
        }

        /// The window's split view with side-by-side panes that is widest: the one holding the page and its pane.
        private static func widestSplit(in view: NSView) -> NSSplitView? {
            var best: NSSplitView?
            func walk(_ view: NSView) {
                if let split = view as? NSSplitView, split.isVertical, split.arrangedSubviews.count >= 2,
                   split.frame.width > (best?.frame.width ?? 0) { best = split }
                view.subviews.forEach(walk)
            }
            walk(view)
            return best
        }
    }
}

private struct ScreenFit: NSViewRepresentable {
    @Binding var screenWidth: CGFloat
    /// Whether a pane is open: opening one widens the window, which must stay on the screen.
    var pane = false
    /// The least window width that holds the page and the pane at the width it opens on.
    var need: CGFloat = 0

    func makeNSView(context: Context) -> Probe {
        Probe(report: { width in
            #if DEBUG
            // Tests: LINDA_SCREEN_WIDTH stands in for a smaller screen.
            if let fake = ProcessInfo.processInfo.environment["LINDA_SCREEN_WIDTH"].flatMap(Double.init) { screenWidth = fake; return }
            #endif
            screenWidth = width
        })
    }
    func updateNSView(_ view: Probe, context: Context) {
        view.need = need
        if view.pane != pane {
            view.pane = pane
            if pane { view.settle(from: view.window?.frame.width ?? 0) }
            view.fit()
        }
    }

    final class Probe: NSView {
        let report: (CGFloat) -> Void
        var pane = false
        var need: CGFloat = 0
        private var observers: [NSObjectProtocol] = []
        init(report: @escaping (CGFloat) -> Void) { self.report = report; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didChangeScreenNotification, NSApplication.didChangeScreenParametersNotification] {
                let object: Any? = name == NSWindow.didChangeScreenNotification ? window : nil
                observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.fit() }
                })
            }
            fit()
        }

        /// A pane that opens in a narrow window makes it grow by the pane's whole width. It only needs to grow as
        /// far as the page and the pane need, so it comes back to that (or to the width it had, if that was more).
        func settle(from before: CGFloat) {
            // Twice: a pane that loads first widens the window a moment later.
            for delay in [0.35, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.pane, let window = self.window, !window.styleMask.contains(.fullScreen), before > 0 else { return }
                let target = max(before, self.need)
                guard window.frame.width > target + 1 else { return }
                var frame = window.frame
                frame.size.width = target
                window.setFrame(frame, display: true, animate: true)
            } }
        }

        func fit() {
            guard let window, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
            let width = visible.width
            DispatchQueue.main.async { [report] in report(width) }
            // After the pane has taken its new limit, so the window's least width lets it come back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak window] in
                guard let window, !window.styleMask.contains(.fullScreen),
                      let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
                var frame = window.frame
                guard frame.width > visible.width || frame.maxX > visible.maxX else { return }
                frame.size.width = min(frame.width, visible.width)
                frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
                window.setFrame(frame, display: true, animate: false)
            }
        }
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
    var close: () -> Void
    @ToolbarContentBuilder var actions: () -> Actions

    func body(content: Content) -> some View {
        #if os(macOS)
        if inTitleBar {
            // The pane's part of the title bar is its own: its buttons, then Close at the far end. No title, as on
            // every page of the main window.
            content
                .toolbar {
                    actions()
                    ToolbarItem { Spacer() }
                    ToolbarItem {
                        Button(action: close) { Label("Close", systemImage: "xmark") }
                            .help("Close \(title)")
                            .uiTestID("panel.close")
                    }
                }
        } else {
            content
        }
        #else
        content
        #endif
    }
}


extension View {
    /// A page's title. On the Mac the main window's toolbar shows no title on any page, so its buttons float on
    /// their own; the iPhone and iPad keep it in the navigation bar.
    func pageTitle(_ title: String) -> some View {
        #if os(macOS)
        navigationTitle("")
        #else
        navigationTitle(title)
        #endif
    }
}

/// A gap between two groups of toolbar buttons, so each group is a capsule of its own.
struct ToolbarGap: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, iOS 26, visionOS 26, *) {
            ToolbarSpacer(.fixed)
        } else {
            ToolbarItem { Color.clear.frame(width: 4) }
        }
    }
}
