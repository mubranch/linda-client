import SwiftUI
import UniformTypeIdentifiers

/// Open WebUI's Data Controls: export and import chats, archive or delete them all, shared links and uploaded files.
struct DataSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var exportFile: JSONFile?
    @State private var exporting = false
    @State private var importing = false
    @State private var status: String?
    @State private var confirmArchive = false
    @State private var confirmDelete = false
    @State private var shared: [SharedChat] = []
    @State private var files: [ServerFile] = []
    @State private var loaded = false
    @State private var sharedLoaded = false

    var body: some View {
        SettingsPage {
            SettingsGroup("Chats") {
                if let status {
                    Text(status).font(look.captionFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 8)
                }
                if app.allows("chat.export") {
                    SettingRow("Export chats", detail: "Save every chat as a JSON file Open WebUI can import.") {
                        Button("Export…") { Task { await export() } }.buttonStyle(SettingButtonStyle())
                    }
                }
                if app.allows("chat.import") {
                    SettingRow("Import chats", detail: "Add chats from an Open WebUI export.") {
                        Button("Import…") { importing = true }.buttonStyle(SettingButtonStyle())
                    }
                }
                SettingRow("Archive all chats", detail: "Move every chat to Archived chats.") {
                    Button("Archive All") { confirmArchive = true }.buttonStyle(SettingButtonStyle())
                }
                if app.allows("chat.delete") {
                    SettingRow("Delete all chats", detail: "Permanently delete every chat on the server.") {
                        Button("Delete All", role: .destructive) { confirmDelete = true }.buttonStyle(SettingButtonStyle())
                    }
                }
            }
            if app.allows("chat.share") {
            SettingsGroup("Shared links") {
                if sharedLoaded && shared.isEmpty {
                    SettingRow("No shared chats", detail: "Chats you share on the web appear here.") { EmptyView() }
                }
                ForEach(shared) { chat in
                    SettingRow(chat.title, detail: "Updated " + Date(serverTime: chat.updatedAt).relativeDescription) {
                        HStack(spacing: 6) {
                            if let shareId = chat.shareId, let url = app.serverURL?.appending(path: "s/\(shareId)") {
                                Link("Open", destination: url)
                            }
                            Button("Stop Sharing", role: .destructive) { Task { await unshare(chat) } }
                        }
                        .buttonStyle(SettingButtonStyle())
                    }
                }
            }
            }
            SettingsGroup("Files") {
                if loaded && files.isEmpty {
                    SettingRow("No files", detail: "Files you attach to chats appear here.") { EmptyView() }
                }
                ForEach(files) { file in
                    SettingRow(file.filename, detail: fileDetail(file)) {
                        Button("Delete", role: .destructive) { Task { await delete(file) } }
                            .buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
        .task { await load() }
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: .json,
                      defaultFilename: "chat-export-\(Int(Date.now.timeIntervalSince1970)).json") { result in
            if case .failure(let error) = result { status = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { Task { await importChats(from: url) } }
        }
        .confirmationDialog("Archive every chat?", isPresented: $confirmArchive) {
            Button("Archive All Chats") { Task { await run("Archived every chat.") { try await $0.archiveAllChats() } } }
        } message: {
            Text("You can restore them from Archived chats.")
        }
        .confirmationDialog("Delete every chat?", isPresented: $confirmDelete) {
            Button("Delete All Chats", role: .destructive) {
                Task { await run("Deleted every chat.") { try await $0.deleteAllChats(); app.forgetAllChats() } }
            }
        } message: {
            Text("Every chat is deleted from the server for good, here and on the web. This can't be undone.")
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        // A list that didn't load says so rather than showing as empty.
        do {
            shared = try await api.sharedChats()
            sharedLoaded = true
        } catch {
            status = "Couldn't load shared chats: \(error.localizedDescription)"
        }
        do {
            // Admins may be served everyone's files: list only your own.
            files = try await api.files().filter { $0.userId == app.user?.id }.sorted { $0.createdAt > $1.createdAt }
            loaded = true
        } catch {
            status = "Couldn't load files: \(error.localizedDescription)"
        }
    }

    private func fileDetail(_ file: ServerFile) -> String {
        var parts = [Date(serverTime: file.createdAt).relativeDescription.capitalizedFirst]
        if let size = file.size { parts.append(size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    private func run(_ done: String, _ work: (APIClient) async throws -> Void) async {
        guard let api = app.api else { return }
        do {
            try await work(api)
            status = done
            app.newChat()
            await app.reloadChats()
        } catch {
            status = error.localizedDescription
        }
    }

    private func export() async {
        guard let api = app.api else { return }
        status = "Preparing the export…"
        do {
            exportFile = JSONFile(data: try await api.exportChats())
            status = nil
            exporting = true
        } catch {
            status = error.localizedDescription
        }
    }

    private func importChats(from url: URL) async {
        guard let api = app.api else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // Accepts a JSON array or NDJSON (one chat per line, as current servers export).
            let json = try JSONDecoder().decode(JSONValue.self, from: APIClient.normalizedChatExport(Data(contentsOf: url)))
            guard let list = json.array else { throw APIError(status: 0, message: "That file isn't an Open WebUI chat export.") }
            let chats: [JSONValue] = list.map { item in
                if let chat = item["chat"] {
                    return .object([
                        "chat": chat, "meta": item["meta"] ?? [:], "pinned": item["pinned"] ?? false,
                        "archived": item["archived"] ?? false, "folder_id": item["folder_id"] ?? .null,
                        "created_at": item["created_at"] ?? .null, "updated_at": item["updated_at"] ?? .null,
                    ])
                }
                // Older exports hold the chat itself.
                return .object(["chat": item, "meta": [:], "pinned": false, "folder_id": .null,
                                "created_at": item["created_at"] ?? .null, "updated_at": item["updated_at"] ?? .null])
            }
            try await api.importChats(chats)
            status = "Imported \(chats.count) chat\(chats.count == 1 ? "" : "s")."
            await app.reloadChats()
        } catch {
            status = error.localizedDescription
        }
    }

    private func unshare(_ chat: SharedChat) async {
        do { try await app.api?.unshareChat(chat.id) } catch { status = error.localizedDescription }
        await load()
    }

    private func delete(_ file: ServerFile) async {
        do { try await app.api?.deleteFile(file.id) } catch { status = error.localizedDescription }
        await load()
    }
}

/// Bytes for a save panel.
struct JSONFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
