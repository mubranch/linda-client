import SwiftUI


/// One settings group inside a pane, with its own Save: its plain settings, then `extra`, a page's own
/// groups working on the same store.
struct ServerConfigBody<Extra: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let page: ConfigPage
    @State private var store: ServerConfigStore
    private let extra: (ServerConfigStore) -> Extra

    init(page: ConfigPage, @ViewBuilder extra: @escaping (ServerConfigStore) -> Extra) {
        self.page = page
        self.extra = extra
        _store = State(initialValue: ServerConfigStore(endpoint: page.endpoint))
    }

    var body: some View {
        Group {
            ServerConfigStatus(store: store)
            if store.phase == .ready {
                ForEach(page.sections.filter { $0.when?(store.draft) ?? true }) { section in
                    let fields = section.fields.filter { $0.when?(store.draft) ?? true }
                    if !fields.isEmpty {
                        SettingsGroup(section.title) {
                            ForEach(fields) { ConfigFieldRow(field: $0, store: store) }
                        }
                    }
                }
                extra(store)
                if let note = page.note {
                    Text(note).font(look.captionFont).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                ServerConfigSaveBar(store: store)
            }
        }
        .task { if let api = app.api { await store.load(api: api) } }
    }
}

extension ServerConfigBody where Extra == EmptyView {
    init(page: ConfigPage) { self.init(page: page) { _ in EmptyView() } }
}

/// What a page says above its settings: loading, a failed load or save, or values changed by somebody else.
struct ServerConfigStatus: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let store: ServerConfigStore

    var body: some View {
        switch store.phase {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading from the server…").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Text(message).font(look.settingsFont).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { if let api = app.api { await store.load(api: api) } } }
                    .buttonStyle(SettingButtonStyle())
            }
        case .ready:
            if let error = store.error {
                SettingsNotice(text: error) { store.error = nil }
            }
            if !store.conflicts.isEmpty {
                SettingsNotice(text: "Somebody changed \(conflictNames) on the server while you were editing. Save again to replace it with yours, or Revert to take the server's.") {}
            }
        }
    }

    private var conflictNames: String {
        let names = store.conflicts.map { $0.last ?? "" }
        return names.count == 1 ? names[0] : "\(names.count) settings (\(names.prefix(3).joined(separator: ", ")))"
    }
}

struct ServerConfigSaveBar: View {
    @Environment(AppModel.self) private var app
    let store: ServerConfigStore
    /// Run after the server took a save, e.g. to read the app's own copy of what changed.
    var saved: () async -> Void = {}

    var body: some View {
        HStack {
            Spacer()
            if store.isDirty {
                Button("Revert") { store.revert() }.buttonStyle(SettingButtonStyle())
            }
            Button {
                Task {
                    guard let api = app.api, await store.save(api: api) else { return }
                    await saved()
                    // What the server allows may have changed with it.
                    await app.refresh(force: true)
                }
            } label: {
                if store.saving { ProgressView().controlSize(.small) } else { Text("Save") }
            }
            .buttonStyle(PrimaryPillStyle())
            .disabled(!store.isDirty || store.saving)
            .uiTestID("settings.server.save")
        }
        .padding(.top, 4)
    }
}

/// One setting's row.
struct ConfigFieldRow: View {
    @Environment(Look.self) private var look
    let field: ConfigField
    let store: ServerConfigStore

    private var value: JSONValue? { store.value(field.path) }

    var body: some View {
        switch field.kind {
        case .toggle:
            SettingRow(field.title, detail: field.detail) {
                Toggle(field.title, isOn: Binding(get: { value?.bool ?? false }, set: { store.set(field.path, .bool($0)) }))
                    .labelsHidden().toggleStyle(.switch)
                    .uiTestID("settings.server.field.\(field.id)")
            }
        case .text(let placeholder) where field.emptyKeeps:
            SettingRow(field.title, detail: field.detail) {
                ConfigTypedField(store: store, field: field, placeholder: placeholder, width: Self.fieldWidth,
                                 text: { ConfigFieldText.text($0) }, parse: kept { .string($0) })
            }
        case .text(let placeholder):
            SettingRow(field.title, detail: field.detail) {
                TextField(placeholder, text: stringBinding).textFieldStyle(SoftTextFieldStyle()).frame(width: Self.fieldWidth)
            }
        case .secret:
            SettingRow(field.title, detail: field.detail) {
                SecureField("", text: stringBinding).textFieldStyle(SoftTextFieldStyle()).frame(width: Self.fieldWidth)
                    .privacySensitive()
            }
        case .integer(let placeholder):
            SettingRow(field.title, detail: field.detail) {
                ConfigTypedField(store: store, field: field, placeholder: placeholder, width: 110,
                                 text: { ConfigFieldText.text($0) }, parse: kept { ConfigFieldText.integer($0, empty: field.empty) })
            }
        case .decimal(let placeholder):
            SettingRow(field.title, detail: field.detail) {
                ConfigTypedField(store: store, field: field, placeholder: placeholder, width: 110,
                                 text: { ConfigFieldText.text($0) }, parse: kept { ConfigFieldText.decimal($0, empty: field.empty) })
            }
        case .list(let placeholder):
            SettingRow(field.title, detail: field.detail) {
                ConfigTypedField(store: store, field: field, placeholder: placeholder, width: Self.fieldWidth,
                                 text: { ConfigFieldText.text($0, list: true) }, parse: kept { ConfigFieldText.list($0) })
            }
        case .choice(let choices):
            SettingRow(field.title, detail: field.detail) {
                Picker(field.title, selection: Binding(get: { value?.string ?? "" }, set: { store.set(field.path, .string($0)) })) {
                    // A value the server holds that Linda doesn't list stays choosable.
                    if let current = value?.string, !choices.contains(where: { $0.value == current }) {
                        Text(current.isEmpty ? "None" : current).tag(current)
                    }
                    ForEach(choices, id: \.self) { Text($0.title).tag($0.value) }
                }
                .labelsHidden().fixedSize()
            }
        case .model:
            SettingRow(field.title, detail: field.detail) {
                HStack(spacing: 6) {
                    // The picker has no "none" row, so a chosen model is given up with a button.
                    if value?.string?.isEmpty == false {
                        Button("Clear") { store.set(field.path, .string("")) }.buttonStyle(SettingButtonStyle())
                    }
                    ModelPicker(selection: Binding(get: { value?.string ?? "" }, set: { store.set(field.path, .string($0)) }), inForm: true)
                }
            }
        case .models(let emptyLabel):
            SettingRow(field.title, detail: field.detail) {
                ModelPicker(multiple: Binding(get: { value?.array?.compactMap(\.string) ?? [] },
                                              set: { store.set(field.path, .array($0.map { .string($0) })) }),
                            emptyLabel: emptyLabel)
            }
        case .multiline(let placeholder):
            ConfigTextBlock(field: field, store: store, placeholder: placeholder, monospaced: false,
                            text: { ConfigFieldText.text($0) },
                            parse: { $0.isEmpty && (value == nil || value == .null) ? value ?? .null : .string($0) })
        case .json:
            ConfigTextBlock(field: field, store: store, placeholder: "{ }", monospaced: true,
                            text: { ConfigFieldText.jsonText($0) }, parse: { ConfigFieldText.json($0, empty: field.empty) })
        }
    }

    static var fieldWidth: CGFloat { 260 }

    /// A field marked to keep its value when emptied saves what the server has, not an empty value.
    private func kept(_ parse: @escaping (String) -> JSONValue?) -> (String) -> JSONValue? {
        guard field.emptyKeeps else { return parse }
        let store = store, path = field.path, empty = field.empty
        return { $0.trimmingCharacters(in: .whitespaces).isEmpty ? store.base.value(at: path) ?? empty : parse($0) }
    }

    /// An emptied text that the server held as null goes back as null, so an untouched group stays as it was.
    private var stringBinding: Binding<String> {
        Binding(get: { ConfigFieldText.text(value) },
                set: { new in
                    if new.isEmpty, store.base.value(at: field.path)?.isNull ?? true {
                        store.set(field.path, store.base.value(at: field.path) ?? field.empty)
                    } else {
                        store.set(field.path, .string(new))
                    }
                })
    }
}

/// A field whose text isn't the value itself (a number, a list): what's typed stays as typed, and is saved
/// whenever it reads as a value. Text that doesn't read (letters in a number) is marked and saves nothing.
private struct ConfigTypedField: View {
    let store: ServerConfigStore
    let field: ConfigField
    let placeholder: String
    let width: CGFloat
    let text: (JSONValue?) -> String
    let parse: (String) -> JSONValue?
    @State private var typed = ""
    @State private var invalid = false

    var body: some View {
        TextField(placeholder, text: $typed)
            .textFieldStyle(SoftTextFieldStyle())
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .overlay { if invalid { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(.red) } }
            .onAppear { typed = text(store.value(field.path)) }
            .onChange(of: typed) { _, new in
                // The value's own text, as first shown or typed back, is no edit: a stored list that reads
                // differently once split and joined ("en, de") must not be rewritten just for being shown.
                if new == text(store.value(field.path)) { invalid = false; return }
                if let value = parse(new) {
                    invalid = false
                    if text(store.value(field.path)) != text(value) || new.isEmpty { store.set(field.path, value) }
                } else {
                    invalid = true
                }
            }
            .onChange(of: store.value(field.path)) { _, new in
                // Reverted, or saved and read back.
                if parse(typed) != new, text(new) != typed { typed = text(new); invalid = false }
            }
    }
}

/// A long text or JSON under its title, as wide as the page.
private struct ConfigTextBlock: View {
    @Environment(Look.self) private var look
    let field: ConfigField
    let store: ServerConfigStore
    let placeholder: String
    let monospaced: Bool
    let text: (JSONValue?) -> String
    let parse: (String) -> JSONValue?
    @State private var typed = ""
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(field.title).font(look.settingsFont).foregroundStyle(Palette.text)
            if let detail = field.detail {
                Text(detail).font(look.settingsFont).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: $typed)
                .font(monospaced ? .system(size: 12, design: .monospaced) : look.settingsFont)
                .scrollContentBackground(.hidden)
                .focusEffectDisabled()
                .frame(minHeight: 90, maxHeight: 220)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(invalid ? Color.red : Palette.composerBorder))
                .overlay(alignment: .topLeading) {
                    if typed.isEmpty {
                        Text(placeholder).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal, 11).padding(.vertical, 8).allowsHitTesting(false)
                    }
                }
            if invalid {
                Text("This isn't valid JSON yet, so it won't be saved.").font(look.captionFont).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 10)
        .onAppear { typed = text(store.value(field.path)) }
        .onChange(of: typed) { _, new in
            if new == text(store.value(field.path)) { invalid = false; return }
            if let value = parse(new) {
                invalid = false
                if text(store.value(field.path)) != text(value) { store.set(field.path, value) }
            } else {
                invalid = true
            }
        }
        .onChange(of: store.value(field.path)) { _, new in
            if parse(typed) != new, text(new) != typed { typed = text(new); invalid = false }
        }
    }
}
