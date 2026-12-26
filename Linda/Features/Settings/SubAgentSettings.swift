import SwiftUI

/// Open WebUI's built-in sub-agents (Admin › Settings › Sub-agents), for admins:
/// on/off, which models a lead may hand work to, limits and the sub-agent system prompt.
struct SubAgentSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    struct Form: Equatable {
        var enabled = false
        var modelIds: [String] = []
        var maxConcurrent = ""
        var maxAsync = ""
        var maxIterations = ""
        var maxOutput = ""
        var systemPrompt = ""
    }

    @State private var form = Form()
    @State private var saved: Form?
    @State private var saving = false
    @State private var error: String?

    private var dirty: Bool { saved != nil && saved != form }

    var body: some View {
        SettingsPage {
            if let error {
                Text(error).font(look.labelFont).foregroundStyle(.red)
            }
            SettingsGroup("Sub-agents") {
                SettingRow("Sub-agents",
                           detail: "Lets models hand focused work to a sub-agent that runs with the same tools, in its own chat, and reports back.") {
                    Toggle("Sub-agents", isOn: $form.enabled).labelsHidden().toggleStyle(.switch)
                }
                if form.enabled {
                    SettingRow("Models",
                               detail: "Models a lead may delegate to. It picks one by its description, or uses its own model. With none chosen, sub-agents always run on the chat's model.") {
                        modelMenu
                    }
                }
            }
            if form.enabled {
                SettingsGroup("Limits") {
                    limitRow("Running at once", detail: "Sub-agents a reply can wait on at the same time.", text: $form.maxConcurrent)
                    limitRow("In the background", detail: "Sub-agents that can keep working after the reply ends.", text: $form.maxAsync)
                    limitRow("Steps per sub-agent", detail: "Tool calls a sub-agent may make before it has to report.", text: $form.maxIterations)
                    limitRow("Report length", detail: "Characters of a report passed back to the lead.", text: $form.maxOutput)
                }
                SettingsGroup("System prompt") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $form.systemPrompt)
                            .font(look.settingsFont)
                            .scrollContentBackground(.hidden)
                            .focusEffectDisabled()
                            .frame(minHeight: 120)
                            .padding(.horizontal, 6).padding(.vertical, 8)
                            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.composerBorder))
                            .overlay(alignment: .topLeading) {
                                if form.systemPrompt.isEmpty {
                                    Text("Open WebUI's default: work only on the assigned task, then summarize what you did.")
                                        .font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                                        .padding(.horizontal, 11).padding(.vertical, 8).allowsHitTesting(false)
                                }
                            }
                        Text("Given to every sub-agent. Leave empty for the default.")
                            .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    }
                    .padding(.vertical, 12)
                }
            }
            HStack {
                Spacer()
                if dirty {
                    Button("Revert") { if let saved { form = saved } }.buttonStyle(SettingButtonStyle())
                }
                Button { Task { await save() } } label: {
                    if saving { ProgressView().controlSize(.small) } else { Text("Save") }
                }
                .buttonStyle(PrimaryPillStyle())
                .disabled(!dirty || saving)
            }
            .padding(.top, 4)
        }
        .task { await load() }
    }

    private var modelMenu: some View {
        ModelPicker(multiple: $form.modelIds, emptyLabel: "Chat's model only")
    }

    private func limitRow(_ title: String, detail: String, text: Binding<String>) -> some View {
        SettingRow(title, detail: detail) {
            TextField("No limit", text: text)
                .textFieldStyle(SoftTextFieldStyle())
                .multilineTextAlignment(.trailing)
                .frame(width: 110)
                .onChange(of: text.wrappedValue) { _, new in
                    let digits = new.filter(\.isNumber)
                    if digits != new { text.wrappedValue = digits }
                }
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        do {
            let config: JSONValue = try await api.get("/api/v1/configs/subagents")
            func number(_ key: String) -> String { config[key]?.double.map { String(Int($0)) } ?? "" }
            form = Form(enabled: config["ENABLE_SUBAGENTS"]?.bool ?? false,
                        modelIds: config["SUBAGENTS_MODEL_IDS"]?.array?.compactMap(\.string) ?? [],
                        maxConcurrent: number("SUBAGENTS_MAX_CONCURRENT"),
                        maxAsync: number("SUBAGENTS_MAX_ASYNC"),
                        maxIterations: number("SUBAGENTS_MAX_ITERATIONS"),
                        maxOutput: number("SUBAGENTS_MAX_OUTPUT"),
                        systemPrompt: config["SUBAGENTS_SYSTEM_PROMPT"]?.string ?? "")
            saved = form
            error = nil
        } catch {
            self.error = "Couldn't load sub-agent settings: \(error.localizedDescription)"
        }
    }

    private func save() async {
        guard let api = app.api else { return }
        saving = true
        defer { saving = false }
        func number(_ text: String) -> JSONValue { Int(text).map { .number(Double($0)) } ?? .null }
        let body: JSONValue = .object([
            "ENABLE_SUBAGENTS": .bool(form.enabled),
            "SUBAGENTS_MODEL_IDS": .array(form.modelIds.map { .string($0) }),
            "SUBAGENTS_MAX_CONCURRENT": number(form.maxConcurrent),
            "SUBAGENTS_MAX_ASYNC": number(form.maxAsync),
            "SUBAGENTS_MAX_ITERATIONS": number(form.maxIterations),
            "SUBAGENTS_MAX_OUTPUT": number(form.maxOutput),
            "SUBAGENTS_SYSTEM_PROMPT": .string(form.systemPrompt),
        ])
        do {
            let _: JSONValue = try await api.post("/api/v1/configs/subagents", body: body)
            saved = form
            error = nil
            await app.refresh(force: true)
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }
}
