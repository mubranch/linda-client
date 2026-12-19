import SwiftUI

/// Per-model settings: the context window the chat bar's ring measures against (kept in Linda) and, for
/// admins, the model's name and Image Generation capability (saved on the server).
struct ModelSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var filter = ""
    @State private var renaming: AIModel?
    @State private var newName = ""
    @State private var renameError: String?
    /// Image Generation switches saved but not yet read back from the server.
    @State private var imagesPending: [String: Bool] = [:]
    @State private var capabilityError: String?

    private var isAdmin: Bool { app.user?.role == "admin" }

    private var shown: [AIModel] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return app.models.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    var body: some View {
        SettingsPage {
            ParameterSettings()
            SettingsGroup("Models") {
                Text("The field is how many tokens each model can hold: the ring under the chat bar fills against it. Leave it empty to use what the server reports, or the token-usage plugin's figure." + (isAdmin ? " Rename changes the name everyone on the server sees, and Images turns Open WebUI's Image Generation capability on or off for everyone." : ""))
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.vertical, 10)
                TextField("Filter models", text: $filter).textFieldStyle(SoftTextFieldStyle())
                    .padding(.bottom, 6)
                ForEach(shown) { model in
                    SettingRow(model.name, detail: detail(model)) {
                        HStack(spacing: 8) {
                            if isAdmin {
                                ImagesToggle(isOn: Binding(
                                    get: { imagesPending[model.id] ?? model.imageGeneration },
                                    set: { on in Task { await setImages(model, on: on) } }))
                                Button("Rename") { newName = model.name; renaming = model }
                                    .buttonStyle(SettingButtonStyle())
                            }
                            ContextField(modelId: model.id, placeholder: model.contextWindow.map(Self.short) ?? "Auto")
                        }
                    }
                }
            }
        }
        .alert("Rename Model", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let model = renaming { Task { await rename(model) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone on the server sees the new name. The model's id doesn't change.")
        }
        .alert("Couldn't rename the model", isPresented: Binding(get: { renameError != nil }, set: { if !$0 { renameError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameError ?? "")
        }
        .alert("Couldn't change image generation", isPresented: Binding(get: { capabilityError != nil }, set: { if !$0 { capabilityError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(capabilityError ?? "")
        }
    }

    private func setImages(_ model: AIModel, on: Bool) async {
        guard let api = app.api else { return }
        imagesPending[model.id] = on
        do {
            try await Authoring.setCapability("image_generation", on: on, model: model, api: api)
            await app.refresh()
        } catch {
            capabilityError = error.localizedDescription
        }
        imagesPending[model.id] = nil
    }

    private func rename(_ model: AIModel) async {
        guard let api = app.api else { return }
        do {
            try await Authoring.rename(model, to: newName, api: api)
            await app.refresh()
        } catch {
            renameError = error.localizedDescription
        }
    }

    private func detail(_ model: AIModel) -> String {
        if let reported = model.contextWindow { return "Server reports \(Self.short(reported)) tokens" }
        return "The server doesn't report a size"
    }

    static func short(_ n: Int) -> String {
        if n >= 1_000_000, n % 1_000_000 == 0 { return "\(n / 1_000_000)M" }
        if n >= 1_000, n % 1_000 == 0 { return "\(n / 1_000)k" }
        if n >= 1_024, n % 1_024 == 0 { return "\(n / 1_024)Ki" }
        return "\(n)"
    }

    /// Reads "128k", "1M", "131072" or "128Ki" (1,024s).
    static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "_", with: "")
        guard !t.isEmpty else { return nil }
        let units: [(String, Double)] = [("ki", 1_024), ("mi", 1_048_576), ("k", 1_000), ("m", 1_000_000)]
        for (suffix, factor) in units where t.hasSuffix(suffix) {
            guard let d = Double(t.dropLast(suffix.count)) else { return nil }
            return Int(exactly: (d * factor).rounded())
        }
        return Int(t)
    }
}

/// The model's Image Generation capability: whether Open WebUI offers image generation in its chats.
private struct ImagesToggle: View {
    @Environment(Look.self) private var look
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 6) {
            Toggle("Images", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            Text("Images").font(look.captionFont).foregroundStyle(isOn ? Palette.text : Palette.secondaryText)
        }
        .help("Image Generation: lets chats with this model generate images (Open WebUI › Capabilities)")
    }
}

/// One model's window, saved when the field loses focus or on Return.
private struct ContextField: View {
    @Environment(AppModel.self) private var app
    let modelId: String
    let placeholder: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(SoftTextFieldStyle())
            .multilineTextAlignment(.trailing)
            .frame(width: 110)
            .focused($focused)
            .onAppear { text = app.contextWindows[modelId].map(ModelSettings.short) ?? "" }
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        if let value = ModelSettings.parse(text), value > 0 {
            app.contextWindows[modelId] = value
            text = ModelSettings.short(value)
        } else {
            app.contextWindows[modelId] = nil
            text = ""
        }
    }
}

/// Open WebUI's Advanced Parameters for every model: empty fields leave the model's own defaults.
struct ParameterSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private struct Param {
        let key: String
        let title: String
        let detail: String
        var integer = false
    }

    private static let params: [Param] = [
        Param(key: "temperature", title: "Temperature", detail: "Higher is more varied, lower is more focused. Often 0 to 1."),
        Param(key: "max_tokens", title: "Max tokens", detail: "The longest a reply can be, in tokens.", integer: true),
        Param(key: "top_p", title: "Top P", detail: "Samples from the most likely words that add up to this share. 0 to 1."),
        Param(key: "top_k", title: "Top K", detail: "Samples from this many of the most likely words.", integer: true),
        Param(key: "min_p", title: "Min P", detail: "Skips words less likely than this share of the likeliest one."),
        Param(key: "frequency_penalty", title: "Frequency penalty", detail: "Discourages repeating the same words."),
        Param(key: "presence_penalty", title: "Presence penalty", detail: "Encourages new topics."),
        Param(key: "seed", title: "Seed", detail: "The same seed gives the same reply to the same prompt.", integer: true),
    ]

    var body: some View {
        let prefs = app.userSettings
        SettingsGroup("Parameters") {
            Text("Used with every model, and shared with Open WebUI on the web. Leave a field empty for the model's default.")
                .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                .padding(.vertical, 10)
            ForEach(Self.params, id: \.key) { param in
                SettingRow(param.title, tag: "Server", detail: param.detail) {
                    ParamField(text: Self.text(prefs.params[param.key])) { text in
                        // Text that isn't a number keeps the saved value (and stays in the field).
                        guard let value = Self.value(text, integer: param.integer) else { return }
                        prefs.setParam(param.key, value.isNull ? nil : value)
                    }
                }
            }
            SettingRow("Stop sequences", tag: "Server", detail: "Text that ends a reply when the model writes it. Separate several with commas.") {
                ParamField(text: (prefs.params["stop"]?.array ?? []).compactMap(\.string).joined(separator: ","), width: 180) { text in
                    let parts = text.split(separator: ",").map { String($0) }.filter { !$0.isEmpty }
                    prefs.setParam("stop", parts.isEmpty ? nil : .array(parts.map { .string($0) }))
                }
            }
            SettingRow("Function calling", tag: "Server", detail: "Native uses the model's own tool calling. Legacy prompts for tools and works with more models.") {
                Picker("Function calling", selection: Binding(
                    get: { prefs.params["function_calling"]?.string ?? "" },
                    set: { prefs.setParam("function_calling", $0.isEmpty ? nil : .string($0)) }
                )) {
                    Text("Default").tag("")
                    Text("Native").tag("native")
                    Text("Legacy").tag("legacy")
                }
                .labelsHidden().fixedSize()
            }
        }
    }

    static func text(_ value: JSONValue?) -> String {
        guard let value, !value.isNull else { return "" }
        return value.string ?? ""
    }

    /// `.null` for an empty field (use the model's default), nil for text that isn't a
    /// finite number, otherwise the number. A decimal comma ("0,7") is accepted.
    static func value(_ text: String, integer: Bool) -> JSONValue? {
        var t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return .null }
        // A whole number's commas and spaces group thousands ("4,096"); elsewhere a comma is a decimal point.
        if integer { t = t.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "") }
        guard let d = Double(t.replacingOccurrences(of: ",", with: ".")), d.isFinite else { return nil }
        return .number(integer ? d.rounded() : d)
    }
}

/// A short field that saves when it loses focus or on Return.
private struct ParamField: View {
    let text: String
    var width: CGFloat = 110
    let commit: (String) -> Void
    @State private var value = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Default", text: $value)
            .textFieldStyle(SoftTextFieldStyle())
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .focused($focused)
            .onAppear { value = text }
            .onChange(of: text) { _, new in if !focused { value = new } }
            .onSubmit { commit(value) }
            .onChange(of: focused) { _, isFocused in if !isFocused, value != text { commit(value) } }
    }
}
