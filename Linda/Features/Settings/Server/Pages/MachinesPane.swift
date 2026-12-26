import SwiftUI

/// The server's machines (Admin › Settings › Machines): Open Terminal servers it reaches for people's
/// terminals and files. The list is one setting, saved whole. An entry is either an address somebody typed,
/// or a machine the server set up itself, over SSH or on its own computer: of those the list can only
/// change the name and whether it's on (the server puts the address, key and SSH details back on a save,
/// and puts back a machine the list left out), so they are restarted, updated and removed through the
/// server's machine routes instead.
///
/// What a save does to the entries, as Open WebUI 0.14.1 reads them: every key of an entry is kept, known
/// to the server or not, except `policy` and `lifecycle`, which it takes out of each entry; keys an entry
/// lacks are filled in with the server's defaults; and an entry whose address starts with ssh:// or local://
/// without being a machine the server holds is left out.
nonisolated enum MachineConnections {
    nonisolated static let key = "MACHINE_CONNECTIONS"
    nonisolated static let endpoint = ServerConfigEndpoint("/api/v1/configs/machines")
    nonisolated static let verifyPath = "/api/v1/configs/machines/verify"

    nonisolated enum Kind: Hashable, Sendable { case address, ssh, local }

    /// Keys the server takes out of every entry when the list is saved.
    nonisolated static let droppedOnSave = ["lifecycle", "policy"]

    /// The machines in order. A server that holds none may answer null.
    nonisolated static func list(in group: JSONValue?) -> [JSONValue] {
        group?[key]?.array ?? []
    }

    /// What the server keeps about a machine it set up, under the entry's `ssh` or `local`: `status`
    /// (`installing`, `ready`, `error`), `error`, `warning`, `version`, and for SSH the address.
    nonisolated static func state(of entry: JSONValue) -> JSONValue? {
        if entry["local"]?.object != nil { return entry["local"] }
        return entry["ssh"]?.object != nil ? entry["ssh"] : nil
    }

    /// Whether the server treats the entry as a machine of its own on a save: it has an ID and something
    /// under `ssh` or `local`. Only these answer to the routes that restart, update and uninstall.
    nonisolated static func isManaged(_ entry: JSONValue) -> Bool {
        guard let id = entry["id"]?.string, !id.isEmpty else { return false }
        return entry["ssh"]?.object?.isEmpty == false || entry["local"]?.object?.isEmpty == false
    }

    /// An entry with a machine's kind of address that isn't one the server holds. The server leaves these
    /// out of the list on every save.
    nonisolated static func isLeftover(_ entry: JSONValue) -> Bool {
        let url = entry["url"]?.string ?? ""
        return !isManaged(entry) && (url.hasPrefix("ssh://") || url.hasPrefix("local://"))
    }

    /// The keys among `droppedOnSave` that entries of the list carry, so a save can say what it loses.
    nonisolated static func keysLostOnSave(in list: [JSONValue]) -> [String] {
        droppedOnSave.filter { key in list.contains { $0[key] != nil && $0[key]?.isNull == false } }
    }

    nonisolated static func kind(of entry: JSONValue) -> Kind {
        let url = entry["url"]?.string ?? ""
        if entry["ssh"]?.object != nil || url.hasPrefix("ssh://") { return .ssh }
        if entry["local"]?.object != nil || url.hasPrefix("local://") { return .local }
        return .address
    }

    nonisolated static func title(of entry: JSONValue) -> String {
        if let name = entry["name"]?.string, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        switch kind(of: entry) {
        case .address:
            let url = entry["url"]?.string ?? ""
            return url.isEmpty ? "Unnamed machine" : url
        case .ssh: return entry["ssh"]?["host"]?.string ?? "Unnamed machine"
        case .local: return "The server's computer"
        }
    }

    /// The gray line under a machine's name: where it is, and that it's off.
    nonisolated static func detail(of entry: JSONValue) -> String? {
        var parts: [String] = []
        switch kind(of: entry) {
        case .address:
            if let url = entry["url"]?.string, !url.isEmpty, url != title(of: entry) { parts.append(url) }
        case .ssh:
            if let host = entry["ssh"]?["host"]?.string, !host.isEmpty {
                let user = entry["ssh"]?["username"]?.string ?? ""
                parts.append("Over SSH at " + (user.isEmpty ? host : "\(user)@\(host)"))
            } else {
                parts.append("Over SSH")
            }
        case .local:
            parts.append("On the server's own computer")
        }
        if isLeftover(entry) {
            parts.append("Not a machine the server holds any more: the next save takes it off the list")
        } else if let state = state(of: entry) {
            if let version = state["version"]?.string, !version.isEmpty { parts.append("Open Terminal \(version)") }
            switch state["status"]?.string ?? "" {
            case "ready", "": break
            case "installing": parts.append("Installing")
            case "error":
                let reason = state["error"]?.string ?? ""
                parts.append(reason.isEmpty ? "Couldn't be installed" : "Failed: \(ServerListText.tail(reason, limit: 300))")
            case let other: parts.append(other.capitalized)
            }
            if let warning = state["warning"]?.string, !warning.isEmpty { parts.append(ServerListText.tail(warning, limit: 300)) }
        }
        if entry["enabled"]?.bool == false { parts.append("Turned off") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A machine at an address, before anything is typed. The server takes any text as such a machine's ID
    /// (it gives the `m_` and eight hex digits form only to machines it sets up) and uses it in addresses,
    /// and with colons around it, so it is a lowercase UUID.
    nonisolated static func new(id: String) -> JSONValue {
        .object(["id": .string(id), "name": .string(""), "enabled": .bool(true), "url": .string(""),
                 "key": .string(""), "auth_type": .string("bearer")])
    }

    /// The entry with these values. Every other key stays as it came. Of a machine the server set up, only
    /// the name and whether it's on change.
    nonisolated static func edited(_ entry: JSONValue, name: String, url: String, key: String, authType: String,
                                   enabled: Bool) -> JSONValue {
        var object = entry.object ?? [:]
        object["name"] = .string(name.trimmingCharacters(in: .whitespaces))
        object["enabled"] = .bool(enabled)
        guard kind(of: entry) == .address else { return .object(object) }
        let wasURL = entry["url"]?.string ?? "", wasKey = entry["key"]?.string ?? ""
        object["url"] = .string(url == wasURL ? wasURL : cleanURL(url))
        object["key"] = .string(key == wasKey ? wasKey : key.trimmingCharacters(in: .whitespacesAndNewlines))
        object["auth_type"] = .string(authType)
        return .object(object)
    }

    /// The list with `entry` at `index`, or added at the end.
    nonisolated static func list(_ list: [JSONValue], putting entry: JSONValue, at index: Int?) -> [JSONValue] {
        var list = list
        if let index, list.indices.contains(index) { list[index] = entry } else { list.append(entry) }
        return list
    }

    nonisolated static func list(_ list: [JSONValue], removing index: Int) -> [JSONValue] {
        var list = list
        if list.indices.contains(index) { list.remove(at: index) }
        return list
    }

    nonisolated static func cleanURL(_ text: String) -> String {
        var url = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        return url
    }

    /// What a check's answer, `{"status": true, "type": "orchestrator" or "terminal"}`, says. The server
    /// works an entry as an orchestrator only when its `server_type` says so, which the list here doesn't
    /// set: how Open WebUI's own page fills it in isn't something Linda can read from the server.
    nonisolated static func checkSuccess(_ answer: JSONValue, entry: JSONValue) -> String {
        switch answer["type"]?.string {
        case "orchestrator":
            entry["server_type"]?.string == "orchestrator"
                ? "The server reached it. It starts a terminal for each person."
                : "The server reached it. It starts a terminal for each person, and the server uses it that way only when it was added as one: add it in Open WebUI's admin settings."
        case "terminal": "The server reached it. It is one Open Terminal."
        default: "The server reached it."
        }
    }

    /// The server answers 400 for an address it couldn't reach, and 403 to an admin only while it has
    /// machines and tool servers turned off. The key never shows.
    nonisolated static func checkFailure(_ error: Error, key: String) -> String {
        let text: String
        if let api = error as? APIError {
            switch api.status {
            case 400: text = "The server couldn't reach a machine at this address with this key."
            case 401: text = ServerConfigStore.message(for: error, saving: false)
            case 403: text = "The server refused: \(api.message)."
            default: text = "The server answered with an error (\(api.status)): \(api.message)."
            }
        } else {
            text = ServerConfigStore.message(for: error, saving: false)
        }
        return ServerListText.hiding(key, in: text)
    }

    // MARK: Machines the server set up

    nonisolated static func managedPath(_ id: String, _ action: String? = nil) -> String {
        "/api/v1/machines/managed/\(id)" + (action.map { "/\($0)" } ?? "")
    }

    /// A machine's log from its answer, `{"logs": "…"}`: the end of the log as one text.
    nonisolated static func logs(from answer: JSONValue) -> String {
        var text = answer["logs"]?.string ?? ""
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    /// What is wrong with an SSH address, as the server checks it; nil when it reads.
    nonisolated static func sshProblem(host: String, port: String, username: String) -> String? {
        if host.isEmpty || host.count > 253 || host.range(of: #"^[A-Za-z0-9.\-:\[\]]+$"#, options: .regularExpression) == nil {
            return "Enter the machine's host name or IP address."
        }
        guard let number = Int(port), (1...65535).contains(number) else { return "The port is a number from 1 to 65535." }
        if username.range(of: #"^[a-z_][a-z0-9_.\-]{0,31}$"#, options: .regularExpression) == nil {
            return "Enter the account's user name, in lowercase."
        }
        return nil
    }

    nonisolated static func sshTarget(host: String, port: String, username: String) -> JSONValue {
        .object(["host": .string(host), "port": .number(Double(Int(port) ?? 22)), "username": .string(username)])
    }

    /// `target` with more keys, for the requests that take the SSH address and something else.
    nonisolated static func sshBody(_ target: JSONValue, adding more: [String: JSONValue]) -> JSONValue {
        .object((target.object ?? [:]).merging(more) { $1 })
    }
}

/// Admin › Settings › Machines.
struct ServerMachinesPane: View {
    @Environment(AppModel.self) private var app
    @State private var store = ServerConfigStore(endpoint: MachineConnections.endpoint)

    private struct Editing: Identifiable {
        let id = UUID()
        /// nil: a new machine.
        var index: Int?
        var entry: JSONValue
    }

    private struct Managed: Identifiable, Hashable {
        var id: String
        var name: String
    }

    private enum Pending {
        case removeFromList(Int)
        case restart(Managed)
        case update(Managed)
        case uninstall(Managed)
        /// Uninstalling failed for this reason; removing it anyway leaves the software on the machine.
        case forget(Managed, String)
    }

    @State private var editing: Editing?
    @State private var pending: Pending?
    @State private var addingSSH = false
    @State private var logs: Managed?
    @State private var busy: String?
    @State private var error: String?
    @State private var done: String?
    @State private var lossNoticed = false

    private var machines: [JSONValue] { MachineConnections.list(in: store.draft) }
    private var lostOnSave: [String] { MachineConnections.keysLostOnSave(in: machines) }

    var body: some View {
        SettingsPage {
            ServerConfigStatus(store: store)
            if store.phase == .ready {
                ServerPaneMessages(error: $error, done: done)
                if store.isDirty, !lostOnSave.isEmpty, !lossNoticed {
                    SettingsNotice(text: "Saving takes \(lostOnSave.joined(separator: " and ")) out of the machines that have it: the server doesn't keep those when the list is saved.") {
                        lossNoticed = true
                    }
                }
                addressGroup
                managedGroup
                ServerConfigSaveBar(store: store)
            }
        }
        .task { await reload() }
        .sheet(item: $editing) { item in
            MachineEditor(entry: item.entry, isNew: item.index == nil) { edited in
                write(MachineConnections.list(machines, putting: edited, at: item.index))
            }
        }
        .sheet(isPresented: $addingSSH) {
            SSHMachineSheet { host in
                done = "The server is installing Open Terminal on \(host). The machine shows here when it's ready: use Reload. If it never shows, the install failed, and Open WebUI's admin settings say why."
                Task { await reload() }
            }
        }
        .sheet(item: $logs) { machine in
            ServerLogSheet(title: "Log of \(machine.name)") { add in
                guard let api = app.api else { return }
                let request = try api.adminRequest("GET", MachineConnections.managedPath(machine.id, "logs"), query: ["lines": "500"])
                add(MachineConnections.logs(from: try await api.adminJSON(request)))
            }
        }
        .confirmationDialog(pendingTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            pendingButtons
        } message: {
            Text(pendingMessage)
        }
    }

    private var addressGroup: some View {
        SettingsGroup("Machines") {
            ForEach(Array(machines.enumerated()), id: \.offset) { index, entry in
                if MachineConnections.kind(of: entry) == .address {
                    SettingRow(MachineConnections.title(of: entry), detail: MachineConnections.detail(of: entry)) {
                        HStack(spacing: 8) {
                            Button("Edit…") { editing = Editing(index: index, entry: entry) }
                                .uiTestID("settings.machines.edit.\(index)")
                            Button("Remove…", role: .destructive) { pending = .removeFromList(index) }
                                .uiTestID("settings.machines.remove.\(index)")
                        }
                        .buttonStyle(SettingButtonStyle())
                    }
                }
            }
            SettingRow("New machine", detail: "An Open Terminal server at an address the server can reach.") {
                Button("Add…") {
                    editing = Editing(index: nil, entry: MachineConnections.new(id: UUID().uuidString.lowercased()))
                }
                .buttonStyle(SettingButtonStyle())
                .uiTestID("settings.machines.add")
            }
        }
    }

    private var managedGroup: some View {
        SettingsGroup("Set up by the server") {
            ForEach(Array(machines.enumerated()), id: \.offset) { index, entry in
                if MachineConnections.kind(of: entry) != .address {
                    let machine = Managed(id: entry["id"]?.string ?? "", name: MachineConnections.title(of: entry))
                    SettingRow(machine.name, detail: MachineConnections.detail(of: entry)) {
                        HStack(spacing: 8) {
                            if busy == machine.id { ProgressView().controlSize(.small) }
                            Button("Edit…") { editing = Editing(index: index, entry: entry) }
                                .buttonStyle(SettingButtonStyle())
                            Menu("Manage") {
                                Button("Show Log") { logs = machine }
                                Button("Restart…") { pending = .restart(machine) }
                                Button("Update Open Terminal…") { pending = .update(machine) }
                                Divider()
                                Button("Remove…", role: .destructive) { pending = .uninstall(machine) }
                            }
                            .fixedSize()
                            // The server's machine routes know only the machines it holds.
                            .disabled(!MachineConnections.isManaged(entry) || busy != nil)
                        }
                    }
                }
            }
            SettingRow("Machine over SSH", detail: "The server signs in to a computer over SSH, installs Open Terminal there and keeps it running.") {
                Button("Add…") { addingSSH = true }
                    .buttonStyle(SettingButtonStyle())
                    .uiTestID("settings.machines.addSSH")
            }
            SettingRow("Reload", detail: "A machine being set up shows here once the server has it.") {
                Button("Reload") { Task { await reload() } }.buttonStyle(SettingButtonStyle())
            }
        }
    }

    // MARK: Confirmations

    private var pendingTitle: String {
        switch pending {
        case .removeFromList(let index):
            "Remove \(machines.indices.contains(index) ? MachineConnections.title(of: machines[index]) : "this machine")?"
        case .restart(let machine): "Restart Open Terminal on \(machine.name)?"
        case .update(let machine): "Install Open Terminal again on \(machine.name)?"
        case .uninstall(let machine): "Remove \(machine.name)?"
        case .forget(let machine, _): "Remove \(machine.name) anyway?"
        case nil: ""
        }
    }

    private var pendingMessage: String {
        switch pending {
        case .removeFromList: "People can no longer use it once you save. Nothing changes on the machine itself."
        case .restart: "Terminals that are open on it close."
        case .update: "The server installs the machine's chosen Open Terminal version again, which is the newest one unless a version was picked, and restarts it. Terminals that are open on it close."
        case .uninstall: "The server uninstalls Open Terminal from the machine and takes it off the list. This can't be undone."
        case .forget(_, let reason): "\(reason) Removing it anyway takes it off the list and leaves Open Terminal installed on the machine."
        case nil: ""
        }
    }

    @ViewBuilder
    private var pendingButtons: some View {
        switch pending {
        case .removeFromList(let index):
            Button("Remove", role: .destructive) { write(MachineConnections.list(machines, removing: index)) }
        case .restart(let machine):
            // Answers `{"status": true}` once Open Terminal is back.
            Button("Restart") { run(machine, doing: "restart \(machine.name)", done: "Restarted \(machine.name).") { api in
                _ = try await api.adminSend(try api.adminRequest("POST", MachineConnections.managedPath(machine.id, "restart"), timeout: 120))
            } }
        case .update(let machine):
            // Without a body the machine keeps its chosen version and packages. Answers at once with
            // `{"status": "installing"}`; how it ends shows in the machine's line after a reload.
            Button("Install") { run(machine, doing: "update \(machine.name)", done: "The server is installing Open Terminal on \(machine.name). Reload to see when it's done.") { api in
                _ = try await api.adminSend(try api.adminRequest("POST", MachineConnections.managedPath(machine.id, "upgrade")))
            } }
        case .uninstall(let machine):
            Button("Uninstall and Remove", role: .destructive) { Task { await uninstall(machine, force: false) } }
        case .forget(let machine, _):
            Button("Remove Anyway", role: .destructive) { Task { await uninstall(machine, force: true) } }
        case nil:
            EmptyView()
        }
        Button("Cancel", role: .cancel) {}
    }

    // MARK: Work

    private func write(_ list: [JSONValue]) {
        store.set([MachineConnections.key], .array(list))
    }

    private func reload() async {
        guard let api = app.api else { return }
        await store.load(api: api)
    }

    private func run(_ machine: Managed, doing: String, done message: String, _ work: @escaping (APIClient) async throws -> Void) {
        Task {
            guard let api = app.api else { return }
            busy = machine.id
            defer { busy = nil }
            do {
                try await work(api)
                error = nil
                done = message
                await reload()
            } catch {
                self.error = ServerListText.failure(doing, error)
            }
        }
    }

    private func uninstall(_ machine: Managed, force: Bool) async {
        guard let api = app.api else { return }
        busy = machine.id
        defer { busy = nil }
        do {
            let request = try api.adminRequest("DELETE", MachineConnections.managedPath(machine.id),
                                               query: force ? ["force": "true"] : [:], timeout: 180)
            _ = try await api.adminSend(request)
            error = nil
            done = "Removed \(machine.name)."
            await reload()
            // A reload keeps a list with edits in it, where the machine would still show.
            if machines.contains(where: { $0["id"]?.string == machine.id }) {
                write(machines.filter { $0["id"]?.string != machine.id })
            }
            await app.refresh(force: true)
        } catch {
            let reason = ServerListText.failure("uninstall Open Terminal from \(machine.name)", error)
            // A machine that can't be reached can still be taken off the list.
            if !force, (error as? APIError)?.status == 400 {
                pending = .forget(machine, reason)
            } else {
                self.error = reason
            }
        }
    }
}

/// One machine being edited. Done puts it in the list; the pane's Save sends the list to the server.
private struct MachineEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private struct CheckResult: Equatable {
        var text: String
        var reached: Bool
    }

    let entry: JSONValue
    let isNew: Bool
    let done: (JSONValue) -> Void

    @State private var name: String
    @State private var url: String
    @State private var key: String
    @State private var authType: String
    @State private var enabled: Bool
    @State private var checking = false
    @State private var result: CheckResult?

    init(entry: JSONValue, isNew: Bool, done: @escaping (JSONValue) -> Void) {
        self.entry = entry
        self.isNew = isNew
        self.done = done
        _name = State(initialValue: entry["name"]?.string ?? "")
        _url = State(initialValue: entry["url"]?.string ?? "")
        _key = State(initialValue: entry["key"]?.string ?? "")
        _authType = State(initialValue: entry["auth_type"]?.string ?? "bearer")
        _enabled = State(initialValue: entry["enabled"]?.bool ?? true)
    }

    private var atAddress: Bool { MachineConnections.kind(of: entry) == .address }
    private var edited: JSONValue {
        MachineConnections.edited(entry, name: name, url: url, key: key, authType: authType, enabled: enabled)
    }

    var body: some View {
        SheetContainer(isNew ? "New Machine" : "Edit Machine", width: .form,
                       primary: SheetAction(title: "Done", isEnabled: !atAddress || !MachineConnections.cleanURL(url).isEmpty) {
                           done(edited)
                           dismiss()
                       },
                       id: "machine.edit") {
            SheetSection {
                SheetField("Name") {
                    TextField("Name", text: $name, prompt: Text("Shown where people pick a machine"))
                }
                if atAddress {
                    SheetField("URL") {
                        TextField("URL", text: $url, prompt: Text("http://open-terminal:8000")).serverEntry(url: true)
                    }
                    SheetField("Sign in with") {
                        Picker("Sign in with", selection: $authType) {
                            ServerChoices(list: [("bearer", "API key"), ("session", "The person's session"),
                                                 ("system_oauth", "The person's single sign-on"), ("none", "Nothing")],
                                          current: authType)
                        }
                        .fixedSize()
                    }
                    // With the person's session the server still uses the key itself, to read what the
                    // machine offers and to check it.
                    if authType == "bearer" || authType == "session" {
                        SheetField("API key", detail: authType == "session" ? "What the server itself signs in with." : nil) {
                            SecureField("API key", text: $key, prompt: Text("The machine's key")).privacySensitive()
                        }
                    }
                }
                SheetField("Use this machine", detail: "Off keeps it in the list without offering it to anyone.") {
                    Toggle("Use this machine", isOn: $enabled).toggleStyle(.switch)
                }
            }
            SheetSection {
                SheetField("Check connection", detail: "The server tries to reach the machine.") {
                    HStack(spacing: 8) {
                        if checking { ProgressView().controlSize(.small) }
                        Button("Check") { Task { await check() } }
                            .buttonStyle(SettingButtonStyle())
                            .disabled(checking || MachineConnections.cleanURL(url).isEmpty)
                            .uiTestID("machine.check")
                    }
                }
                if let result {
                    SheetNote(text: result.text, kind: result.reached ? .info : .error)
                }
                if !atAddress {
                    SheetNote(text: "The server set this machine up, so its address and key are the server's to keep.")
                }
            }
        }
        .onChange(of: url) { result = nil }
        .onChange(of: key) { result = nil }
        .onChange(of: authType) { result = nil }
    }

    private func check() async {
        guard let api = app.api else { return }
        checking = true
        defer { checking = false }
        let machine = edited
        do {
            let answer: JSONValue = try await api.post(MachineConnections.verifyPath, body: machine)
            result = CheckResult(text: MachineConnections.checkSuccess(answer, entry: machine), reached: true)
        } catch {
            result = CheckResult(text: MachineConnections.checkFailure(error, key: machine["key"]?.string ?? ""), reached: false)
        }
    }
}

/// Adding a machine over SSH, as the server does it: it makes a key of its own for the machine and reads
/// the machine's fingerprint; once its key may sign in (added by hand, or by the server signing in once
/// with a password that it doesn't keep), it installs Open Terminal there.
private struct SSHMachineSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Called with the host once the server started installing.
    let started: (String) -> Void

    private struct Prepared: Equatable {
        var id: String
        var publicKey: String
        var hostKey: String
        var fingerprint: String
    }

    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var username = ""
    @State private var password = ""
    @State private var prepared: Prepared?
    @State private var working = false
    @State private var confirming = false
    @State private var error: String?

    private var problem: String? { MachineConnections.sshProblem(host: cleanHost, port: port, username: username) }
    private var cleanHost: String { host.trimmingCharacters(in: .whitespaces) }
    private var target: JSONValue { MachineConnections.sshTarget(host: cleanHost, port: port, username: username) }

    var body: some View {
        SheetContainer("Machine over SSH", width: .form,
                       primary: SheetAction(title: prepared == nil ? "Continue" : "Install…", isEnabled: problem == nil && !working,
                                            isBusy: working) {
                           if prepared == nil { Task { await prepare() } } else { confirming = true }
                       },
                       error: error, id: "machine.ssh") {
            SheetSection {
                SheetField("Name") {
                    TextField("Name", text: $name, prompt: Text("The host name"))
                }
                SheetField("Host") {
                    TextField("Host", text: $host, prompt: Text("machine.example.com")).serverEntry(url: true)
                }
                SheetField("Port") {
                    TextField("Port", text: $port, prompt: Text("22")).serverEntry()
                }
                SheetField("User name", detail: "The account the server signs in to. Installing extra packages later needs sudo without a password.") {
                    TextField("User name", text: $username, prompt: Text("ubuntu")).serverEntry()
                }
                if let problem, !host.isEmpty, !username.isEmpty {
                    SheetNote(text: problem, kind: .warning)
                }
            }
            if let prepared {
                SheetSection("The machine") {
                    SheetField("Fingerprint", detail: "Make sure this is the machine's own fingerprint before going on.") {
                        Text(prepared.fingerprint).textSelection(.enabled)
                    }
                }
                SheetSection("Letting the server in") {
                    SheetNote(text: "Add the server's key below to ~/.ssh/authorized_keys of that account on the machine. Or enter the account's password: the server signs in with it once to add the key, and doesn't keep it.")
                    SheetCode(text: prepared.publicKey)
                    SheetField("Password", detail: "Leave empty if you added the key yourself.") {
                        SecureField("Password", text: $password, prompt: Text("Optional")).privacySensitive()
                    }
                }
            }
        }
        .onChange(of: host) { prepared = nil }
        .onChange(of: port) { prepared = nil }
        .onChange(of: username) { prepared = nil }
        .confirmationDialog("Install Open Terminal on \(cleanHost)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Install") { Task { await install() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server signs in as \(username), installs the newest Open Terminal there and keeps it running. People the machine is shared with can run commands on it.")
        }
    }

    /// Has the server make its key and read the machine's fingerprint.
    private func prepare() async {
        guard let api = app.api else { return }
        working = true
        defer { working = false }
        do {
            let pair: JSONValue = try await api.post("/api/v1/machines/ssh/keypair")
            let probe: JSONValue = try await api.post("/api/v1/machines/ssh/probe", body: target)
            guard let id = pair["id"]?.string, let publicKey = pair["public_key"]?.string,
                  let hostKey = probe["host_key"]?.string else {
                error = "The server didn't answer the way this version of Linda expects."
                return
            }
            prepared = Prepared(id: id, publicKey: publicKey, hostKey: hostKey, fingerprint: probe["fingerprint"]?.string ?? hostKey)
            error = nil
        } catch {
            self.error = ServerListText.failure("reach \(cleanHost)", error)
        }
    }

    private func install() async {
        guard let api = app.api, let prepared else { return }
        working = true
        defer { working = false }
        let pinned = MachineConnections.sshBody(target, adding: ["host_key": .string(prepared.hostKey), "id": .string(prepared.id)])
        do {
            if !password.isEmpty {
                let body = MachineConnections.sshBody(pinned, adding: ["public_key": .string(prepared.publicKey), "password": .string(password)])
                do {
                    let _: JSONValue = try await api.post("/api/v1/machines/ssh/authorize", body: body)
                } catch {
                    self.error = ServerListText.hiding(password, in: ServerListText.failure("sign in to \(cleanHost) with this password", error))
                    return
                }
                password = ""
            }
            let body = MachineConnections.sshBody(pinned, adding: ["name": .string(name.trimmingCharacters(in: .whitespaces)),
                                                                   "version": .string("latest")])
            let _: JSONValue = try await api.post("/api/v1/machines/ssh", body: body)
            started(cleanHost)
            dismiss()
        } catch {
            self.error = ServerListText.failure("start installing on \(cleanHost)", error)
        }
    }
}
