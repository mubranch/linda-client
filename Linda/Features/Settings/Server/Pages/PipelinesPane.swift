import SwiftUI
import UniformTypeIdentifiers

/// The requests and answers of Admin › Settings › Pipelines, apart from the view. Open WebUI passes each
/// of these on to the chosen pipelines server (one of its OpenAI connections, named by `urlIdx`).
///
/// Open WebUI's own code settles what it takes (the address and place to add at, the id and place to delete,
/// a .py file to upload) and that a pipeline is named by its `id`. What the pipelines server answers is
/// handed on unread, so the list is read loosely. A pipeline's settings (its valves) aren't here: neither
/// their description nor what a save must send can be known from Open WebUI, and a wrong save would
/// overwrite them.
nonisolated enum ServerPipelines {
    /// An OpenAI connection that is a pipelines server.
    nonisolated struct Server: Identifiable, Hashable, Sendable {
        var idx: Int
        var url: String
        var id: Int { idx }
    }

    nonisolated struct Pipeline: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        /// What kind of pipeline it is, as the pipelines server names it ("filter" is the one Open WebUI reads).
        var type: String?
    }

    static let serversPath = "/api/v1/pipelines/list"
    static let listPath = "/api/v1/pipelines/"
    static let addPath = "/api/v1/pipelines/add"
    static let uploadPath = "/api/v1/pipelines/upload"
    static let deletePath = "/api/v1/pipelines/delete"

    /// `GET pipelines/list` answers `{"data": [{"url", "idx"}]}`.
    static func servers(_ answer: JSONValue) -> [Server] {
        (answer["data"]?.array ?? []).compactMap { item in
            guard let idx = item["idx"]?.int else { return nil }
            return Server(idx: idx, url: item["url"]?.string ?? "")
        }
    }

    /// `GET pipelines/?urlIdx=` answers whatever the pipelines server did, which Open WebUI only requires to
    /// be an object. The list is taken from `data`, else from the answer's only list. An entry counts when it
    /// has an `id` (or is one, as plain text); its name and kind are shown when they are there.
    /// nil: the answer holds no list Linda can find.
    static func pipelines(_ answer: JSONValue) -> [Pipeline]? {
        let lists = (answer.object ?? [:]).values.compactMap(\.array)
        guard let list = answer["data"]?.array ?? (lists.count == 1 ? lists.first : nil) else { return nil }
        var seen: Set<String> = []
        return list.compactMap { item in
            guard let id = item["id"]?.string ?? item.string, !id.isEmpty, seen.insert(id).inserted else { return nil }
            let name = item["name"]?.string ?? ""
            return Pipeline(id: id, name: name.isEmpty ? id : name, type: item["type"]?.string)
        }
    }

    /// The query every request about one server's pipelines carries.
    static func query(server idx: Int) -> [String: String] { ["urlIdx": String(idx)] }

    static func addBody(url: String, server idx: Int) -> JSONValue {
        ["url": .string(url.trimmingCharacters(in: .whitespacesAndNewlines)), "urlIdx": .number(Double(idx))]
    }

    static func deleteBody(id: String, server idx: Int) -> JSONValue {
        ["id": .string(id), "urlIdx": .number(Double(idx))]
    }

    /// The form fields that go with an uploaded file.
    static func uploadFields(server idx: Int) -> [String: String] { ["urlIdx": String(idx)] }

    /// Only an address of a file on the web can be added. nil: it isn't one.
    static func addURL(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else { return nil }
        return trimmed
    }

    /// The kind as the pipelines server names it, with a capital.
    static func kind(_ type: String?) -> String? {
        guard let type, !type.isEmpty else { return nil }
        return type.capitalized
    }

    static let unreadable = "The pipelines server answered, but not with a list of pipelines Linda can read."

    static let noServer = "No pipelines server is connected: add one as an OpenAI connection in the server's connections."

    static func deleteQuestion(_ pipeline: Pipeline) -> String { "Delete \(pipeline.name)?" }

    static func deleteConsequence(_ pipeline: Pipeline, server: Server?) -> String {
        let place = server.map { " at \($0.url)" } ?? ""
        return "Open WebUI tells the pipelines server\(place) to delete it. Models and filters it provides stop working for everyone. Linda can't undo this."
    }
}

/// Admin › Settings › Pipelines: the pipelines of a connected pipelines server, adding and deleting.
struct ServerPipelinesPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private nonisolated enum Phase: Equatable { case loading, failed(String), ready }
    private nonisolated enum Work: Hashable { case add, upload, delete(String) }

    @State private var phase: Phase = .loading
    @State private var servers: [ServerPipelines.Server] = []
    @State private var selected: Int?
    @State private var pipelines: [ServerPipelines.Pipeline] = []
    @State private var listLoaded = false
    @State private var error: String?
    @State private var done: String?
    @State private var working: Work?
    @State private var addURL = ""
    @State private var importing = false
    @State private var deleting: ServerPipelines.Pipeline?

    private var server: ServerPipelines.Server? { servers.first { $0.idx == selected } }

    var body: some View {
        SettingsPage {
            switch phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading from the server…").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).font(look.settingsFont).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { Task { await loadServers() } }.buttonStyle(SettingButtonStyle())
                }
            case .ready:
                if servers.isEmpty {
                    Text(ServerPipelines.noServer).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    content
                }
            }
        }
        .task { await loadServers() }
        .task(id: selected) { await loadPipelines() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pythonScript]) { result in
            switch result {
            case .success(let url): Task { await upload(url) }
            case .failure(let failure): error = "Couldn't open the file: \(failure.localizedDescription)"
            }
        }
        .confirmationDialog(deleting.map(ServerPipelines.deleteQuestion) ?? "",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { pipeline in
            Button("Delete Pipeline", role: .destructive) { Task { await delete(pipeline) } }
            Button("Cancel", role: .cancel) {}
        } message: { pipeline in
            Text(ServerPipelines.deleteConsequence(pipeline, server: server))
        }
    }

    @ViewBuilder private var content: some View {
        ServerPaneMessages(error: $error, done: done)
        SettingsGroup("Pipelines server") {
            SettingRow("Server", detail: servers.count > 1 ? "The pipelines server to manage." : nil) {
                if servers.count > 1 {
                    Picker("Server", selection: $selected) {
                        ForEach(servers) { Text($0.url).tag(Optional($0.idx)) }
                    }
                    .labelsHidden().fixedSize()
                } else {
                    Text(server?.url ?? "").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
            }
        }
        SettingsGroup("Pipelines") {
            if !listLoaded {
                SettingRow("Loading…") { ProgressView().controlSize(.small) }
            } else if pipelines.isEmpty {
                SettingRow("No pipelines", detail: "Pipelines you add to this server appear here.") { EmptyView() }
            }
            ForEach(pipelines) { pipeline in
                SettingRow(pipeline.name, tag: ServerPipelines.kind(pipeline.type), detail: pipeline.id == pipeline.name ? nil : pipeline.id) {
                    ServerActionButton(title: "Delete…", role: .destructive, busy: working == .delete(pipeline.id), disabled: working != nil) {
                        deleting = pipeline
                    }
                }
            }
        }
        SettingsGroup("Add a pipeline") {
            SettingRow("From a URL", detail: "The pipelines server downloads the Python file at this address and runs it. Add only code you trust.") {
                HStack(spacing: 6) {
                    TextField("https://…", text: $addURL)
                        .textFieldStyle(SoftTextFieldStyle()).frame(width: 220)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    ServerActionButton(title: "Add", busy: working == .add,
                                       disabled: working != nil || ServerPipelines.addURL(addURL) == nil) { Task { await add() } }
                }
            }
            SettingRow("From a file", detail: "Upload a Python file (.py) to the pipelines server, which runs it.") {
                ServerActionButton(title: "Upload…", busy: working == .upload, disabled: working != nil) { importing = true }
            }
        }
    }

    // MARK: Servers and pipelines

    private func loadServers() async {
        guard let api = app.api else { return }
        do {
            let answer: JSONValue = try await api.get(ServerPipelines.serversPath)
            servers = ServerPipelines.servers(answer)
            if server == nil { selected = servers.first?.idx }
            phase = .ready
        } catch {
            if phase != .ready { phase = .failed(ServerConfigStore.message(for: error, saving: false)) }
        }
    }

    private func loadPipelines() async {
        guard let api = app.api, let selected else { return }
        listLoaded = false
        pipelines = []
        await reloadPipelines(api: api, server: selected)
    }

    private func reloadPipelines(api: APIClient, server idx: Int) async {
        do {
            let answer: JSONValue = try await api.get(ServerPipelines.listPath, query: ServerPipelines.query(server: idx))
            guard selected == idx else { return }
            if let list = ServerPipelines.pipelines(answer) {
                pipelines = list
            } else {
                pipelines = []
                self.error = ServerPipelines.unreadable
            }
        } catch {
            guard selected == idx, !Task.isCancelled else { return }
            self.error = "Couldn't load the pipelines. " + ServerConfigStore.message(for: error, saving: false)
        }
        listLoaded = true
    }

    private func begin(_ work: Work) -> (api: APIClient, server: Int)? {
        guard working == nil, let api = app.api, let selected else { return nil }
        working = work
        error = nil
        done = nil
        return (api, selected)
    }

    /// The model list changes with the pipelines.
    private func changed(api: APIClient, server idx: Int) async {
        await reloadPipelines(api: api, server: idx)
        await app.refresh(force: true)
    }

    private func add() async {
        guard let url = ServerPipelines.addURL(addURL), let (api, idx) = begin(.add) else { return }
        defer { working = nil }
        do {
            try await api.adminSend(try api.adminRequest("POST", ServerPipelines.addPath, json: ServerPipelines.addBody(url: url, server: idx),
                                                         timeout: 300))
            addURL = ""
            done = "The pipeline was added."
            await changed(api: api, server: idx)
        } catch {
            self.error = "Couldn't add the pipeline. " + ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func upload(_ file: URL) async {
        guard let (api, idx) = begin(.upload) else { return }
        defer { working = nil }
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard file.pathExtension.lowercased() == "py" else {
            error = "\(file.lastPathComponent) isn't a Python file (.py). Nothing was uploaded."
            return
        }
        do {
            _ = try await api.adminUpload(ServerPipelines.uploadPath, fileURL: file, fields: ServerPipelines.uploadFields(server: idx))
            done = "\(file.lastPathComponent) was uploaded."
            await changed(api: api, server: idx)
        } catch {
            self.error = "Couldn't upload \(file.lastPathComponent). " + ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func delete(_ pipeline: ServerPipelines.Pipeline) async {
        guard let (api, idx) = begin(.delete(pipeline.id)) else { return }
        defer { working = nil }
        do {
            try await api.adminSend(try api.adminRequest("DELETE", ServerPipelines.deletePath,
                                                         json: ServerPipelines.deleteBody(id: pipeline.id, server: idx), timeout: 120))
            done = "\(pipeline.name) was deleted."
            await changed(api: api, server: idx)
        } catch {
            self.error = "Couldn't delete \(pipeline.name). " + ServerConfigStore.message(for: error, saving: false)
        }
    }
}
