import Foundation
import SwiftUI
import Testing
@testable import Linda
#if os(macOS)
import AppKit
#endif

/// Folders as Open WebUI 0.14 has them: a page of their own with a chat bar, settings saved from a pane beside
/// it, and folders that move into each other. Everything against the stubbed server; no real folder is touched.
@Suite(.serialized) @MainActor struct FolderPageTests {
    static let folderList = #"""
    [{"id":"work","name":"Work","is_expanded":true,"created_at":1,"updated_at":5},
     {"id":"clients","name":"Clients","parent_id":"work","is_expanded":false,"created_at":2,"updated_at":4},
     {"id":"acme","name":"Acme","parent_id":"clients","is_expanded":false,"created_at":2,"updated_at":4},
     {"id":"travel","name":"Travel","is_expanded":false,"created_at":3,"updated_at":3}]
    """#
    static let workFolder = #"""
    {"id":"work","name":"Work","data":{"summary":"Everything for the office","description":"Plans, notes and client work.",
     "model_ids":["m1","m2"],"machine_id":"box","working_directory":"/srv/work","system_prompt":"Be brief","memory":"folder",
     "share_mode":"private","files":[{"type":"collection","id":"k1","name":"Handbook","description":""},{"type":"file","id":"x","name":"Pricing.pdf"}]}}
    """#
    static let workChats = #"""
    [{"id":"c1","title":"Quarterly plan","updated_at":1798000000,"created_at":1797000000,"last_read_at":1798000001},
     {"id":"c2","title":"Offer for Acme","updated_at":1798100000,"created_at":1797000000},
     {"id":"c3","title":"Hiring notes","updated_at":1797500000,"created_at":1797000000,"last_read_at":1797500001}]
    """#

    /// An app talking to the stub, with the folders above loaded.
    private func makeApp() async -> AppModel {
        StubServer.routes = [
            "GET /api/v1/folders/": (200, Self.folderList),
            "GET /api/v1/folders/work": (200, Self.workFolder),
            "GET /api/v1/chats/pinned": (200, "[]"),
            "POST /api/v1/folders/work/update": (200, Self.workFolder),
            "POST /api/v1/folders/clients/update/parent": (200, "{}"),
            "DELETE /api/v1/folders/work": (200, "true"),
        ]
        StubServer.pagedRoutes = [
            "GET /api/v1/chats/?page=1": #"[{"id":"r1","title":"Dinner ideas","updated_at":1798200000,"created_at":1797000000}]"#,
            "GET /api/v1/chats/folder/work/list?page=1": Self.workChats,
        ]
        StubServer.bodies = [:]
        let app = AppModel()
        app.useForTesting(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        app.setModelsForTesting([AIModel(id: "m0", name: "Usual"), AIModel(id: "m1", name: "Careful")])
        await app.reloadChats()
        return app
    }

    private func withStub<T>(_ body: () async throws -> T) async rethrows -> T {
        URLProtocol.registerClass(StubServer.self)
        defer { URLProtocol.unregisterClass(StubServer.self); StubServer.routes = [:]; StubServer.pagedRoutes = [:] }
        return try await body()
    }

    @Test func settingsReadAndSendWhatTheWebAppDoes() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(Self.workFolder.utf8))
        var settings = FolderSettings(json: json)
        #expect(settings.summary == "Everything for the office" && settings.description == "Plans, notes and client work.")
        #expect(settings.modelId == "m1" && settings.machineId == "box" && settings.workingDirectory == "/srv/work")
        #expect(settings.memoryFolderOnly && settings.files.count == 2)
        // The second model the web app holds stays; what Linda doesn't edit (sharing) isn't sent, so the server keeps it.
        #expect(settings.data["model_ids"]?.array?.compactMap(\.string) == ["m1", "m2"])
        #expect(settings.data["share_mode"] == nil && settings.data["memory"]?.string == "folder")
        // Without a machine there is no directory, and both go as null, as the web's editor sends them.
        settings.machineId = ""
        settings.memoryFolderOnly = false
        settings.modelId = ""
        #expect(settings.data["machine_id"] == .null && settings.data["working_directory"] == .null && settings.data["memory"] == .null)
        #expect(settings.data["model_ids"]?.array?.isEmpty == true)
    }

    @Test func tabsCanBeHiddenButNotOverview() {
        #expect(FolderTab.shown(hidden: "") == [.overview, .chats, .knowledge])
        var raw = FolderTab.hiddenRaw("", setting: .knowledge, shown: false)
        raw = FolderTab.hiddenRaw(raw + ",library", setting: .chats, shown: false)
        raw = FolderTab.hiddenRaw(raw, setting: .chats, shown: true)
        #expect(FolderTab.shown(hidden: raw) == [.overview, .chats])
        #expect(FolderTab.shown(hidden: "overview,chats") == [.overview, .knowledge])
        #expect(FolderTab.shown(hidden: FolderTab.hiddenRaw(raw, setting: .knowledge, shown: true)) == [.overview, .chats, .knowledge])
    }

    @Test func aFolderOpensAsAPageWhoseNewChatIsInTheFolder() async {
        await withStub {
            let app = await makeApp()
            #expect(app.folders.map(\.id) == ["work", "clients", "acme", "travel"])
            app.openFolder("work")
            #expect(app.selection == .folder("work"))
            #expect(app.draft.newChatFolderId == "work")
            // Its settings are a pane of their own: they and the chat's settings close each other.
            app.showingFolderSettings = true
            #expect(app.folderSettingsShown == "work" && !app.chatSettingsShown)
            app.showingChatSettings = true
            #expect(app.folderSettingsShown == nil && !app.showingFolderSettings)
            // Beside a folder's page the chat's settings don't show.
            #expect(!app.chatSettingsShown)
            app.openFolderSettings("travel")
            #expect(app.selection == .folder("travel") && app.folderSettingsShown == "travel" && !app.showingChatSettings)
            #expect(app.draft.newChatFolderId == "travel")
            // New Chat starts outside the folder again, and the folder's settings go with its page.
            app.selection = .newChat
            #expect(app.draft.newChatFolderId == nil && !app.showingFolderSettings)
        }
    }

    @Test func thePageLoadsTheFoldersChatsNewestFirstAndSavesChanges() async throws {
        try await withStub {
            let app = await makeApp()
            let page = app.folderPage(for: "work")
            #expect(page === app.folderPage(for: "work"))
            await page.load()
            await page.loadChats()
            #expect(page.loaded && page.settings.summary == "Everything for the office")
            #expect(page.chats.map(\.id) == ["c2", "c1", "c3"])
            // Nothing is sent until something changes.
            await page.saveNow()
            #expect(StubServer.bodies["POST /api/v1/folders/work/update"] == nil)
            page.settings.summary = "Office things"
            page.settings.set(KnowledgeBase(id: "k1", name: "Handbook", description: "", updatedAt: nil), on: false)
            #expect(page.hasUnsavedChanges)
            // A reload while a change waits keeps the change.
            await page.load()
            #expect(page.settings.summary == "Office things")
            await page.saveNow()
            let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubServer.bodies["POST /api/v1/folders/work/update"]))
            #expect(body["name"]?.string == "Work" && body["data"]?["summary"]?.string == "Office things")
            #expect(body["data"]?["files"]?.array?.compactMap { $0["id"]?.string } == ["x"])
            #expect(body["data"]?["system_prompt"]?.string == "Be brief")
            #expect(!page.hasUnsavedChanges && page.saveError == nil)
            // A name cleared mid-edit isn't saved.
            StubServer.bodies = [:]
            page.settings.name = "  "
            await page.saveNow()
            #expect(StubServer.bodies["POST /api/v1/folders/work/update"] == nil && page.hasUnsavedChanges)
        }
    }

    @Test func aChangeIsSavedByItselfAfterAMoment() async throws {
        try await withStub {
            let app = await makeApp()
            let page = app.folderPage(for: "work")
            page.saveDelay = .milliseconds(20)
            await page.load()
            page.settings.description = "New words"
            for _ in 0..<200 where page.hasUnsavedChanges { try await Task.sleep(for: .milliseconds(10)) }
            let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubServer.bodies["POST /api/v1/folders/work/update"]))
            #expect(body["data"]?["description"]?.string == "New words")
        }
    }

    @Test func aSaveTheServerRefusesIsSaidAndKept() async {
        await withStub {
            let app = await makeApp()
            StubServer.routes["POST /api/v1/folders/work/update"] = (400, #"{"detail":"Folder already exists"}"#)
            let page = app.folderPage(for: "work")
            await page.load()
            page.settings.name = "Travel"
            await page.saveNow()
            #expect(page.saveError?.isEmpty == false && page.hasUnsavedChanges)
        }
    }

    @Test func foldersMoveIntoEachOtherButNotIntoThemselves() async throws {
        try await withStub {
            let app = await makeApp()
            #expect(app.canMoveFolder("clients", toParent: "travel"))
            #expect(app.canMoveFolder("clients", toParent: nil))
            // Not where it is, not into itself, not into a folder under it, not into one that isn't there.
            #expect(!app.canMoveFolder("clients", toParent: "work"))
            #expect(!app.canMoveFolder("clients", toParent: "clients"))
            #expect(!app.canMoveFolder("work", toParent: "acme"))
            #expect(!app.canMoveFolder("work", toParent: nil))
            #expect(!app.canMoveFolder("clients", toParent: "gone"))
            // A folder someone shared isn't moved, and takes none.
            app.showFolderAsSharedForTesting("travel", owner: "Dana", writeAccess: true)
            #expect(!app.canMoveFolder("clients", toParent: "travel") && !app.canMoveFolder("travel", toParent: "work"))

            await app.moveFolder("clients", toParent: nil)
            let body = try JSONDecoder().decode(JSONValue.self, from: try #require(StubServer.bodies["POST /api/v1/folders/clients/update/parent"]))
            #expect(body["parent_id"] == .null)
            StubServer.bodies = [:]
            await app.moveFolder("work", toParent: "acme")
            #expect(StubServer.bodies.isEmpty)
        }
    }

    @Test func dragsCarryChatsAndFoldersApart() {
        let items = [SidebarDrag.payload("c1"), SidebarDrag.folderPayload("work"), "some text", SidebarDrag.folderPrefix]
        #expect(SidebarDrag.chatIds(items) == ["c1"])
        #expect(SidebarDrag.folderIds(items) == ["work"])
    }

    @Test func deletingTheOpenFolderLeavesItsPage() async {
        await withStub {
            let app = await makeApp()
            app.openFolder("travel")
            app.openFolder("acme")
            app.openFolderSettings("work")
            StubServer.routes["GET /api/v1/folders/"] = (200, #"[{"id":"travel","name":"Travel","is_expanded":false,"created_at":3,"updated_at":3}]"#)
            await app.deleteFolder("work")
            #expect(app.selection == .newChat && app.folderSettingsShown == nil)
            #expect(app.draft.newChatFolderId == nil)
            // Back doesn't return to it or to a folder that went with it.
            app.goBack()
            #expect(app.selection == .folder("travel"))
        }
    }

    #if os(macOS)
    // MARK: Pictures

    /// The whole window, drawn from the stubbed folders: MainView in a real (never shown) window, title bar included.
    private func window(_ app: AppModel, dark: Bool, size: CGSize = CGSize(width: 1240, height: 780)) -> (NSWindow, NSHostingView<AnyView>) {
        let look = Look().transient()
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        let root = AnyView(MainView().environment(app).environment(look).environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: size.width, height: size.height))
        let host = NSHostingView(rootView: root)
        host.appearance = appearance
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.appearance = appearance
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    private func picture(of window: NSWindow) -> Data? {
        guard let frame = window.contentView?.superview else { return nil }
        frame.layoutSubtreeIfNeeded()
        guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    private func settle(_ seconds: TimeInterval) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private static func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderFolderWindow() async {
        await withStub {
            let app = await makeApp()
            StubServer.routes["GET /api/v1/folders/travel"] = (200, #"{"id":"travel","name":"Travel","data":{}}"#)
            for dark in [false, true] {
                app.selection = .newChat
                app.openFolder("work")
                let (window, _) = window(app, dark: dark)
                await settle(1.5)
                if let png = picture(of: window) { Attachment.record(Attachment(png, named: "folder-1-page-\(dark ? "dark" : "light").png")) }
                app.folderPage(for: "work").tab = .chats
                await settle(0.6)
                if let png = picture(of: window) { Attachment.record(Attachment(png, named: "folder-2-chats-\(dark ? "dark" : "light").png")) }
                app.folderPage(for: "work").tab = .knowledge
                await settle(0.6)
                if let png = picture(of: window) { Attachment.record(Attachment(png, named: "folder-3-knowledge-\(dark ? "dark" : "light").png")) }
                app.folderPage(for: "work").tab = .overview
                app.showingFolderSettings = true
                await settle(1.2)
                if let png = picture(of: window) { Attachment.record(Attachment(png, named: "folder-4-settings-\(dark ? "dark" : "light").png")) }
                app.showingFolderSettings = false
                window.contentView = nil
            }
        }
    }

    /// One view alone in a plain window, for the parts the whole window's picture doesn't draw off screen (the
    /// sidebar's list and the pane beside the page).
    private func part<V: View>(_ view: V, app: AppModel, dark: Bool, size: CGSize) async -> Data? {
        let look = Look().transient()
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Palette.canvas)
            .environment(app).environment(look).environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = appearance
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        await settle(1.2)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        var data: Data?
        appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        window.contentView = nil
        return data
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderSidebarAndSettings() async {
        await withStub {
            let app = await makeApp()
            app.openFolder("work")
            let page = app.folderPage(for: "work")
            await page.load()
            for dark in [false, true] {
                let name = dark ? "dark" : "light"
                if let png = await part(NavigationStack { SidebarView() }, app: app, dark: dark, size: CGSize(width: 300, height: 520)) {
                    Attachment.record(Attachment(png, named: "folder-5-sidebar-\(name).png"))
                }
                if let png = await part(FolderSettingsForm(page: page), app: app, dark: dark, size: CGSize(width: 420, height: 760)) {
                    Attachment.record(Attachment(png, named: "folder-6-settings-pane-\(name).png"))
                }
            }
        }
    }

    /// A folder's row is a row of the list as a chat's is: picking it (a click, or the arrow keys moving onto
    /// it) opens the folder's page.
    @Test func aFolderRowIsPickedAsAnyRowOfTheList() async throws {
        try await withStub {
            let app = await makeApp()
            app.selection = .newChat
            let (window, host) = window(app, dark: false)
            await settle(1.5)
            let table = try #require(Self.views(NSTableView.self, in: host).first { $0.numberOfRows > 3 })
            var picked: [SidebarItem] = []
            for row in 0..<table.numberOfRows {
                table.selectRowIndexes([row], byExtendingSelection: false)
                await settle(0.15)
                if let selection = app.selection, picked.last != selection { picked.append(selection) }
            }
            #expect(picked.contains(.folder("work")), "picked: \(picked)")
            #expect(picked.contains(.chat("c2")))
            window.contentView = nil
        }
    }
    #endif
}
