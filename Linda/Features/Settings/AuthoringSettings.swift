import SwiftUI

/// Admin: Open WebUI's built-in tool, skill and model authoring, canvases and web artifacts, per model and for all models.
/// Everything shown is read back from the server after each change.
struct AuthoringSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var states: [AuthoringState] = []
    @State private var loaded = false
    @State private var working = false
    @State private var error: String?
    @State private var note: String?

    var body: some View {
        SettingsPage {
            if let error { Text(error).font(look.labelFont).foregroundStyle(.red) }
            SettingsGroup("All models") {
                Text("Open WebUI gives models built-in functions that write to the server or make canvases and web artifacts Linda can't open. Linda keeps them off for every model, including new ones, and turns one on only when you do here.")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.vertical, 10)
                ForEach(AuthoringKind.allCases) { kind in
                    SettingRow(kind.title, detail: kind.detail + " " + summary(kind)) {
                        Toggle(kind.title, isOn: Binding(get: { loaded && states.allSatisfy { $0.isOn(kind) } },
                                                         set: { on in Task { await setAll(kind, on: on) } }))
                            .labelsHidden().toggleStyle(.switch).disabled(!loaded || working)
                    }
                }
                SettingRow("Re-apply", detail: "Turn them all off on any model that doesn't have them set yet. Linda also does this on every launch.") {
                    Button { Task { await reapply() } } label: {
                        if working { ProgressView().controlSize(.small) } else { Text("Re-apply") }
                    }
                    .buttonStyle(SettingButtonStyle()).disabled(working)
                }
                if let note { Text(note).font(look.captionFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 8) }
            }
            SettingsGroup("Models") {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                }
                ForEach(states) { state in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(state.name).font(look.settingsFont).foregroundStyle(Palette.text).lineLimit(1)
                            Text(state.id).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                            Spacer()
                            if state.flags == nil {
                                Text("No saved settings: all on").font(look.captionFont).foregroundStyle(.orange)
                            } else if state.allOff {
                                Label("All off", systemImage: "checkmark.shield").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 18, alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(AuthoringKind.allCases) { kind in
                                HStack(spacing: 8) {
                                    Toggle(kind.title, isOn: Binding(get: { state.isOn(kind) },
                                                                     set: { on in Task { await set(kind, on: on, model: state.id) } }))
                                        .labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(working)
                                    Text(kind.title).font(look.captionFont)
                                        .foregroundStyle(state.isOn(kind) ? Palette.text : Palette.secondaryText)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 0.5) }
                }
            }
        }
        .task { await reload() }
    }

    private func summary(_ kind: AuthoringKind) -> String {
        guard loaded else { return "" }
        let on = states.filter { $0.isOn(kind) }.count
        return on == 0 ? "Off on all \(states.count) models." : "On for \(on) of \(states.count) models."
    }

    private func reload() async {
        guard let api = app.api else { return }
        do {
            states = try await Authoring.states(api: api, models: app.models)
            error = nil
        } catch { self.error = "Couldn't read the models: \(error.localizedDescription)" }
        loaded = true
    }

    private func set(_ kind: AuthoringKind, on: Bool, model id: String) async {
        guard let api = app.api, let model = app.models.first(where: { $0.id == id }) else { return }
        await change {
            let rows = try await rowsById(api)
            // A model with no row gets one with the other two off, so turning one on never turns the rest on.
            var values: [AuthoringKind: Bool] = [kind: on]
            if rows[id] == nil { for other in AuthoringKind.allCases where other != kind { values[other] = false } }
            _ = try await Authoring.set(values, model: model, rows: rows, onlyMissing: false, api: api)
        }
    }

    private func setAll(_ kind: AuthoringKind, on: Bool) async {
        guard let api = app.api else { return }
        await change {
            let rows = try await rowsById(api)
            for model in app.models {
                var values: [AuthoringKind: Bool] = [kind: on]
                if rows[model.id] == nil { for other in AuthoringKind.allCases where other != kind { values[other] = false } }
                _ = try await Authoring.set(values, model: model, rows: rows, onlyMissing: false, api: api)
            }
        }
    }

    private func reapply() async {
        guard let api = app.api else { return }
        await change {
            let changed = try await Authoring.enforceDefaults(api: api, models: app.models)
            note = changed == 0 ? "Every model already had all three set." : "Set the switches on \(changed) model\(changed == 1 ? "" : "s")."
        }
    }

    private func rowsById(_ api: APIClient) async throws -> [String: JSONValue] {
        Dictionary(try await api.modelRows().compactMap { row in row["id"]?.string.map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
    }

    private func change(_ action: () async throws -> Void) async {
        working = true
        do { try await action(); error = nil } catch { self.error = "Couldn't save: \(error.localizedDescription)" }
        await reload()
        working = false
    }
}
