import SwiftUI
import UniformTypeIdentifiers

/// The requests and wording of Admin › Settings › Database, apart from the view.
nonisolated enum ServerDatabase {
    static let configExportPath = "/api/v1/configs/export"
    static let configImportPath = "/api/v1/configs/import"
    static let databasePath = "/api/v1/utils/db/download"
    static let allChatsPath = "/api/v1/chats/all/db"
    static let reindexPath = "/api/v1/retrieval/reindex"
    static let reindexStopPath = "/api/v1/retrieval/reindex/stop"
    static let collectionsPath = "/api/v1/retrieval/vector/collections"
    static let serverConfigPath = "/api/config"

    /// Something that changes the server's data and asks first.
    nonisolated enum Action: String, CaseIterable, Identifiable, Sendable {
        case resetVectors, resetUploads, deleteFiles, reindex
        var id: String { rawValue }

        var method: String { self == .deleteFiles ? "DELETE" : "POST" }

        var path: String {
            switch self {
            case .resetVectors: "/api/v1/retrieval/reset/db"
            case .resetUploads: "/api/v1/retrieval/reset/uploads"
            case .deleteFiles: "/api/v1/files/all"
            case .reindex: ServerDatabase.reindexPath
            }
        }

        /// Reindexing rebuilds what's there; the others delete.
        var isDestructive: Bool { self != .reindex }

        var question: String {
            switch self {
            case .resetVectors: "Reset vector storage?"
            case .resetUploads: "Delete everything in the uploads folder?"
            case .deleteFiles: "Delete every file on the server?"
            case .reindex: "Reindex everything?"
            }
        }

        var consequence: String {
            switch self {
            case .resetVectors:
                "Every knowledge base is deleted, and with it the search index of all files, memories and web pages, for all users. Uploaded files stay. This can't be undone."
            case .resetUploads:
                "Every file in the server's uploads folder is deleted, for all users. Chats and knowledge bases keep their entries, but the files behind them are gone. This can't be undone."
            case .deleteFiles:
                "Every file of every user is deleted from the server, and vector storage is reset with them: the search index of all files, memories and web pages. This can't be undone."
            case .reindex:
                "The server rebuilds the search index of all memories, knowledge bases and files with the current embedding model. This can take a long time and embeds everything again."
            }
        }

        var confirm: String {
            switch self {
            case .resetVectors: "Reset Vector Storage"
            case .resetUploads: "Delete All Uploads"
            case .deleteFiles: "Delete All Files"
            case .reindex: "Reindex"
            }
        }

        var done: String {
            switch self {
            case .resetVectors: "Vector storage was reset."
            case .resetUploads: "The uploads folder was emptied."
            case .deleteFiles: "Every file was deleted."
            case .reindex: "Reindexing started."
            }
        }
    }

    /// What `POST configs/import` takes: `{"config": <the file's object>}`. The file's own bytes go inside
    /// unchanged, so no value is rewritten on the way. nil: the file isn't a JSON object.
    ///
    /// The server writes each setting the file names over its own and leaves every other setting as it is:
    /// a merge, not a swap of the whole configuration. A file that changes the two-step sign-in settings
    /// (`auth.mfa.…`) signs everybody out, and one that names them at all is refused (403) for a request
    /// signed with an API key instead of a signed-in session.
    static func importBody(file: Data) -> Data? {
        var bytes = file
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        guard let value = try? JSONValue.parse(bytes), isConfig(value) else { return nil }
        return Data(#"{"config":"#.utf8) + bytes + Data("}".utf8)
    }

    /// An exported configuration is one JSON object with at least one setting.
    static func isConfig(_ value: JSONValue) -> Bool {
        // This server's settings are all named with dots (`ui.default_models`); it stores any other key as
        // it comes, so an older nested config file or some other JSON would only leave junk behind.
        guard let object = value.object else { return false }
        return !object.isEmpty && object.keys.allSatisfy { $0.contains(".") }
    }

    static let importQuestion = "Import this configuration?"

    static func importConsequence(fileName: String) -> String {
        "The server writes every setting in \(fileName) over its own, connections and keys included. Settings the file doesn't name stay as they are. If the file changes the two-step sign-in settings, everybody is signed out, this app too. This can't be undone from Linda.\n\nExport the current configuration first, so there is a way back."
    }

    /// `GET retrieval/reindex` answers `{"running": bool}`.
    static func reindexRunning(_ answer: JSONValue) -> Bool { answer["running"]?.bool ?? false }

    /// `/api/config` tells an admin whether the server lets admins export (ENABLE_ADMIN_EXPORT). Unknown reads as allowed.
    static func exportAllowed(_ serverConfig: JSONValue) -> Bool {
        serverConfig["features"]?["enable_admin_export"]?.bool ?? true
    }

    /// What vector storage holds, from `GET retrieval/vector/collections`:
    /// `{"vector_db": name, "supported": bool, "items": [{"name", "type", "label"}]}`.
    static func storageSummary(_ answer: JSONValue) -> String? {
        guard let name = answer["vector_db"]?.string, !name.isEmpty else { return nil }
        guard answer["supported"]?.bool ?? false, let items = answer["items"]?.array else { return "Stored in \(name)." }
        return "Stored in \(name): \(items.count) collection\(items.count == 1 ? "" : "s")."
    }

    /// The two exports the server can turn off answer 401 then, as they do for an account that isn't an admin.
    static func exportRefusal(status: Int) -> String? {
        status == 401 ? "The server refused. Exports by admins are turned off there (ENABLE_ADMIN_EXPORT), or this account isn't an admin." : nil
    }

    static func fileName(_ stem: String, at date: Date, extension ext: String = "json") -> String {
        "\(stem)-\(Int(date.timeIntervalSince1970)).\(ext)"
    }
}

/// Admin › Settings › Database: the server's configuration as a file, its database, everyone's chats, and
/// the resets of what the server stores for retrieval.
struct ServerDatabasePane: View {
    @Environment(AppModel.self) private var app

    private nonisolated enum Work: Hashable { case exportConfig, importConfig, database, chats, stopReindex, action(ServerDatabase.Action) }
    private struct PendingImport { var name: String; var body: Data }

    @State private var error: String?
    @State private var done: String?
    @State private var working: Work?
    @State private var exportFile: ServerExportFile?
    @State private var exporting = false
    @State private var importing = false
    @State private var pendingImport: PendingImport?
    @State private var confirmImport = false
    @State private var asking: ServerDatabase.Action?
    @State private var exportAllowed = true
    @State private var storage: String?
    @State private var reindexing = false

    var body: some View {
        SettingsPage {
            ServerPaneMessages(error: $error, done: done)
            SettingsGroup("Configuration") {
                SettingRow("Export configuration",
                           detail: "Save every server setting as a JSON file. The file holds API keys and passwords in plain text, so keep it somewhere safe.") {
                    ServerActionButton(title: "Export…", busy: working == .exportConfig, disabled: working != nil) {
                        Task { await export(.exportConfig, path: ServerDatabase.configExportPath, stem: "config", noun: "the configuration") }
                    }
                }
                SettingRow("Import configuration", detail: "Write the settings in an exported file over the server's. Settings the file doesn't name stay.") {
                    ServerActionButton(title: "Import…", role: .destructive, busy: working == .importConfig, disabled: working != nil) { importing = true }
                }
            }
            SettingsGroup("Database") {
                SettingRow("Download database",
                           detail: exportAllowed ? "A copy of the server's whole database, with everyone's chats and accounts. Only servers that use SQLite can give one."
                                                 : "Turned off on the server (ENABLE_ADMIN_EXPORT).") {
                    ServerActionButton(title: "Download…", busy: working == .database, disabled: working != nil || !exportAllowed) {
                        Task { await downloadDatabase() }
                    }
                }
                SettingRow("Export all chats",
                           detail: exportAllowed ? "Save every chat of every user as a JSON file." : "Turned off on the server (ENABLE_ADMIN_EXPORT).") {
                    ServerActionButton(title: "Export…", busy: working == .chats, disabled: working != nil || !exportAllowed) {
                        Task { await export(.chats, path: ServerDatabase.allChatsPath, stem: "all-chats-export", noun: "the chats") }
                    }
                }
            }
            SettingsGroup("Retrieval") {
                SettingRow("Reindex", detail: reindexing ? "Reindexing is running on the server."
                                                         : "Rebuild the search index of memories, knowledge and files, for example after changing the embedding model.") {
                    if reindexing {
                        ServerActionButton(title: "Stop", busy: working == .stopReindex, disabled: working != nil) { Task { await stopReindex() } }
                    } else {
                        actionButton("Reindex…", .reindex)
                    }
                }
                SettingRow("Reset vector storage",
                           detail: ["Delete every knowledge base and the search index of all files, memories and web pages.", storage].compactMap { $0 }.joined(separator: " ")) {
                    actionButton("Reset…", .resetVectors)
                }
                SettingRow("Reset uploads folder", detail: "Delete every uploaded file from the server's uploads folder.") {
                    actionButton("Reset…", .resetUploads)
                }
                SettingRow("Delete all files", detail: "Delete every file of every user, and reset vector storage with them.") {
                    actionButton("Delete All…", .deleteFiles)
                }
            }
        }
        .task { await load() }
        .task(id: reindexing) { await watchReindex() }
        .fileExporter(isPresented: $exporting, document: exportFile, contentTypes: [exportFile?.type ?? .json],
                      defaultFilename: exportFile?.name ?? "export") { result in
            switch result {
            case .success: done = "Saved \(exportFile?.name ?? "the file")."
            case .failure(let failure): error = "Couldn't save the file: \(failure.localizedDescription)"
            }
            forgetExport()
        } onCancellation: {
            forgetExport()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): readImport(url)
            case .failure(let failure): error = "Couldn't open the file: \(failure.localizedDescription)"
            }
        }
        .confirmationDialog(ServerDatabase.importQuestion, isPresented: $confirmImport, titleVisibility: .visible, presenting: pendingImport) { pending in
            Button("Import Configuration", role: .destructive) { Task { await importConfig(pending) } }
            Button("Cancel", role: .cancel) { pendingImport = nil }
        } message: { pending in
            Text(ServerDatabase.importConsequence(fileName: pending.name))
        }
        .confirmationDialog(asking?.question ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { action in
            Button(action.confirm, role: action.isDestructive ? .destructive : nil) { Task { await run(action) } }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            Text(action.consequence)
        }
    }

    private func actionButton(_ title: String, _ action: ServerDatabase.Action) -> some View {
        ServerActionButton(title: title, role: action.isDestructive ? .destructive : nil, busy: working == .action(action),
                           disabled: working != nil || (reindexing && action != .reindex)) {
            asking = action
        }
    }

    // MARK: Reading

    private func load() async {
        guard let api = app.api else { return }
        if let config: JSONValue = try? await api.get(ServerDatabase.serverConfigPath) {
            exportAllowed = ServerDatabase.exportAllowed(config)
        }
        if let answer: JSONValue = try? await api.get(ServerDatabase.reindexPath) {
            reindexing = ServerDatabase.reindexRunning(answer)
        }
        await loadStorage()
    }

    private func loadStorage() async {
        guard let api = app.api, let answer: JSONValue = try? await api.get(ServerDatabase.collectionsPath) else { return }
        storage = ServerDatabase.storageSummary(answer)
    }

    /// The server reports a reindex's progress only over its socket; here it is asked now and then whether it still runs.
    private func watchReindex() async {
        guard reindexing, let api = app.api else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let answer: JSONValue = try? await api.get(ServerDatabase.reindexPath) else { continue }
            if !ServerDatabase.reindexRunning(answer) {
                reindexing = false
                done = "Reindexing is no longer running."
                await loadStorage()
                return
            }
        }
    }

    // MARK: Exports

    /// Saved or cancelled: a downloaded copy of the database doesn't stay in the temporary folder.
    private func forgetExport() {
        exportFile?.discard()
        exportFile = nil
    }

    private func begin(_ work: Work) -> APIClient? {
        guard working == nil, let api = app.api else { return nil }
        working = work
        error = nil
        done = nil
        return api
    }

    /// The answer goes to the save panel as the server sent it: Linda doesn't read or show it.
    private func export(_ work: Work, path: String, stem: String, noun: String) async {
        guard let api = begin(work) else { return }
        defer { working = nil }
        do {
            let data = try await api.adminSend(try api.adminRequest("GET", path, timeout: 600))
            exportFile = ServerExportFile(data: data, name: ServerDatabase.fileName(stem, at: .now))
            exporting = true
        } catch {
            self.error = "Couldn't export \(noun). " + refusal(error, export: work == .chats)
        }
    }

    private func downloadDatabase() async {
        guard let api = begin(.database) else { return }
        defer { working = nil }
        do {
            let file = try await api.adminDownload(try api.adminRequest("GET", ServerDatabase.databasePath, timeout: 3600), named: "webui.db")
            exportFile = ServerExportFile(fileURL: file, name: "webui.db")
            exporting = true
        } catch {
            self.error = "Couldn't download the database. " + refusal(error, export: true)
        }
    }

    private func refusal(_ error: Error, export: Bool) -> String {
        if export, let api = error as? APIError, let text = ServerDatabase.exportRefusal(status: api.status) { return text }
        return ServerConfigStore.message(for: error, saving: false)
    }

    // MARK: Import

    private func readImport(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        error = nil
        done = nil
        guard let data = try? Data(contentsOf: url) else {
            error = "Couldn't read \(url.lastPathComponent)."
            return
        }
        guard let body = ServerDatabase.importBody(file: data) else {
            error = "\(url.lastPathComponent) isn't an exported Open WebUI configuration. Nothing was changed."
            return
        }
        pendingImport = PendingImport(name: url.lastPathComponent, body: body)
        confirmImport = true
    }

    private func importConfig(_ pending: PendingImport) async {
        guard let api = begin(.importConfig) else { return }
        defer { working = nil; pendingImport = nil }
        do {
            var request = try api.adminRequest("POST", ServerDatabase.configImportPath, timeout: 120)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = pending.body
            // The answer is the whole configuration, keys included: it isn't kept.
            try await api.adminSend(request)
            done = "The server now uses the settings from \(pending.name)."
            await app.refresh(force: true)
        } catch {
            self.error = "Couldn't import the configuration. " + ServerConfigStore.message(for: error, saving: true)
        }
    }

    // MARK: Resets

    private func run(_ action: ServerDatabase.Action) async {
        guard let api = begin(.action(action)) else { return }
        defer { working = nil }
        do {
            try await api.adminSend(try api.adminRequest(action.method, action.path, timeout: 600))
            done = action.done
            if action == .reindex { reindexing = true } else { await loadStorage() }
        } catch let failure as APIError where action == .reindex && failure.status == 409 {
            reindexing = true
            done = "A reindex is already running."
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func stopReindex() async {
        guard let api = begin(.stopReindex) else { return }
        defer { working = nil }
        do {
            try await api.adminSend(try api.adminRequest("POST", ServerDatabase.reindexStopPath))
            reindexing = false
            done = "Reindexing was stopped. What was already rebuilt stays."
        } catch {
            self.error = "Couldn't stop reindexing. " + ServerConfigStore.message(for: error, saving: false)
        }
    }
}
