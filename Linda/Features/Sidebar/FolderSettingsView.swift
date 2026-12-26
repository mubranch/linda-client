import SwiftUI

/// A folder's settings as Open WebUI keeps them (`data` of `GET /api/v1/folders/{id}`): what every chat in the
/// folder starts with, and what its page says about it.
struct FolderSettings: Equatable {
    var name = ""
    /// One line under the folder's name on its page.
    var summary = ""
    var description = ""
    /// The model new chats in the folder ask; "" for the usual default.
    var modelId = ""
    /// Further models the web app's folder editor holds after the first; kept as they are.
    var moreModelIds: [String] = []
    var systemPrompt = ""
    /// The machine its chats run on; "" for none.
    var machineId = ""
    /// Where on that machine its chats start; only kept with a machine.
    var workingDirectory = ""
    /// Chats in the folder remember only what was learned in it (`memory: "folder"`).
    var memoryFolderOnly = false
    /// Knowledge bases, notes and files, as the server has them, so what Linda doesn't list is kept.
    var files: [JSONValue] = []

    init() {}

    init(json: JSONValue) {
        name = json["name"]?.string ?? ""
        let data = json["data"]
        let models = data?["model_ids"]?.array?.compactMap(\.string) ?? []
        modelId = models.first ?? ""
        moreModelIds = Array(models.dropFirst())
        systemPrompt = data?["system_prompt"]?.string ?? ""
        summary = data?["summary"]?.string ?? ""
        description = data?["description"]?.string ?? ""
        // Servers before machines kept it as `terminal_id`.
        machineId = data?["machine_id"]?.string ?? data?["terminal_id"]?.string ?? json["machine_id"]?.string ?? ""
        workingDirectory = data?["working_directory"]?.string ?? ""
        memoryFolderOnly = data?["memory"]?.string == "folder"
        files = data?["files"]?.array ?? []
    }

    /// The parts Linda edits, as the web app's folder editor and page send them; the server merges them into the
    /// folder's `data`, so its sharing and anything else stay.
    var data: [String: JSONValue] {
        let directory = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            "summary": .string(summary.trimmingCharacters(in: .whitespacesAndNewlines)),
            "description": .string(description.trimmingCharacters(in: .whitespacesAndNewlines)),
            "model_ids": .array((modelId.isEmpty ? [] : [modelId] + moreModelIds).map { .string($0) }),
            "machine_id": machineId.isEmpty ? .null : .string(machineId),
            "working_directory": machineId.isEmpty || directory.isEmpty ? .null : .string(directory),
            "system_prompt": .string(systemPrompt),
            "memory": memoryFolderOnly ? .string("folder") : .null,
            "files": .array(files),
        ]
    }

    func has(_ base: KnowledgeBase) -> Bool { files.contains { $0["id"]?.string == base.id } }

    mutating func set(_ base: KnowledgeBase, on: Bool) {
        files.removeAll { $0["id"]?.string == base.id }
        if on {
            files.append(.object(["type": .string("collection"), "id": .string(base.id), "name": .string(base.name),
                                  "description": .string(base.description)]))
        }
    }

    /// What's attached that isn't one of `bases`: files and notes added on the web.
    func others(than bases: [KnowledgeBase]) -> [JSONValue] {
        let ids = Set(bases.map(\.id))
        return files.filter { !ids.contains($0["id"]?.string ?? "") }
    }
}

/// The parts of a folder's page, as the web app's tabs. Tasks, its fifth, has no place in Linda.
enum FolderTab: String, CaseIterable, Identifiable {
    case overview, chats, knowledge
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "Overview"
        case .chats: "Chats"
        case .knowledge: "Knowledge"
        }
    }
    /// Overview always shows; the others can be hidden, as with the web app's ⋯ beside its tabs.
    static let optional: [FolderTab] = [.chats, .knowledge]

    /// The tabs shown, given the hidden ones as saved ("chats,knowledge"; a name from an older Linda is ignored).
    static func shown(hidden raw: String) -> [FolderTab] {
        let hidden = Set(raw.split(separator: ",").map(String.init))
        return allCases.filter { $0 == .overview || !hidden.contains($0.rawValue) }
    }

    static func hiddenRaw(_ raw: String, setting tab: FolderTab, shown: Bool) -> String {
        var hidden = Set(raw.split(separator: ",").map(String.init))
        if shown { hidden.remove(tab.rawValue) } else { hidden.insert(tab.rawValue) }
        return hidden.sorted().joined(separator: ",")
    }
}

/// What a folder's page and its settings pane show and change together: its settings, saved a moment after each
/// change (there is no Save button, as in the chat's settings), and its chats.
@Observable @MainActor
final class FolderPageModel {
    let folderId: String
    @ObservationIgnored private weak var app: AppModel?

    var settings = FolderSettings() {
        didSet { if loaded, settings != saved { scheduleSave() } }
    }
    /// What the server has.
    private(set) var saved = FolderSettings()
    private(set) var loaded = false
    /// The folder's own chats, newest first.
    private(set) var chats: [ChatSummary] = []
    private(set) var chatsLoaded = false
    var tab: FolderTab = .overview
    private(set) var loadError: String?
    private(set) var saveError: String?
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// How long after the last change the settings are saved.
    @ObservationIgnored var saveDelay: Duration = .milliseconds(700)

    init(folderId: String, app: AppModel?) {
        self.folderId = folderId
        self.app = app
    }

    var hasUnsavedChanges: Bool { loaded && settings != saved }

    /// Reads the folder's settings. Changes not saved yet are kept.
    func load() async {
        guard let api = app?.api else { return }
        do {
            let read = FolderSettings(json: try await api.folder(folderId))
            loadError = nil
            guard !hasUnsavedChanges else { return }
            saved = read
            settings = read
            loaded = true
        } catch {
            if !loaded { loadError = error.localizedDescription }
        }
    }

    func loadChats() async {
        guard let app, let api = app.api else { return }
        let shared = app.folders.first { $0.id == folderId }?.isShared ?? false
        guard let list = try? await api.folderChats(folderId, shared: shared) else { return }
        chats = list.sorted { $0.updatedAt > $1.updatedAt }
        chatsLoaded = true
    }

    /// The folder was renamed somewhere else (the sidebar's Rename): the name here follows unless it's being typed.
    func noteName(_ name: String) {
        guard loaded, settings.name == saved.name, saved.name != name else { return }
        saved.name = name
        settings.name = name
    }

    private func scheduleSave() {
        pending?.cancel()
        let delay = saveDelay
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            await self.commit()
        }
    }

    /// Saves what changed now, without the wait.
    func saveNow() async {
        pending?.cancel()
        pending = nil
        await commit()
    }

    private func commit() async {
        let snapshot = settings
        // A folder needs a name: one cleared mid-edit is saved once it has one again.
        guard loaded, snapshot != saved, !snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let app else { return }
        do {
            try await app.saveFolder(folderId, snapshot)
            saved = snapshot
            saveError = nil
            if settings != saved { scheduleSave() }
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// Everything the server lets a folder have, in one form: its name and description, what its chats start with
/// (instructions, model, machine and where on it), its knowledge and its memory. In the pane beside the folder's
/// page on the Mac and on a screen of its own on the iPhone.
struct FolderSettingsForm: View {
    @Environment(AppModel.self) private var app
    @Bindable var page: FolderPageModel

    private var folder: ChatFolder? { app.folders.first { $0.id == page.folderId } }
    private var readOnly: Bool { folder.map { $0.isShared && !$0.writeAccess } ?? false }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $page.settings.name).uiTestID("folder.settings.name")
                TextField("Description", text: $page.settings.description, prompt: Text("What this folder is for"), axis: .vertical)
                    .lineLimit(1...4)
                    .uiTestID("folder.settings.description")
            }
            if app.allows("chat.system_prompt") {
                Section {
                    TextField("System Prompt", text: $page.settings.systemPrompt, prompt: Text("How replies in this folder should go"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(4...10)
                        .uiTestID("folder.settings.prompt")
                } header: {
                    Text("System Prompt")
                }
            }
            Section {
                Picker("Default Model", selection: $page.settings.modelId) {
                    Text("Same as Other Chats").tag("")
                    if !page.settings.modelId.isEmpty, !app.models.contains(where: { $0.id == page.settings.modelId }) {
                        Text(page.settings.modelId).tag(page.settings.modelId)
                    }
                    ForEach(app.models) { Text($0.name).tag($0.id) }
                }
                .uiTestID("folder.settings.model")
            } footer: {
                Text("New chats in this folder start with it.").frame(maxWidth: .infinity, alignment: .leading)
            }
            if app.machinesAvailable, !app.machines.isEmpty || !page.settings.machineId.isEmpty {
                Section {
                    Picker("Machine", selection: $page.settings.machineId) {
                        Text("None").tag("")
                        if !page.settings.machineId.isEmpty, !app.machines.contains(where: { $0.id == page.settings.machineId }) {
                            Text(app.deviceNames[page.settings.machineId] ?? "Unavailable Machine").tag(page.settings.machineId)
                        }
                        ForEach(app.machines) { Text($0.displayName).tag($0.id) }
                    }
                    .uiTestID("folder.settings.machine")
                    if !page.settings.machineId.isEmpty {
                        TextField("Working Directory", text: $page.settings.workingDirectory, prompt: Text("The machine's own"))
                            .autocorrectionDisabled()
                            .uiTestID("folder.settings.directory")
                    }
                } footer: {
                    Text("Where this folder's chats run commands and code.").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            let others = page.settings.others(than: app.knowledge)
            if !app.knowledge.isEmpty || !others.isEmpty {
                Section {
                    ForEach(app.knowledge) { base in
                        Toggle(isOn: Binding(get: { page.settings.has(base) }, set: { page.settings.set(base, on: $0) })) {
                            Label(base.name, systemImage: "book.closed")
                        }
                    }
                    ForEach(Array(others.enumerated()), id: \.offset) { _, file in
                        LabeledContent {
                            Button("Remove", systemImage: "minus.circle") { page.settings.files.removeAll { $0 == file } }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove file from folder")
                        } label: { Label(file["name"]?.string ?? "File", systemImage: FolderKnowledge.symbol(file)) }
                    }
                } header: {
                    Text("Knowledge")
                } footer: {
                    Text("Chats in this folder can use what's turned on here.").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if app.memoryEnabled {
                Section {
                    Picker("Memory", selection: $page.settings.memoryFolderOnly) {
                        Text("Same as Other Chats").tag(false)
                        Text("This Folder Only").tag(true)
                    }
                    .uiTestID("folder.settings.memory")
                } footer: {
                    Text(page.settings.memoryFolderOnly
                         ? "Chats here remember only what was learned in this folder."
                         : "Chats here remember what your other chats do.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if readOnly {
                Section { Label("Shared with you to read. Only its owner can change it.", systemImage: "lock") }
            }
            if let error = page.saveError ?? page.loadError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).uiTestID("folder.settings.error") }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .disabled(!page.loaded || readOnly)
        .overlay { if !page.loaded, page.loadError == nil { ProgressView() } }
        .uiTestContainer("folder.settings")
        .task(id: page.folderId) { if !page.loaded { await page.load() } }
        .onChange(of: folder?.name) { _, name in if let name { page.noteName(name) } }
        // Leaving with a change still waiting saves it now.
        .onDisappear { Task { await page.saveNow() } }
    }
}

/// How one of a folder's knowledge entries is shown.
enum FolderKnowledge {
    static func symbol(_ file: JSONValue) -> String {
        switch file["type"]?.string {
        case "collection": "book.closed"
        case "note": "note.text"
        default: "doc"
        }
    }

    static func kind(_ file: JSONValue) -> String {
        switch file["type"]?.string {
        case "collection": "Knowledge base"
        case "note": "Note"
        default: "File"
        }
    }
}

#if os(macOS)
/// A folder's settings as a pane of their own beside its page: never the chat's settings pane, and one closes
/// the other (he asked for folder settings to open at the side as chat settings do, but not in the same panel).
struct FolderSettingsPanel: View {
    @Environment(AppModel.self) private var app
    let folderId: String

    var body: some View {
        FolderSettingsForm(page: app.folderPage(for: folderId))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
            .modifier(PanelToolbar(icon: "gearshape", title: "Folder Settings", close: { app.showingFolderSettings = false }) {
                ToolbarItem { EmptyView() }
            })
    }
}
#endif
