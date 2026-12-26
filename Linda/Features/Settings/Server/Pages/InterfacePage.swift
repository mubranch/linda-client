import SwiftUI

/// Admin › Settings › Interface: the system model that writes titles, tags, follow-ups and search queries,
/// each of those tasks' own model, switch and prompt. A prompt shows only while its task is on; an empty
/// prompt is Open WebUI's default.
extension ConfigPage {
    static let systemModel: ConfigPage = {
        typealias F = ConfigField
        let titles = F.whenOn("ENABLE_TITLE_GENERATION")
        let followUps = F.whenOn("ENABLE_FOLLOW_UP_GENERATION")
        let tags = F.whenOn("ENABLE_TAGS_GENERATION")
        let autocomplete = F.whenOn("ENABLE_AUTOCOMPLETE_GENERATION")
        let voice = F.whenOn("ENABLE_VOICE_MODE_PROMPT")
        let queries: (JSONValue) -> Bool = {
            F.whenOn("ENABLE_SEARCH_QUERY_GENERATION")($0) || F.whenOn("ENABLE_RETRIEVAL_QUERY_GENERATION")($0)
        }
        let standard = "Open WebUI's default"
        return ConfigPage(endpoint: ServerConfigEndpoint(get: "/api/v1/system_model/config", post: "/api/v1/system_model/config/update"), sections: [
            ConfigSection("System model", [
                F("SYSTEM_MODEL", title: "System model",
                  detail: "Writes titles, tags, follow-ups and search queries for chats whose model comes from a connection set to run locally, as Ollama's are unless changed. With none chosen, the chat's own model does.",
                  kind: .model, empty: .string("")),
                F("SYSTEM_MODEL_EXTERNAL", title: "System model for external models",
                  detail: "Does the same for chats with any other model.", kind: .model, empty: .string("")),
                F("SYSTEM_MODEL_PARAMS", title: "Model options",
                  detail: "JSON parameters sent with every request to the system model, such as temperature or max_tokens.", kind: .json),
            ]),
            ConfigSection("Chat titles", [
                F("ENABLE_TITLE_GENERATION", title: "Chat titles", detail: "Names new chats from their first messages.", kind: .toggle),
                F("TITLE_GENERATION_MODEL", title: "Model", detail: "Used instead of the system model.", kind: .model, empty: .string(""),
                  when: titles),
                F("TITLE_GENERATION_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), empty: .string(""), when: titles),
            ]),
            ConfigSection("Follow-ups", [
                F("ENABLE_FOLLOW_UP_GENERATION", title: "Follow-ups", detail: "Suggests what to ask next under a reply.", kind: .toggle),
                F("FOLLOW_UP_GENERATION_MODEL", title: "Model", detail: "Used instead of the system model.", kind: .model, empty: .string(""),
                  when: followUps),
                F("FOLLOW_UP_GENERATION_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), empty: .string(""),
                  when: followUps),
            ]),
            ConfigSection("Tags", [
                F("ENABLE_TAGS_GENERATION", title: "Tags", detail: "Tags new chats by topic.", kind: .toggle),
                F("TAGS_GENERATION_MODEL", title: "Model", detail: "Used instead of the system model.", kind: .model, empty: .string(""),
                  when: tags),
                F("TAGS_GENERATION_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), empty: .string(""), when: tags),
            ]),
            ConfigSection("Search queries", [
                F("ENABLE_SEARCH_QUERY_GENERATION", title: "Web search queries",
                  detail: "Writes the searches for a message instead of searching for the message itself.", kind: .toggle),
                F("ENABLE_RETRIEVAL_QUERY_GENERATION", title: "Knowledge queries",
                  detail: "Writes the queries that look through attached files and knowledge.", kind: .toggle),
                F("QUERY_GENERATION_MODEL", title: "Model", detail: "Used instead of the system model.", kind: .model, empty: .string(""),
                  when: queries),
                F("QUERY_GENERATION_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), empty: .string(""),
                  when: queries),
            ]),
            ConfigSection("Autocomplete", [
                F("ENABLE_AUTOCOMPLETE_GENERATION", title: "Autocomplete", detail: "Suggests the rest of a message while it is typed.",
                  kind: .toggle),
                F("AUTOCOMPLETE_GENERATION_MODEL", title: "Model", detail: "Used instead of the system model.", kind: .model,
                  empty: .string(""), when: autocomplete),
                F("AUTOCOMPLETE_GENERATION_INPUT_MAX_LENGTH", title: "Longest message",
                  detail: "Characters. A longer message gets no suggestion; -1 is no limit.", kind: .integer(placeholder: "Default"),
                  when: autocomplete),
                F("AUTOCOMPLETE_GENERATION_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), empty: .string(""),
                  when: autocomplete),
            ]),
            ConfigSection("Images", [
                F("IMAGE_PROMPT_GENERATION_PROMPT_TEMPLATE", title: "Image prompt",
                  detail: "How the system model turns a chat into a prompt for the image model.",
                  kind: .multiline(placeholder: standard), empty: .string("")),
            ]),
            ConfigSection("Tools", [
                F("TOOLS_FUNCTION_CALLING_PROMPT_TEMPLATE", title: "Tool calling prompt",
                  detail: "How a model without native tool calling is asked which tool to use.",
                  kind: .multiline(placeholder: standard), empty: .string("")),
            ]),
            ConfigSection("Voice mode", [
                F("ENABLE_VOICE_MODE_PROMPT", title: "Voice mode prompt",
                  detail: "Gives the model extra instructions while its replies are read aloud in a voice chat.", kind: .toggle),
                F("VOICE_MODE_PROMPT_TEMPLATE", title: "Prompt", kind: .multiline(placeholder: standard), when: voice),
            ]),
        ])
    }()
}

// MARK: - Rows for a list's item

/// A line of text of one item in a server list (a banner, a suggestion, a connection). A secret is masked.
struct ServerItemTextRow: View {
    let title: String
    var detail: String? = nil
    var placeholder = ""
    var secret = false
    @Binding var text: String

    var body: some View {
        SettingRow(title, detail: detail) {
            Group {
                if secret {
                    SecureField(placeholder, text: $text).privacySensitive()
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(SoftTextFieldStyle())
            .autocorrectionDisabled()
            .frame(width: ConfigFieldRow.fieldWidth)
        }
    }
}

/// A long text of one item in a server list, under its title and as wide as the page.
struct ServerItemTextBlock: View {
    @Environment(Look.self) private var look
    let title: String
    var detail: String? = nil
    var monospaced = false
    /// What the text isn't yet, when it can't be saved as typed.
    var problem: String? = nil
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(look.settingsFont).foregroundStyle(Palette.text)
            if let detail {
                Text(detail).font(look.settingsFont).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: $text)
                .font(monospaced ? .system(size: 12, design: .monospaced) : look.settingsFont)
                .scrollContentBackground(.hidden)
                .focusEffectDisabled()
                .autocorrectionDisabled(monospaced)
                .frame(minHeight: 64, maxHeight: 200)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(problem == nil ? Palette.composerBorder : Color.red))
            if let problem {
                Text(problem).font(look.captionFont).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 10)
    }
}

/// Revert and Save under a list that is saved on its own.
struct ServerListSaveBar: View {
    let title: String
    let dirty: Bool
    let saving: Bool
    let revert: () -> Void
    let save: () -> Void

    var body: some View {
        HStack {
            Spacer()
            if dirty {
                Button("Revert", action: revert).buttonStyle(SettingButtonStyle())
            }
            Button(action: save) {
                if saving { ProgressView().controlSize(.small) } else { Text(title) }
            }
            .buttonStyle(PrimaryPillStyle())
            .disabled(!dirty || saving)
        }
        .padding(.top, 4)
    }
}

// MARK: - Banners

/// The notices shown to everyone above their chats. The server keeps them as one list and takes it whole, so
/// this group loads the list, edits a copy and saves it with its own button. A banner's keys Linda doesn't
/// show (its id, its translations, when it was made) go back as they came.
struct ServerBannersGroup: View {
    @Environment(AppModel.self) private var app
    @State private var banners: [JSONValue] = []
    /// The list as the server last gave it; nil until it has loaded.
    @State private var saved: [JSONValue]?
    @State private var saving = false
    @State private var error: String?

    private static let path = "/api/v1/configs/banners"

    var body: some View {
        if let error {
            SettingsNotice(text: error) { self.error = nil }
        }
        SettingsGroup("Banners") {
            SettingRow("Notices for everyone", detail: "Shown above their chats in the web app.") {
                Button("Add Banner") { add() }.buttonStyle(SettingButtonStyle()).disabled(saved == nil)
            }
        }
        .task { await load() }
        ForEach(Array(banners.enumerated()), id: \.offset) { index, banner in
            SettingsGroup {
                SettingRow("Banner \(index + 1)") {
                    Button("Remove", role: .destructive) { remove(index) }.buttonStyle(SettingButtonStyle())
                }
                // The server keeps a banner's kind as any text and lists no kinds: the web app alone knows which
                // words it draws. So the kind is typed as it is stored, not picked from a list Linda made up.
                ServerItemTextRow(title: "Kind", detail: "The word the web app picks the banner's color by, as the server stores it.",
                                  text: text(index, "type"))
                ServerItemTextRow(title: "Title", placeholder: "None", text: text(index, "title"))
                ServerItemTextBlock(title: "Text", text: text(index, "content"))
                SettingRow("Can be closed", detail: "People can dismiss it; it stays away for them.") {
                    Toggle("Can be closed", isOn: Binding(get: { banners.indices.contains(index) && banners[index]["dismissible"]?.bool == true },
                                                          set: { set(index, "dismissible", .bool($0)) }))
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        }
        if let saved {
            ServerListSaveBar(title: "Save Banners", dirty: saved != banners, saving: saving,
                              revert: { banners = saved; error = nil }, save: { Task { await save() } })
        }
    }

    private func set(_ index: Int, _ key: String, _ value: JSONValue) {
        guard banners.indices.contains(index) else { return }
        banners[index] = banners[index].setting([key], to: value)
    }

    /// One text of a banner. An emptied text the server held as null (a banner without a title) stays null.
    private func text(_ index: Int, _ key: String) -> Binding<String> {
        Binding(get: { banners.indices.contains(index) ? banners[index][key]?.string ?? "" : "" },
                set: { new in
                    guard banners.indices.contains(index) else { return }
                    if new.isEmpty, banners[index][key]?.isNull ?? true { return }
                    set(index, key, .string(new))
                })
    }

    private func add() {
        let new: [String: JSONValue] = [
            "id": .string(UUID().uuidString.lowercased()),
            // A new banner starts as the kind of the one before it; the server names no kind to start from.
            "type": .string(banners.last?["type"]?.string ?? ""),
            "title": .string(""),
            "content": .string(""),
            "dismissible": .bool(true),
            "timestamp": .number(Date().timeIntervalSince1970.rounded(.down)),
        ]
        banners.append(.object(new))
    }

    private func remove(_ index: Int) {
        guard banners.indices.contains(index) else { return }
        banners.remove(at: index)
    }

    private func load() async {
        guard let api = app.api, saved == nil else { return }
        do {
            let answer: JSONValue = try await api.get(Self.path)
            let list = answer.array ?? []
            banners = list
            saved = list
            error = nil
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func save() async {
        guard let api = app.api, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            // The list is saved whole, so one another admin changed since this page loaded is shown first
            // and nothing is sent: saving over it would drop their banner.
            let theirs: JSONValue = try await api.get(Self.path)
            if let saved, (theirs.array ?? []) != saved {
                banners = theirs.array ?? []
                self.saved = banners
                error = "Somebody changed the banners meanwhile, so nothing was saved. The list shows theirs now; make your change again."
                return
            }
            let answer: JSONValue = try await api.post(Self.path, body: .object(["banners": .array(banners)]))
            // The server's own reading of what was saved.
            let list = answer.array ?? banners
            banners = list
            saved = list
            error = nil
            await app.refresh(force: true)
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}

// MARK: - Prompt suggestions

/// The starting points offered on a new chat's page. The server gives them to every signed-in admin and user
/// in its app settings (GET /api/config, `default_prompt_suggestions` and `default_prompt_suggestions_i18n`,
/// the stored values as they are) and takes the whole list back at its own address, with the suggestions'
/// translations, which Linda doesn't edit and sends back as they came. The server keeps only a suggestion's
/// title and content: any other key of one is dropped by a save.
struct ServerSuggestionsGroup: View {
    @Environment(AppModel.self) private var app
    @State private var suggestions: [JSONValue] = []
    @State private var saved: [JSONValue]?
    /// The server had no list of its own (the web app then shows its built-in suggestions).
    @State private var hadNone = true
    @State private var translations: JSONValue = .null
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        if let error {
            SettingsNotice(text: error) { self.error = nil }
        }
        SettingsGroup("Prompt suggestions") {
            SettingRow("Starting points",
                       detail: "Offered on a new chat's page. With none, the web app shows its own.") {
                Button("Add Suggestion") {
                    suggestions.append(.object(["title": .array([.string(""), .string("")]), "content": .string("")]))
                }
                    .buttonStyle(SettingButtonStyle()).disabled(saved == nil)
            }
        }
        .task { await load() }
        ForEach(Array(suggestions.enumerated()), id: \.offset) { index, _ in
            SettingsGroup {
                SettingRow("Suggestion \(index + 1)") {
                    Button("Remove", role: .destructive) {
                        if suggestions.indices.contains(index) { suggestions.remove(at: index) }
                    }
                    .buttonStyle(SettingButtonStyle())
                }
                ServerItemTextRow(title: "Title", placeholder: "Help me study", text: title(index, 0))
                ServerItemTextRow(title: "Subtitle", placeholder: "vocabulary for an exam", text: title(index, 1))
                ServerItemTextBlock(title: "Prompt", detail: "What is put in the message field when the suggestion is chosen.",
                                    text: Binding(get: { suggestions.indices.contains(index) ? suggestions[index]["content"]?.string ?? "" : "" },
                                                  set: { new in
                                                      guard suggestions.indices.contains(index) else { return }
                                                      suggestions[index] = suggestions[index].setting(["content"], to: .string(new))
                                                  }))
            }
        }
        if let saved {
            ServerListSaveBar(title: "Save Suggestions", dirty: saved != suggestions, saving: saving,
                              revert: { suggestions = saved; error = nil }, save: { Task { await save() } })
        }
    }

    /// One line of a suggestion's title: the server keeps the title and the subtitle as a list of two texts.
    private func title(_ index: Int, _ line: Int) -> Binding<String> {
        Binding(get: { suggestions.indices.contains(index) ? suggestions[index]["title"]?[line]?.string ?? "" : "" },
                set: { new in
                    guard suggestions.indices.contains(index) else { return }
                    var lines = Self.lines(suggestions[index])
                    lines[line] = .string(new)
                    suggestions[index] = suggestions[index].setting(["title"], to: .array(lines))
                })
    }

    /// A suggestion's title as the server takes it: texts, at least two of them.
    private static func lines(_ suggestion: JSONValue) -> [JSONValue] {
        var lines: [JSONValue]
        if let list = suggestion["title"]?.array {
            lines = list.map { .string($0.string ?? "") }
        } else {
            lines = [.string(suggestion["title"]?.string ?? "")]
        }
        while lines.count < 2 { lines.append(.string("")) }
        return lines
    }

    private func take(_ list: JSONValue?, _ i18n: JSONValue?) {
        hadNone = list?.array == nil
        suggestions = list?.array ?? []
        saved = suggestions
        translations = i18n ?? .null
        error = nil
    }

    private func load() async {
        guard let api = app.api, saved == nil else { return }
        do {
            let config: JSONValue = try await api.get("/api/config")
            take(config["default_prompt_suggestions"], config["default_prompt_suggestions_i18n"])
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func save() async {
        guard let api = app.api, !saving else { return }
        saving = true
        defer { saving = false }
        let list = suggestions.map { item in
            item.setting(["title"], to: .array(Self.lines(item))).setting(["content"], to: .string(item["content"]?.string ?? ""))
        }
        // An emptied list that was never the server's own goes back as none, so the web app's suggestions stay.
        let body: JSONValue = .object(["suggestions": list.isEmpty && hadNone ? .null : .array(list), "i18n": translations])
        do {
            let answer: JSONValue = try await api.post("/api/v1/configs/suggestions", body: body)
            take(answer["suggestions"], answer["i18n"])
            await app.refresh(force: true)
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}

/// Admin › Settings › Interface: Open WebUI's Tool Permissions, which let each person choose in a chat whether
/// tool calls run at once or wait for them. The group holds other chat settings too (context compaction, tool
/// search); they go back as the server gave them, and the ones the server keeps when they are left out
/// (keys, prompts and engines of the reviews and of tool search) are left out.
extension ConfigPage {
    static let toolPermissions: ConfigPage = {
        typealias F = ConfigField
        let on = F.whenOn("ENABLE_TOOL_PERMISSIONS")
        return ConfigPage(endpoint: ServerConfigEndpoint(
            get: "/api/v1/chats/config", post: "/api/v1/chats/config",
            answerOnly: ["status", "DEFAULT_TOOL_PERMISSIONS_AUTO_PROMPT", "DEFAULT_TOOL_SEARCH_DECISIONS_PROMPT", "TOOL_SEARCH_EMBEDDING_MODEL"],
            onlyIfEdited: ["TOOL_PERMISSIONS_AUTO_ENGINE", "TOOL_PERMISSIONS_AUTO_PROMPT", "TOOL_PERMISSIONS_AUTO_DECISIONS_API_BASE_URL",
                           "TOOL_PERMISSIONS_AUTO_DECISIONS_API_KEY", "TOOL_PERMISSIONS_AUTO_DECISIONS_MODEL",
                           "TOOL_PERMISSIONS_AUTO_DECISIONS_THRESHOLD", "TOOL_SEARCH_DECISIONS_API_BASE_URL",
                           "TOOL_SEARCH_DECISIONS_API_KEY", "TOOL_SEARCH_DECISIONS_MODEL", "TOOL_SEARCH_DECISIONS_THRESHOLD",
                           "TOOL_SEARCH_DECISIONS_PROMPT", "TOOL_SEARCH_STRUCTURED_OUTPUTS_MODEL"]), sections: [
            ConfigSection("Tool permissions", [
                F("ENABLE_TOOL_PERMISSIONS", title: "Tool permissions",
                  detail: "Each chat gets a choice of how tools run: Full access, or Ask for approval, which holds every tool call until the person allows or denies it. Off, tools always run without asking.",
                  kind: .toggle),
                F("ENABLE_TOOL_PERMISSIONS_AUTO", title: "Auto",
                  detail: "Adds a third choice, Auto: the model marks which of its calls need approval, and only those wait. It becomes the choice of anyone who hasn't picked one.",
                  kind: .toggle, when: on),
            ]),
        ])
    }()
}
