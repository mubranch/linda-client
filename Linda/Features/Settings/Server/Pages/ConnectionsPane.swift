import SwiftUI

/// The model connections of the server (Admin › Settings › Connections) as Open WebUI keeps them: a list of
/// addresses, a list of keys at the same places (OpenAI only; an Ollama key sits in its options), and each
/// connection's options under its place in the list written as text ("0", "1").
///
/// The server only keeps options under such a place; older ones stored under the connection's address are
/// still read, but any save drops them. So every edit here writes the lists whole, with each connection's
/// options under its place.
nonisolated enum ServerConnections {
    nonisolated enum Kind: String, Hashable, Sendable, CaseIterable {
        case openAI = "openai"
        case ollama

        nonisolated var title: String { self == .openAI ? "OpenAI API" : "Ollama API" }
        nonisolated var enableKey: String { self == .openAI ? "ENABLE_OPENAI_API" : "ENABLE_OLLAMA_API" }
        nonisolated var urlsKey: String { self == .openAI ? "OPENAI_API_BASE_URLS" : "OLLAMA_BASE_URLS" }
        /// Only OpenAI has a list of keys.
        nonisolated var keysKey: String? { self == .openAI ? "OPENAI_API_KEYS" : nil }
        nonisolated var configsKey: String { self == .openAI ? "OPENAI_API_CONFIGS" : "OLLAMA_API_CONFIGS" }
        nonisolated var endpoint: ServerConfigEndpoint {
            ServerConfigEndpoint(get: "/\(rawValue)/config", post: "/\(rawValue)/config/update")
        }
        nonisolated var verifyPath: String { "/\(rawValue)/verify" }
        /// What the server takes a connection for when its options don't say.
        nonisolated var defaultConnectionType: String { self == .openAI ? "external" : "local" }
    }

    /// The group's connections in order, each `{"url": …, "key": …, "config": {…}}`; `config` is left out for
    /// a connection that has no options. Options are found as the server finds them: under the place, else
    /// under the address.
    nonisolated static func connections(in group: JSONValue, kind: Kind) -> [JSONValue] {
        let urls = group[kind.urlsKey]?.array ?? []
        let keys = kind.keysKey.flatMap { group[$0]?.array } ?? []
        let configs = group[kind.configsKey]?.object ?? [:]
        return urls.enumerated().map { index, value in
            let url = value.string ?? ""
            let place = String(index)
            let key: String
            switch kind {
            case .openAI: key = index < keys.count ? keys[index].string ?? "" : ""
            case .ollama: key = (configs[place] ?? configs[origin(of: url)])?["key"]?.string ?? ""
            }
            var connection: [String: JSONValue] = ["url": .string(url), "key": .string(key)]
            if let config = configs[place] ?? configs[url], config.object != nil { connection["config"] = config }
            return .object(connection)
        }
    }

    /// The group's lists for these connections, under the server's names: the addresses, the keys (OpenAI),
    /// and the options under each connection's place. Options of nothing in the list aren't carried.
    nonisolated static func fields(for connections: [JSONValue], kind: Kind) -> JSONValue {
        var urls: [JSONValue] = [], keys: [JSONValue] = [], configs: [String: JSONValue] = [:]
        for (index, connection) in connections.enumerated() {
            let key = connection["key"]?.string ?? ""
            urls.append(.string(connection["url"]?.string ?? ""))
            var config = connection["config"]?.object
            if kind == .ollama {
                if key != (config?["key"]?.string ?? "") {
                    var with = config ?? [:]
                    with["key"] = .string(key)
                    config = with
                }
            } else {
                keys.append(.string(key))
            }
            if let config { configs[String(index)] = .object(config) }
        }
        var fields: [String: JSONValue] = [kind.urlsKey: .array(urls), kind.configsKey: .object(configs)]
        if let keysKey = kind.keysKey { fields[keysKey] = .array(keys) }
        return .object(fields)
    }

    /// The group without the connection at `index`: the ones after it move up a place, and their options
    /// with them. The group's other settings stay.
    nonisolated static func removing(_ index: Int, from group: JSONValue, kind: Kind) -> JSONValue {
        var list = connections(in: group, kind: kind)
        guard list.indices.contains(index) else { return group }
        list.remove(at: index)
        var object = group.object ?? [:]
        for (key, value) in fields(for: list, kind: kind).object ?? [:] { object[key] = value }
        return .object(object)
    }

    /// What `/verify` takes: the address, the key and the connection's options.
    nonisolated static func verifyBody(for connection: JSONValue, kind: Kind) -> JSONValue {
        .object([
            "url": .string(cleanURL(connection["url"]?.string ?? "")),
            "key": .string(connection["key"]?.string ?? ""),
            "config": JSONValue.object(connection["config"]?.object ?? [:]),
        ])
    }

    /// A connection's options with `values` set; every other option stays as it was. A value that says
    /// nothing (empty, or the server's default) isn't written where the option isn't set, so a connection
    /// that was only looked at keeps its options, or keeps having none (nil).
    nonisolated static func config(_ config: JSONValue?, setting values: [String: JSONValue],
                                   defaults: [String: JSONValue] = [:]) -> JSONValue? {
        var object = config?.object
        for (key, value) in values {
            let existing = object?[key]
            if existing == value { continue }
            if existing.map(isEmpty) ?? true, isEmpty(value) || value == defaults[key] { continue }
            var with = object ?? [:]
            with[key] = value
            object = with
        }
        return object.map { .object($0) }
    }

    /// An address as it is saved: no spaces around it, no slash at its end (the server adds its own paths).
    nonisolated static func cleanURL(_ text: String) -> String {
        var url = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") { url.removeLast() }
        return url
    }

    /// What a connection's row says under its address: its name, prefix and tags, and that it's off.
    nonisolated static func summary(of connection: JSONValue) -> String? {
        let config = connection["config"]
        var parts: [String] = []
        if let name = config?["name"]?.string, !name.isEmpty { parts.append(name) }
        if let prefix = config?["prefix_id"]?.string, !prefix.isEmpty { parts.append("Prefix \(prefix)") }
        let tags = tagNames(config?["tags"])
        if !tags.isEmpty { parts.append("Tags: \(tags.joined(separator: ", "))") }
        if config?["enable"]?.bool == false { parts.append("Turned off") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Tags are kept as `[{"name": …}]`.
    nonisolated static func tagNames(_ tags: JSONValue?) -> [String] {
        (tags?.array ?? []).compactMap { $0["name"]?.string ?? $0.string }.filter { !$0.isEmpty }
    }

    /// The tags for these names; a tag that was there keeps whatever else it carried.
    nonisolated static func tags(named names: [String], keeping existing: JSONValue?) -> JSONValue {
        let old = existing?.array ?? []
        return .array(names.map { name in old.first { $0["name"]?.string == name } ?? .object(["name": .string(name)]) })
    }

    /// What a check that got through says.
    nonisolated static func checkSuccess(_ answer: JSONValue, kind: Kind) -> String {
        switch kind {
        case .openAI:
            guard let count = answer["data"]?.array?.count else { return "The server reached it." }
            return "The server reached it. It offers \(count) \(count == 1 ? "model" : "models")."
        case .ollama:
            guard let version = answer["version"]?.string, !version.isEmpty else { return "The server reached it." }
            return "The server reached it. It runs Ollama \(version)."
        }
    }

    /// What a failed check says. The server hands on the status the address answered with, so a 401 here is
    /// the address refusing the key. The key never shows, even where an answer repeats it.
    nonisolated static func checkFailure(_ error: Error, key: String) -> String {
        let text: String
        if let api = error as? APIError {
            switch api.status {
            case 401, 403: text = "The address answered, but refused the key (\(api.status))."
            case 404: text = "The address answered, but nothing is at that path (404). Check the URL."
            case 500...:
                text = "The server couldn't get an answer from this address" + (api.message.isEmpty ? "." : ": \(api.message)")
            default: text = "The address answered with an error (\(api.status))" + (api.message.isEmpty ? "." : ": \(api.message)")
            }
        } else if error is URLError {
            text = "Couldn't reach the Open WebUI server: \(error.localizedDescription)"
        } else if error is DecodingError {
            text = "The address answered, but not the way a model server does."
        } else {
            text = "Couldn't check: \(error.localizedDescription)"
        }
        return key.count >= 4 ? text.replacingOccurrences(of: key, with: "(key hidden)") : text
    }

    /// Scheme and host of an address: where an older Ollama key was stored.
    nonisolated private static func origin(of url: String) -> String {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme, let host = parts.host else { return url }
        return "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }

    nonisolated private static func isEmpty(_ value: JSONValue) -> Bool {
        switch value {
        case .null: true
        case .string(let text): text.isEmpty
        case .array(let items): items.isEmpty
        case .object(let object): object.isEmpty
        default: false
        }
    }
}

/// Admin › Settings › Connections: where the server gets its models from.
struct ServerConnectionsPane: View {
    @Environment(AppModel.self) private var app
    @State private var openAI = ServerConfigStore(endpoint: ServerConnections.Kind.openAI.endpoint)
    @State private var ollama = ServerConfigStore(endpoint: ServerConnections.Kind.ollama.endpoint)

    var body: some View {
        SettingsPage {
            ConnectionsGroup(kind: .openAI, store: openAI)
            ConnectionsGroup(kind: .ollama, store: ollama)
        }
        .task {
            guard let api = app.api else { return }
            await openAI.load(api: api)
            await ollama.load(api: api)
        }
    }
}

/// One kind of connection: its switch, its list, and its own Save.
private struct ConnectionsGroup: View {
    let kind: ServerConnections.Kind
    let store: ServerConfigStore

    private struct Editing: Identifiable {
        let id = UUID()
        /// nil: a new connection.
        var index: Int?
        var connection: JSONValue
    }

    @State private var editing: Editing?
    @State private var removing: Int?

    private var connections: [JSONValue] { ServerConnections.connections(in: store.draft, kind: kind) }
    private var enabled: Bool { store.value([kind.enableKey])?.bool ?? false }

    var body: some View {
        Group {
            ServerConfigStatus(store: store)
            if store.phase == .ready {
                SettingsGroup(kind.title) {
                    SettingRow(kind.title, detail: kind == .openAI
                               ? "Models from OpenAI and from services that speak its API."
                               : "Models from Ollama servers.") {
                        Toggle(kind.title, isOn: Binding(get: { enabled }, set: { on in
                            store.set([kind.enableKey], .bool(on))
                            write(connections)
                        }))
                        .labelsHidden().toggleStyle(.switch)
                        .uiTestID("settings.connections.\(kind.rawValue).enabled")
                    }
                    .sheet(item: $editing) { item in
                        ConnectionEditor(kind: kind, connection: item.connection, isNew: item.index == nil) { edited in
                            var list = connections
                            if let index = item.index, list.indices.contains(index) { list[index] = edited } else { list.append(edited) }
                            write(list)
                        }
                    }
                    .confirmationDialog("Remove \(removingName)?",
                                        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                        titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            if let index = removing { write(group: ServerConnections.removing(index, from: store.draft, kind: kind)) }
                            removing = nil
                        }
                        Button("Cancel", role: .cancel) { removing = nil }
                    } message: {
                        Text("Its API key and options go with it, and its models leave the list once you save.")
                    }
                    if enabled {
                        ForEach(Array(connections.enumerated()), id: \.offset) { index, connection in
                            let url = connection["url"]?.string ?? ""
                            SettingRow(url.isEmpty ? "No address" : url, detail: ServerConnections.summary(of: connection)) {
                                HStack(spacing: 8) {
                                    Button("Edit…") { editing = Editing(index: index, connection: connection) }
                                        .uiTestID("settings.connections.\(kind.rawValue).edit.\(index)")
                                    Button("Remove…", role: .destructive) { removing = index }
                                        .uiTestID("settings.connections.\(kind.rawValue).remove.\(index)")
                                }
                                .buttonStyle(SettingButtonStyle())
                            }
                        }
                        SettingRow("New connection", detail: kind == .openAI
                                   ? "An address that speaks the OpenAI API, such as https://api.openai.com/v1."
                                   : "An Ollama server, such as http://localhost:11434.") {
                            Button("Add…") {
                                editing = Editing(index: nil, connection: .object(["url": .string(""), "key": .string("")]))
                            }
                            .buttonStyle(SettingButtonStyle())
                            .uiTestID("settings.connections.\(kind.rawValue).add")
                        }
                    }
                }
                ServerConfigSaveBar(store: store)
            }
        }
    }

    private var removingName: String {
        guard let index = removing, connections.indices.contains(index),
              let url = connections[index]["url"]?.string, !url.isEmpty else { return "this connection" }
        return url
    }

    /// Every edit writes the lists whole: the server wants all of them in a save, though it may answer
    /// without one that was never set, and it drops options that aren't under a place in the list.
    private func write(_ list: [JSONValue]) {
        write(fields: ServerConnections.fields(for: list, kind: kind))
    }

    private func write(group: JSONValue) {
        write(fields: ServerConnections.fields(for: ServerConnections.connections(in: group, kind: kind), kind: kind))
    }

    private func write(fields: JSONValue) {
        for key in [kind.urlsKey, kind.keysKey, kind.configsKey].compactMap({ $0 }) {
            if let value = fields[key] { store.set([key], value) }
        }
    }
}

/// One connection being edited. Done puts it in the list; the pane's Save sends the list to the server.
private struct ConnectionEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private struct Header: Identifiable {
        let id = UUID()
        var name: String
        var value: String
        /// A value that isn't text is kept as it is.
        var kept: JSONValue?
    }

    private struct CheckResult: Equatable {
        var text: String
        var reached: Bool
    }

    let kind: ServerConnections.Kind
    let connection: JSONValue
    let isNew: Bool
    let done: (JSONValue) -> Void

    @State private var url: String
    @State private var key: String
    @State private var enabled: Bool
    @State private var connectionType: String
    @State private var authType: String
    @State private var provider: String
    @State private var apiVersion: String
    @State private var responses: Bool
    @State private var prefix: String
    @State private var modelIDs: String
    @State private var tags: String
    @State private var headers: [Header]
    @State private var checking = false
    @State private var result: CheckResult?

    init(kind: ServerConnections.Kind, connection: JSONValue, isNew: Bool, done: @escaping (JSONValue) -> Void) {
        self.kind = kind
        self.connection = connection
        self.isNew = isNew
        self.done = done
        let config = connection["config"]
        _url = State(initialValue: connection["url"]?.string ?? "")
        _key = State(initialValue: connection["key"]?.string ?? "")
        _enabled = State(initialValue: config?["enable"]?.bool ?? true)
        _connectionType = State(initialValue: config?["connection_type"]?.string ?? kind.defaultConnectionType)
        _authType = State(initialValue: config?["auth_type"]?.string ?? "bearer")
        _provider = State(initialValue: Self.provider(of: config))
        _apiVersion = State(initialValue: config?["api_version"]?.string ?? "")
        _responses = State(initialValue: config?["api_type"]?.string == "responses")
        _prefix = State(initialValue: config?["prefix_id"]?.string ?? "")
        _modelIDs = State(initialValue: ConfigFieldText.text(config?["model_ids"], list: true))
        _tags = State(initialValue: ServerConnections.tagNames(config?["tags"]).joined(separator: ", "))
        _headers = State(initialValue: (config?["headers"]?.object ?? [:]).sorted { $0.key < $1.key }.map { name, value in
            if case .string(let text) = value { return Header(name: name, value: text) }
            return Header(name: name, value: "", kept: value)
        })
    }

    /// Azure is named by `provider`, or by an older on/off option of its own.
    private static func provider(of config: JSONValue?) -> String {
        if let provider = config?["provider"]?.string, !provider.isEmpty { return provider }
        return config?["azure"]?.bool == true ? "azure" : ""
    }

    private var azure: Bool { kind == .openAI && provider == "azure" }

    var body: some View {
        SheetContainer(isNew ? "New Connection" : "Edit Connection", width: .form,
                       primary: SheetAction(title: "Done", isEnabled: !ServerConnections.cleanURL(url).isEmpty) {
                           done(edited)
                           dismiss()
                       },
                       id: "connection.\(kind.rawValue)") {
            SheetSection {
                SheetField("URL") {
                    TextField("URL", text: $url, prompt: Text(kind == .openAI ? "https://api.openai.com/v1" : "http://localhost:11434"))
                        .plainEntry(url: true)
                }
                SheetField("API key", detail: kind == .ollama ? "Only for an Ollama server that asks for one." : nil) {
                    SecureField("API key", text: $key, prompt: Text(kind == .openAI ? "Required by most services" : "None"))
                        .privacySensitive()
                }
                SheetField("Check connection", detail: "The server tries this address with this key.") {
                    HStack(spacing: 8) {
                        if checking { ProgressView().controlSize(.small) }
                        Button("Check") { Task { await check() } }
                            .buttonStyle(SettingButtonStyle())
                            .disabled(checking || ServerConnections.cleanURL(url).isEmpty)
                            .uiTestID("connection.check")
                    }
                }
                if let result {
                    SheetNote(text: result.text, kind: result.reached ? .info : .error)
                }
            }
            SheetSection("Connection") {
                SheetField("Use this connection", detail: "Off keeps it in the list without asking it for models.") {
                    Toggle("Use this connection", isOn: $enabled).toggleStyle(.switch)
                }
                SheetField("Runs", detail: "Marks its models as local or external in the model list.") {
                    Picker("Runs", selection: $connectionType) {
                        choices([("local", "Locally"), ("external", "Externally")], current: connectionType)
                    }
                    .fixedSize()
                }
                if kind == .openAI {
                    SheetField("Provider") {
                        Picker("Provider", selection: $provider) {
                            choices([("", "Standard"), ("azure", "Azure OpenAI"), ("llama.cpp", "llama.cpp"), ("lmstudio", "LM Studio")],
                                    current: provider)
                        }
                        .fixedSize()
                    }
                    if azure {
                        SheetField("API version") {
                            TextField("API version", text: $apiVersion, prompt: Text("2023-03-15-preview")).plainEntry()
                        }
                    }
                    SheetField("Use the Responses API", detail: "Instead of chat completions.") {
                        Toggle("Use the Responses API", isOn: $responses).toggleStyle(.switch)
                    }
                }
                SheetField("Sign in with") {
                    Picker("Sign in with", selection: $authType) {
                        choices(authChoices, current: authType)
                    }
                    .fixedSize()
                }
            }
            SheetSection("Models") {
                SheetField("Prefix", detail: "Put before each model's ID, to tell this connection's models from another's.") {
                    TextField("Prefix", text: $prefix, prompt: Text("None")).plainEntry()
                }
                SheetField("Model IDs", detail: azure
                           ? "Azure doesn't list its models: name your deployments, with commas between them."
                           : "Only these models, with commas between them. Leave empty for all the connection offers.") {
                    TextField("Model IDs", text: $modelIDs, prompt: Text("All")).plainEntry()
                }
                SheetField("Tags", detail: "Given to each of its models, with commas between them.") {
                    TextField("Tags", text: $tags, prompt: Text("None")).plainEntry()
                }
            }
            SheetSection("Headers") {
                ForEach($headers) { $header in
                    HStack(spacing: 10) {
                        TextField("Name", text: $header.name, prompt: Text("Name")).plainEntry()
                        if header.kept == nil {
                            // A header can carry a key, so its value is masked like one.
                            SecureField("Value", text: $header.value, prompt: Text("Value")).privacySensitive()
                        } else {
                            Text("Kept as it is").foregroundStyle(Palette.secondaryText)
                        }
                        Button("Remove", role: .destructive) { headers.removeAll { $0.id == header.id } }
                            .buttonStyle(SettingButtonStyle())
                    }
                    .textFieldStyle(.plain)
                    .padding(.vertical, 6)
                }
                SheetField("Extra headers", detail: "Sent with every request to this connection.") {
                    Button("Add Header") { headers.append(Header(name: "", value: "")) }
                        .buttonStyle(SettingButtonStyle())
                }
            }
        }
        .onChange(of: url) { result = nil }
        .onChange(of: key) { result = nil }
    }

    private var authChoices: [(String, String)] {
        var list: [(String, String)] = [("bearer", "API key"), ("none", "Nothing"), ("session", "The person's session"),
                                        ("system_oauth", "The person's single sign-on")]
        if azure { list.append(("microsoft_entra_id", "Microsoft Entra ID")) }
        return list
    }

    /// The choices of a picker, with a value the server holds that isn't among them kept choosable.
    @ViewBuilder
    private func choices(_ list: [(String, String)], current: String) -> some View {
        if !list.contains(where: { $0.0 == current }) {
            Text(current.isEmpty ? "Not set" : current).tag(current)
        }
        ForEach(list, id: \.0) { Text($0.1).tag($0.0) }
    }

    /// The connection as edited. What wasn't changed goes back exactly as it came.
    private var edited: JSONValue {
        let config = connection["config"]
        let wasURL = connection["url"]?.string ?? "", wasKey = connection["key"]?.string ?? ""
        var values: [String: JSONValue] = [
            "enable": .bool(enabled),
            "connection_type": .string(connectionType),
            "auth_type": .string(authType),
            "prefix_id": .string(prefix.trimmingCharacters(in: .whitespaces)),
            "model_ids": ConfigFieldText.list(modelIDs),
        ]
        let names = ConfigFieldText.list(tags).array?.compactMap(\.string) ?? []
        if names != ServerConnections.tagNames(config?["tags"]) {
            values["tags"] = ServerConnections.tags(named: names, keeping: config?["tags"])
        }
        var headerValues: [String: JSONValue] = [:]
        for header in headers {
            let name = header.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { headerValues[name] = header.kept ?? .string(header.value) }
        }
        values["headers"] = .object(headerValues)
        if kind == .openAI {
            if provider != Self.provider(of: config) {
                values["provider"] = .string(provider)
                if config?["azure"] != nil { values["azure"] = .bool(provider == "azure") }
            }
            if azure || config?["api_version"] != nil {
                values["api_version"] = .string(apiVersion.trimmingCharacters(in: .whitespaces))
            }
            if responses != (config?["api_type"]?.string == "responses") {
                values["api_type"] = .string(responses ? "responses" : "")
            }
        }
        let defaults: [String: JSONValue] = ["enable": .bool(true), "connection_type": .string(kind.defaultConnectionType),
                                             "auth_type": .string("bearer")]
        var out: [String: JSONValue] = [
            "url": .string(url == wasURL ? wasURL : ServerConnections.cleanURL(url)),
            "key": .string(key == wasKey ? wasKey : key.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        if let config = ServerConnections.config(config, setting: values, defaults: defaults) { out["config"] = config }
        return .object(out)
    }

    private func check() async {
        guard let api = app.api else { return }
        checking = true
        defer { checking = false }
        let connection = edited
        do {
            let answer: JSONValue = try await api.post(kind.verifyPath, body: ServerConnections.verifyBody(for: connection, kind: kind))
            result = CheckResult(text: ServerConnections.checkSuccess(answer, kind: kind), reached: true)
        } catch {
            result = CheckResult(text: ServerConnections.checkFailure(error, key: connection["key"]?.string ?? ""), reached: false)
        }
    }
}

private extension View {
    /// A field for an address or an ID: nothing corrected or capitalized on iPhone.
    @ViewBuilder
    func plainEntry(url: Bool = false) -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(url ? .URL : .default)
        #else
        self.autocorrectionDisabled()
        #endif
    }
}
