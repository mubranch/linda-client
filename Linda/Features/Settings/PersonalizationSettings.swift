import SwiftUI

/// Your own instructions for every chat (Open WebUI's System Prompt) and what models remember about you (Memory).
struct PersonalizationSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var instructions = ""
    @State private var memories: [Memory] = []
    @State private var loadingMemories = true
    @State private var newMemory = ""
    @State private var editing: Memory?
    @State private var editText = ""
    @State private var confirmClear = false
    @State private var memoryError: String?

    private var memoryAvailable: Bool { app.config?.feature("enable_memories") == true && app.allows("features.memories") }

    var body: some View {
        SettingsPage {
            if app.allows("chat.system_prompt") {
            SettingsGroup("Instructions") {
                VStack(alignment: .leading, spacing: 8) {
                    PlainEditor(text: $instructions, placeholder: "For example: I'm a developer on macOS. Keep answers short and show code in Swift.")
                        .onChange(of: instructions) { _, new in
                            if new != app.userSettings.systemPrompt { app.userSettings.systemPrompt = new }
                        }
                        // The saved prompt arriving after the pane opened (settings still loading, or changed on
                        // the web) replaces what the box shows, so the next keystroke doesn't save over it.
                        .onChange(of: app.userSettings.systemPrompt) { _, saved in
                            if saved != instructions { instructions = saved }
                        }
                    Text("Sent ahead of every chat, with the model's own instructions. Shared with Open WebUI on the web.")
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
                .padding(.vertical, 12)
            }
            }
            if memoryAvailable {
                SettingsGroup("Memory") {
                    SettingRow("Use memory", tag: "Server", detail: "Let models recall what you've asked them to remember, and add to it.") {
                        Toggle("Use memory", isOn: Binding(get: { app.memoryEnabled }, set: { app.userSettings.setMemory($0) }))
                            .labelsHidden().toggleStyle(.switch)
                    }
                    SettingRow("Add a memory") {
                        HStack(spacing: 6) {
                            TextField("Something to remember", text: $newMemory)
                                .textFieldStyle(.roundedBorder).frame(width: 260).labelsHidden()
                                .onSubmit { Task { await add() } }
                            Button("Add") { Task { await add() } }
                                .buttonStyle(SettingButtonStyle())
                                .disabled(newMemory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    if let memoryError {
                        Text(memoryError).font(look.captionFont).foregroundStyle(.red).padding(.vertical, 8)
                    }
                    if loadingMemories {
                        ProgressView().controlSize(.small).padding(.vertical, 12)
                    } else if memories.isEmpty {
                        SettingRow("No memories yet", detail: "Memories you or your models add appear here.") { EmptyView() }
                    }
                    ForEach(memories) { memory in
                        SettingRow(memory.content, detail: Date(serverTime: memory.updatedAt).relativeDescription.capitalizedFirst) {
                            HStack(spacing: 6) {
                                Button("Edit") { editText = memory.content; editing = memory }
                                Button("Delete", role: .destructive) { Task { await delete(memory) } }
                            }
                            .buttonStyle(SettingButtonStyle())
                        }
                    }
                    if memories.count > 1 {
                        SettingRow("Clear memory", detail: "Delete every memory. This can't be undone.") {
                            Button("Clear All", role: .destructive) { confirmClear = true }.buttonStyle(SettingButtonStyle())
                        }
                    }
                }
            }
        }
        .task {
            instructions = app.userSettings.systemPrompt
            if memoryAvailable { await load() }
        }
        .confirmationDialog("Delete every memory?", isPresented: $confirmClear) {
            Button("Delete All Memories", role: .destructive) { Task { await clear() } }
        } message: {
            Text("Models will no longer recall any of them. This can't be undone.")
        }
        .sheet(item: $editing) { memory in
            SheetContainer("Edit Memory", width: .small, compact: true,
                           primary: SheetAction(title: "Save", isEnabled: !editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                               Task { await update(memory) }
                           },
                           onCancel: { editing = nil }, id: "memory.edit") {
                SheetSection {
                    SheetTextArea(label: "Memory", text: $editText, lines: 4...12)
                }
            }
        }
    }

    private func load() async {
        defer { loadingMemories = false }
        do {
            memories = try await app.api?.memories().sorted { $0.updatedAt > $1.updatedAt } ?? []
            memoryError = nil
        } catch {
            memoryError = error.localizedDescription
        }
    }

    private func run(_ work: () async throws -> Void) async {
        do { try await work(); await load() } catch { memoryError = error.localizedDescription }
    }

    private func add() async {
        let text = newMemory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let api = app.api else { return }
        newMemory = ""
        await run { try await api.addMemory(text) }
    }

    private func update(_ memory: Memory) async {
        guard let api = app.api else { return }
        let text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = nil
        await run { try await api.updateMemory(memory.id, content: text) }
    }

    private func delete(_ memory: Memory) async {
        guard let api = app.api else { return }
        await run { try await api.deleteMemory(memory.id) }
    }

    private func clear() async {
        guard let api = app.api else { return }
        await run { try await api.deleteAllMemories() }
    }
}

/// A bordered multi-line text box with a placeholder, as the settings panes use for longer text.
struct PlainEditor: View {
    @Environment(Look.self) private var look
    @Binding var text: String
    let placeholder: String
    var minHeight: CGFloat = 120

    var body: some View {
        TextEditor(text: $text)
            .font(look.settingsFont)
            .scrollContentBackground(.hidden)
            .focusEffectDisabled()
            .frame(minHeight: minHeight)
            .padding(.horizontal, 6).padding(.vertical, 8)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.composerBorder))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 11).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
    }
}

extension String {
    /// "2 hours ago" → "2 hours ago"; "just now" → "Just now".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
