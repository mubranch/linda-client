import SwiftUI

/// Admin › Settings › Images: whether images can be made and edited, the default models, and the services
/// that do the work (`IMAGE_CONNECTIONS`, edited by `ImageConnectionsGroup` in the same group and save).
extension ConfigPage {
    static let images: ConfigPage = {
        typealias F = ConfigField
        let create = F.whenOn("ENABLE_IMAGE_GENERATION")
        let edit = F.whenOn("ENABLE_IMAGE_EDIT")
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/images/config", post: "/api/v1/images/config/update"), sections: [
            ConfigSection("Creating images", [
                F("ENABLE_IMAGE_GENERATION", title: "Image generation", detail: "Lets people and models create images in chats.", kind: .toggle),
                F("IMAGE_GENERATION_DEFAULT_MODEL", title: "Default model",
                  detail: "The image model used when a request doesn't name one: a connection's ID, a colon and the model's ID, or the model's ID alone. Empty uses the first image model a person may use.",
                  kind: .text(), empty: .string(""), when: create),
                F("ENABLE_IMAGE_PROMPT_GENERATION", title: "Write the image prompt",
                  detail: "The system model turns the chat into a prompt for the image model, instead of the message being used as it is.",
                  kind: .toggle, when: create),
            ]),
            ConfigSection("Editing images", [
                F("ENABLE_IMAGE_EDIT", title: "Image editing", detail: "Lets people and models change an image that is in the chat.", kind: .toggle),
                F("IMAGE_EDIT_DEFAULT_MODEL", title: "Default model",
                  detail: "The image model that edits when a request doesn't name one, written the same way. Empty uses the first one that can edit.",
                  kind: .text(), empty: .string(""), when: edit),
            ]),
        ])
    }()
}

/// The image services of the Images page, as a list to add to, edit and remove from. It works on the page's
/// own store, so the page's Save saves the list (the server takes it whole). A connection's keys Linda
/// doesn't show go back as they came.
struct ImageConnectionsGroup: View {
    let store: ServerConfigStore

    private static let path: ConfigPath = ["IMAGE_CONNECTIONS"]
    private var connections: [JSONValue] { store.value(Self.path)?.array ?? [] }

    var body: some View {
        SettingsGroup("Connections") {
            SettingRow("Image services", detail: "The servers that create and edit images. Their models are offered to people who may make images.") {
                Button("Add Connection") { add() }.buttonStyle(SettingButtonStyle())
            }
        }
        ForEach(Array(connections.enumerated()), id: \.offset) { index, connection in
            ImageConnectionEditor(connection: connection, number: index + 1,
                                  update: { replace(index, with: $0) }, remove: { remove(index) })
        }
    }

    private func add() {
        // An id of its own: the server refuses a list in which two connections share one.
        let new: [String: JSONValue] = [
            "id": .string(UUID().uuidString.lowercased()),
            "name": .string(""),
            "type": .string("openai"),
            "url": .string(""),
            "key": .string(""),
            "config": .object([:]),
        ]
        store.set(Self.path, .array(connections + [.object(new)]))
    }

    private func replace(_ index: Int, with connection: JSONValue) {
        var list = connections
        guard list.indices.contains(index) else { return }
        list[index] = connection
        store.set(Self.path, .array(list))
    }

    private func remove(_ index: Int) {
        var list = connections
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        store.set(Self.path, .array(list))
    }
}

/// One image service: its name, kind, address and key, then what its kind of service can be told. Everything
/// under the connection's `config` is also there as JSON, for the options without a row of their own.
private struct ImageConnectionEditor: View {
    let connection: JSONValue
    let number: Int
    let update: (JSONValue) -> Void
    let remove: () -> Void
    @State private var confirmRemove = false
    @State private var options = ""
    @State private var optionsInvalid = false

    /// The kinds the server knows; it refuses to save a connection of any other.
    private static let kinds: [ConfigField.Choice] = [
        .init("openai", "OpenAI"), .init("gemini", "Gemini"), .init("comfyui", "ComfyUI"), .init("automatic1111", "AUTOMATIC1111"),
    ]
    private static let methods: [ConfigField.Choice] = [
        .init("", "Default (Predict)"), .init("predict", "Predict (Imagen)"), .init("generateContent", "Generate content (Gemini)"),
    ]

    private var kind: String { connection["type"]?.string ?? "openai" }
    private var name: String { connection["name"]?.string ?? "" }
    private var config: JSONValue {
        if let config = connection["config"], config.object != nil { return config }
        return .object([:])
    }

    var body: some View {
        SettingsGroup {
            SettingRow(name.isEmpty ? "Connection \(number)" : name) {
                Button("Remove", role: .destructive) { confirmRemove = true }.buttonStyle(SettingButtonStyle())
            }
            .confirmationDialog("Remove \(name.isEmpty ? "this connection" : name)?", isPresented: $confirmRemove) {
                Button("Remove", role: .destructive) { remove() }
            } message: {
                Text("Its models are no longer offered once you save.")
            }
            ServerItemTextRow(title: "Name", text: text("name"))
            SettingRow("Kind") {
                Picker("Kind", selection: text("type")) {
                    if !Self.kinds.contains(where: { $0.value == kind }) { Text(kind.isEmpty ? "None" : kind).tag(kind) }
                    ForEach(Self.kinds, id: \.self) { Text($0.title).tag($0.value) }
                }
                .labelsHidden().fixedSize()
            }
            ServerItemTextRow(title: "URL", text: text("url"))
            ServerItemTextRow(title: kind == "automatic1111" ? "Login" : "API key",
                              detail: kind == "automatic1111" ? "The user name and password, as name:password." : nil,
                              secret: true, text: text("key"))
            if kind == "openai" {
                ServerItemTextRow(title: "API version", detail: "Only for Azure OpenAI.", text: option("api_version"))
            }
            if kind == "gemini" {
                SettingRow("Request method", detail: "Imagen models take Predict; Gemini's image models take Generate content.") {
                    Picker("Request method", selection: option("endpoint_method")) {
                        if let current = config["endpoint_method"]?.string, !Self.methods.contains(where: { $0.value == current }) {
                            Text(current).tag(current)
                        }
                        ForEach(Self.methods, id: \.self) { Text($0.title).tag($0.value) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            ServerItemTextRow(title: "Image size", detail: "Width and height of a new image, such as 512x512, or auto, unless a request gives its own.",
                              placeholder: "512x512", text: option("size"))
            ServerItemTextRow(title: "Edited image size", placeholder: "Same as the original", text: option("edit_size"))
            if kind == "comfyui" || kind == "automatic1111" {
                SettingRow("Steps", detail: "Sampling steps for a new image.") {
                    TextField("Default", text: steps)
                        .textFieldStyle(SoftTextFieldStyle()).multilineTextAlignment(.trailing).frame(width: 110)
                }
            }
            if kind == "comfyui" {
                ServerItemTextBlock(title: "Workflow", detail: "The ComfyUI workflow for new images, exported in API format.",
                                    monospaced: true, text: option("workflow"))
                ServerItemTextBlock(title: "Editing workflow", detail: "The ComfyUI workflow for changing an image.",
                                    monospaced: true, text: option("edit_workflow"))
            }
            ServerItemTextBlock(title: "Options",
                                detail: "Everything else this connection is told, as JSON: request parameters, workflow nodes and the like.",
                                monospaced: true, problem: optionsInvalid ? "This isn't a JSON object yet, so it won't be saved." : nil,
                                text: $options)
                .onAppear { options = ConfigFieldText.jsonText(config) }
                .onChange(of: options) { _, new in
                    guard let value = Self.object(new) else { optionsInvalid = true; return }
                    optionsInvalid = false
                    if value != config { update(connection.setting(["config"], to: value)) }
                }
                .onChange(of: config) { _, new in
                    // Changed by a row above, reverted, or saved and read back.
                    if Self.object(options) != new {
                        options = ConfigFieldText.jsonText(new)
                        optionsInvalid = false
                    }
                }
        }
    }

    /// The typed options as the object they are; nil while they don't read as one. Nothing typed is no options.
    private static func object(_ text: String) -> JSONValue? {
        guard let value = ConfigFieldText.json(text, empty: .object([:])), value.object != nil else { return nil }
        return value
    }

    /// One text of the connection itself.
    private func text(_ key: String) -> Binding<String> {
        Binding(get: { connection[key]?.string ?? "" },
                set: { update(connection.setting([key], to: .string($0))) })
    }

    /// One text among the connection's options. An emptied option that wasn't there isn't added.
    private func option(_ key: String) -> Binding<String> {
        Binding(get: { config[key]?.string ?? "" },
                set: { new in
                    if new.isEmpty, config[key]?.isNull ?? true { return }
                    update(connection.setting(["config"], to: config.setting([key], to: .string(new))))
                })
    }

    /// The steps as a whole number; emptied, the option is taken away and the service's own default applies.
    private var steps: Binding<String> {
        Binding(get: { config["steps"]?.int.map(String.init) ?? "" },
                set: { new in
                    var object = config.object ?? [:]
                    object["steps"] = Int(new.filter(\.isNumber)).map { .number(Double($0)) }
                    guard JSONValue.object(object) != config else { return }
                    update(connection.setting(["config"], to: .object(object)))
                })
    }
}
