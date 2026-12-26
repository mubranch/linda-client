import SwiftUI

/// A model runtime: llama.cpp or Ollama that the server installed on one of its machines (over SSH, or on
/// its own computer) and keeps running there. Its models show in the model list through a connection the
/// server makes for it. The routes exist only on a server with `enable_runtimes`.
///
/// The list is the server's stored entries as they are, plus `url` and `connection`. An entry has `root`
/// (where it is installed) only once an install finished; stopping, restarting and reading the log all work
/// from that folder, so they are offered only with it.
nonisolated struct ServerRuntime: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// `llama.cpp` or `ollama`.
    var type: String
    /// `installing`, `ready` or `error`.
    var status: String
    /// Why the last install or update failed, with `error` as the status.
    var failure: String?
    var version: String?
    var url: String?
    /// On unless it was turned off: the server stores `enabled` only once it was switched.
    var enabled: Bool
    /// Whether an install finished, so there is something on the machine to restart, stop or read a log of.
    var installed: Bool
    /// Where it runs, in words.
    var place: String

    /// Models are downloaded onto an installed llama.cpp runtime; Ollama's are managed through its connection.
    var managesModels: Bool { type != "ollama" && status == "ready" }
    var typeTitle: String { type == "ollama" ? "Ollama" : type == "llama.cpp" ? "llama.cpp" : type }
}

nonisolated struct ServerRuntimeModel: Identifiable, Hashable, Sendable {
    var name: String
    var detail: String?
    var id: String { name }
}

/// One download a Hugging Face repository offers: a quantization, by the name a download asks for.
nonisolated struct ServerRuntimeVariant: Identifiable, Hashable, Sendable {
    var stem: String
    var title: String
    var id: String { stem }
}

nonisolated enum ServerRuntimes {
    nonisolated static let root = "/api/v1/runtimes"

    nonisolated static func path(_ id: String, _ rest: String...) -> String {
        ([root, id] + rest).joined(separator: "/")
    }

    /// The runtimes of the list answer, a bare list. Entries without an id are skipped.
    nonisolated static func rows(from answer: JSONValue) -> [ServerRuntime] {
        (answer.array ?? []).compactMap { entry in
            guard let id = entry["id"]?.string, !id.isEmpty else { return nil }
            let type = entry["type"]?.string ?? ""
            let name = entry["name"]?.string ?? ""
            let failure = entry["error"]?.string ?? "", root = entry["root"]?.string ?? ""
            return ServerRuntime(id: id, name: name.isEmpty ? (type.isEmpty ? id : type) : name, type: type,
                                 status: entry["status"]?.string ?? "", failure: failure.isEmpty ? nil : failure,
                                 version: entry["version"]?.string, url: entry["url"]?.string,
                                 enabled: entry["enabled"]?.bool ?? true, installed: !root.isEmpty, place: place(of: entry))
        }
    }

    /// An entry holds `ssh` (the machine's address) or `local` (an empty object: the server's own computer).
    nonisolated static func place(of entry: JSONValue) -> String {
        if let host = entry["ssh"]?["host"]?.string, !host.isEmpty { return "On \(host)" }
        if entry["local"]?.object != nil { return "On the server's computer" }
        return ""
    }

    /// The gray line under a runtime's name.
    nonisolated static func detail(of runtime: ServerRuntime) -> String {
        var parts = [runtime.typeTitle + (runtime.version.map { " \($0)" } ?? "")]
        if !runtime.place.isEmpty { parts.append(runtime.place) }
        switch runtime.status {
        case "ready", "": break
        case "installing": parts.append("Installing")
        case "error": parts.append(runtime.failure.map { "Failed: \(ServerListText.tail($0, limit: 300))" } ?? "Couldn't be installed")
        default: parts.append(runtime.status.capitalized)
        }
        if !runtime.enabled { parts.append("Turned off") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    nonisolated static func enabledBody(_ on: Bool) -> JSONValue { .object(["enabled": .bool(on)]) }

    /// What asking for an update says. The server answers `updating` and the newest `version`; it starts
    /// an install only when that isn't the version the runtime has.
    nonisolated static func updateMessage(_ answer: JSONValue, name: String) -> String {
        let version = answer["version"]?.string
        if answer["updating"]?.bool == false {
            return "\(name) is up to date" + (version.map { " (\($0))." } ?? ".")
        }
        return "The server is updating \(name)" + (version.map { " to \($0)" } ?? "") + ". Reload to see when it's done."
    }

    /// One line of the log as the server sends it: a JSON text per line, with the line's own line break.
    nonisolated static func logLine(_ line: String) -> String {
        guard let value = try? JSONValue.parse(Data(line.utf8)), case .string(var text) = value else { return line }
        while text.hasSuffix("\n") || text.hasSuffix("\r") { text.removeLast() }
        return text
    }

    /// The models on a runtime, from a bare list of `{"name", "size"}` with the size in bytes.
    nonisolated static func models(from answer: JSONValue) -> [ServerRuntimeModel] {
        (answer.array ?? []).compactMap { entry in
            guard let name = entry["name"]?.string, !name.isEmpty else { return nil }
            return ServerRuntimeModel(name: name, detail: entry["size"]?.double.map { size($0) })
        }
    }

    nonisolated static func size(_ bytes: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, min(bytes, 9e18))), countStyle: .file)
    }

    /// What a Hugging Face repository offers, from a bare list of `{"stem", "name", "size", "vision", "files"}`,
    /// smallest first as the server sorts it. A download asks for the `stem`.
    nonisolated static func variants(from answer: JSONValue) -> [ServerRuntimeVariant] {
        (answer.array ?? []).compactMap { entry in
            guard let stem = entry["stem"]?.string, !stem.isEmpty else { return nil }
            let name = entry["name"]?.string ?? ""
            var parts = [name.isEmpty ? stem : name]
            if let bytes = entry["size"]?.double, bytes > 0 { parts.append(size(bytes)) }
            if entry["vision"]?.bool == true { parts.append("reads images") }
            return ServerRuntimeVariant(stem: stem, title: parts.joined(separator: " · "))
        }
    }

    nonisolated static func pullBody(repo: String, stem: String) -> JSONValue {
        .object(["repo": .string(repo.trimmingCharacters(in: .whitespacesAndNewlines)),
                 "stem": .string(stem.trimmingCharacters(in: .whitespacesAndNewlines))])
    }
}

/// Admin › Settings › Runtimes.
struct ServerRuntimesPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private enum Phase: Equatable { case loading, ready, failed(String) }

    private enum Pending {
        case restart(ServerRuntime)
        case update(ServerRuntime)
        case uninstall(ServerRuntime)
        /// Uninstalling failed for this reason; removing it anyway leaves the software on the machine.
        case forget(ServerRuntime, String)
    }

    @State private var phase: Phase = .loading
    @State private var runtimes: [ServerRuntime] = []
    @State private var pending: Pending?
    @State private var logs: ServerRuntime?
    @State private var models: ServerRuntime?
    @State private var busy: String?
    @State private var error: String?
    @State private var done: String?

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
                    Button("Try Again") { Task { await load() } }.buttonStyle(SettingButtonStyle())
                }
            case .ready:
                ServerPaneMessages(error: $error, done: done)
                list
            }
        }
        .task { await load() }
        .sheet(item: $logs) { runtime in
            ServerLogSheet(title: "Log of \(runtime.name)") { add in
                guard let api = app.api else { return }
                let request = try api.adminRequest("GET", ServerRuntimes.path(runtime.id, "logs"), query: ["lines": "500"], timeout: 3600)
                try await api.serverFollowLines(request) { add(ServerRuntimes.logLine($0)) }
            }
        }
        .sheet(item: $models) { RuntimeModelsSheet(runtime: $0) }
        .confirmationDialog(pendingTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            pendingButtons
        } message: {
            Text(pendingMessage)
        }
    }

    private var list: some View {
        SettingsGroup("Runtimes") {
            if runtimes.isEmpty {
                SettingRow("No runtimes", detail: "A runtime is llama.cpp or Ollama that the server installed on one of its machines to run models there. Install one in Open WebUI's admin settings.") {
                    EmptyView()
                }
            }
            ForEach(runtimes) { runtime in
                SettingRow(runtime.name, detail: ServerRuntimes.detail(of: runtime)) {
                    HStack(spacing: 8) {
                        if busy == runtime.id { ProgressView().controlSize(.small) }
                        // Turning one off stops it on its machine, which needs it installed there.
                        Toggle("Use \(runtime.name)", isOn: Binding(get: { runtime.enabled }, set: { setEnabled(runtime, $0) }))
                            .labelsHidden().toggleStyle(.switch)
                            .disabled(busy != nil || !runtime.installed)
                        Menu("Manage") {
                            if runtime.managesModels { Button("Models…") { models = runtime } }
                            if runtime.installed {
                                Button("Show Log") { logs = runtime }
                                Button("Restart…") { pending = .restart(runtime) }
                            }
                            if runtime.status == "ready" { Button("Check for Update…") { pending = .update(runtime) } }
                            Divider()
                            Button("Remove…", role: .destructive) { pending = .uninstall(runtime) }
                        }
                        .fixedSize()
                        .disabled(busy != nil)
                    }
                }
            }
            SettingRow("Reload", detail: "A runtime being installed or updated changes on the server.") {
                Button("Reload") { Task { await load() } }.buttonStyle(SettingButtonStyle())
            }
        }
    }

    // MARK: Confirmations

    private var pendingTitle: String {
        switch pending {
        case .restart(let runtime): "Restart \(runtime.name)?"
        case .update(let runtime): "Update \(runtime.name)?"
        case .uninstall(let runtime): "Remove \(runtime.name)?"
        case .forget(let runtime, _): "Remove \(runtime.name) anyway?"
        case nil: ""
        }
    }

    private var pendingMessage: String {
        switch pending {
        case .restart: "Replies its models are writing stop."
        case .update: "If there is a newer version, the server installs it on the machine and restarts the runtime. Replies its models are writing stop."
        case .uninstall: "The server uninstalls it from the machine and takes its models off the model list. This can't be undone."
        case .forget(_, let reason): "\(reason) Removing it anyway takes it off the list and leaves the software on the machine."
        case nil: ""
        }
    }

    @ViewBuilder
    private var pendingButtons: some View {
        switch pending {
        case .restart(let runtime):
            Button("Restart") { Task { await restart(runtime) } }
        case .update(let runtime):
            Button("Update") { Task { await update(runtime) } }
        case .uninstall(let runtime):
            Button("Uninstall and Remove", role: .destructive) { Task { await uninstall(runtime, force: false) } }
        case .forget(let runtime, _):
            Button("Remove Anyway", role: .destructive) { Task { await uninstall(runtime, force: true) } }
        case nil:
            EmptyView()
        }
        Button("Cancel", role: .cancel) {}
    }

    // MARK: Work

    private func load() async {
        guard let api = app.api else { return }
        do {
            let answer: JSONValue = try await api.get(ServerRuntimes.root + "/")
            runtimes = ServerRuntimes.rows(from: answer)
            phase = .ready
        } catch {
            if phase != .ready { phase = .failed(ServerConfigStore.message(for: error, saving: false)) }
            else { self.error = ServerListText.failure("reload the runtimes", error) }
        }
    }

    private func setEnabled(_ runtime: ServerRuntime, _ on: Bool) {
        Task {
            guard let api = app.api else { return }
            busy = runtime.id
            defer { busy = nil }
            do {
                let _: JSONValue = try await api.post(ServerRuntimes.path(runtime.id, "enabled"), body: ServerRuntimes.enabledBody(on))
                error = nil
                done = nil
                await load()
                // Its models come or go with it.
                await app.refresh(force: true)
            } catch {
                self.error = ServerListText.failure("turn \(runtime.name) \(on ? "on" : "off")", error)
                // The server stores the switch before it stops the runtime, so a failure can leave it changed.
                await load()
                await app.refresh(force: true)
            }
        }
    }

    private func restart(_ runtime: ServerRuntime) async {
        guard let api = app.api else { return }
        busy = runtime.id
        defer { busy = nil }
        do {
            // Answers `{"status": true}` once the machine ran the runtime's stop and start scripts.
            _ = try await api.adminSend(try api.adminRequest("POST", ServerRuntimes.path(runtime.id, "restart"), timeout: 180))
            error = nil
            done = "Restarted \(runtime.name)."
            await load()
        } catch {
            self.error = ServerListText.failure("restart \(runtime.name)", error)
        }
    }

    private func update(_ runtime: ServerRuntime) async {
        guard let api = app.api else { return }
        busy = runtime.id
        defer { busy = nil }
        do {
            let answer = try await api.adminJSON(try api.adminRequest("POST", ServerRuntimes.path(runtime.id, "update"), timeout: 180))
            error = nil
            done = ServerRuntimes.updateMessage(answer, name: runtime.name)
            await load()
        } catch {
            self.error = ServerListText.failure("update \(runtime.name)", error)
        }
    }

    private func uninstall(_ runtime: ServerRuntime, force: Bool) async {
        guard let api = app.api else { return }
        busy = runtime.id
        defer { busy = nil }
        do {
            let request = try api.adminRequest("DELETE", ServerRuntimes.path(runtime.id), query: force ? ["force": "true"] : [:], timeout: 180)
            _ = try await api.adminSend(request)
            error = nil
            done = "Removed \(runtime.name)."
            await load()
            await app.refresh(force: true)
        } catch {
            let reason = ServerListText.failure("uninstall \(runtime.name)", error)
            // A runtime whose machine can't be reached can still be taken off the list: with `force` the
            // server forgets it when uninstalling fails. 404 means it is already gone.
            if !force, (error as? APIError)?.status == 400 {
                pending = .forget(runtime, reason)
            } else {
                self.error = reason
            }
        }
    }
}

/// The models on a llama.cpp runtime: delete one, or download one from Hugging Face.
private struct RuntimeModelsSheet: View {
    @Environment(AppModel.self) private var app
    let runtime: ServerRuntime

    @State private var models: [ServerRuntimeModel] = []
    @State private var loading = true
    @State private var deleting: ServerRuntimeModel?
    @State private var repo = ""
    @State private var stem = ""
    @State private var variants: [ServerRuntimeVariant] = []
    @State private var working = false
    @State private var downloading = false
    @State private var note: String?
    @State private var error: String?

    var body: some View {
        SheetContainer("Models on \(runtime.name)", width: .form, error: error, id: "runtime.models") {
            SheetSection {
                if loading {
                    SheetNote(text: "Loading…")
                } else if models.isEmpty {
                    SheetNote(text: "No models on this runtime yet.")
                }
                ForEach(models) { model in
                    SheetField(model.name, detail: model.detail) {
                        Button("Delete…", role: .destructive) { deleting = model }.buttonStyle(SettingButtonStyle())
                    }
                }
                SheetField("Read again") {
                    Button("Reload") { Task { await load() } }.buttonStyle(SettingButtonStyle())
                }
            }
            SheetSection("Download from Hugging Face") {
                SheetField("Repository", detail: "A repository of GGUF files.") {
                    TextField("Repository", text: $repo, prompt: Text("owner/name-GGUF")).serverEntry()
                }
                SheetField("Files", detail: "Lists what the repository offers.") {
                    Button("Find") { Task { await findVariants() } }
                        .buttonStyle(SettingButtonStyle())
                        .disabled(working || repo.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                // Only what the server listed can be asked for: it reports a wrong name after the download
                // was started, where Linda doesn't hear it.
                if !variants.isEmpty {
                    SheetField("File") {
                        Picker("File", selection: $stem) {
                            ForEach(variants) { Text($0.title).tag($0.stem) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                SheetField("Download", detail: "The server downloads the file onto the runtime's machine.") {
                    HStack(spacing: 8) {
                        if working { ProgressView().controlSize(.small) }
                        if downloading {
                            Button("Stop Download") { Task { await cancelPull() } }.buttonStyle(SettingButtonStyle())
                        }
                        Button("Download") { Task { await pull() } }
                            .buttonStyle(SettingButtonStyle())
                            .disabled(working || !variants.contains { $0.stem == stem })
                    }
                }
                if let note { SheetNote(text: note) }
            }
        }
        .task { await load() }
        .onChange(of: repo) {
            variants = []
            stem = ""
        }
        .confirmationDialog("Delete \(deleting?.name ?? "this model")?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let model = deleting { Task { await delete(model) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its file is deleted from the runtime's machine and it leaves the model list. This can't be undone.")
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        defer { loading = false }
        do {
            let answer: JSONValue = try await api.get(ServerRuntimes.path(runtime.id, "models"))
            models = ServerRuntimes.models(from: answer)
            error = nil
        } catch {
            self.error = ServerListText.failure("list the models", error)
        }
    }

    private func findVariants() async {
        guard let api = app.api else { return }
        working = true
        defer { working = false }
        do {
            let answer: JSONValue = try await api.get(ServerRuntimes.root + "/huggingface",
                                                      query: ["repo": repo.trimmingCharacters(in: .whitespacesAndNewlines)])
            variants = ServerRuntimes.variants(from: answer)
            if !variants.contains(where: { $0.stem == stem }) { stem = variants.first?.stem ?? "" }
            error = variants.isEmpty ? "The server found no files to download in this repository." : nil
        } catch {
            self.error = ServerListText.failure("look in this repository", error)
        }
    }

    private func pull() async {
        guard let api = app.api else { return }
        working = true
        defer { working = false }
        do {
            // Answers `{"status": "downloading"}` at once; the download goes on on the server.
            let _: JSONValue = try await api.post(ServerRuntimes.path(runtime.id, "models"), body: ServerRuntimes.pullBody(repo: repo, stem: stem))
            downloading = true
            error = nil
            note = "The server is downloading it. Reload to see it once it's there; if it never shows, the download failed."
        } catch {
            // 409: a model is already downloading to this runtime, which can be stopped.
            if (error as? APIError)?.status == 409 { downloading = true }
            self.error = ServerListText.failure("start the download", error)
        }
    }

    private func cancelPull() async {
        guard let api = app.api else { return }
        working = true
        defer { working = false }
        do {
            try await api.delete(ServerRuntimes.path(runtime.id, "models", "pull"))
            downloading = false
            error = nil
            note = "Stopped the download."
        } catch {
            self.error = ServerListText.failure("stop the download", error)
        }
    }

    private func delete(_ model: ServerRuntimeModel) async {
        guard let api = app.api else { return }
        do {
            try await api.delete(ServerRuntimes.path(runtime.id, "models", model.name))
            error = nil
            await load()
            await app.refresh(force: true)
        } catch {
            self.error = ServerListText.failure("delete \(model.name)", error)
        }
    }
}
