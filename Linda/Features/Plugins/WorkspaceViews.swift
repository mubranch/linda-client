import SwiftUI
import UniformTypeIdentifiers

/// Workspace › Skills and Prompts, shown in the Plugins page under their own filters: what the person
/// can see on the server (switched-off skills included), loaded when a filter first shows them.
@MainActor @Observable
final class WorkspaceLibrary {
    var skills: [WorkspaceSkill] = []
    var prompts: [WorkspacePrompt] = []
    var skillsLoaded = false
    var promptsLoaded = false
    /// Why the last list load failed; the list keeps what it had.
    var skillsFailure: String?
    var promptsFailure: String?
    /// The last change that failed (toggle or delete), shown above the list.
    var error: String?

    func loadSkills(_ app: AppModel) async {
        guard let api = app.api else { return }
        do {
            skills = try await api.workspaceSkills()
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            skillsFailure = nil
        } catch {
            if !ErrorText.isCancellation(error.localizedDescription) {
                skillsFailure = (error as? APIError)?.status == 404
                    ? "This server doesn't have skills. They need a newer Open WebUI."
                    : "Couldn't load your skills: \(error.localizedDescription)"
            }
        }
        skillsLoaded = true
    }

    func loadPrompts(_ app: AppModel) async {
        guard let api = app.api else { return }
        do {
            prompts = try await api.workspacePrompts()
                .sorted { $0.command.localizedCaseInsensitiveCompare($1.command) == .orderedAscending }
            promptsFailure = nil
        } catch {
            if !ErrorText.isCancellation(error.localizedDescription) {
                promptsFailure = "Couldn't load your prompts: \(error.localizedDescription)"
            }
        }
        promptsLoaded = true
    }

    /// After a change: the page's list and the composer's (the + menu, `/` and `$`) both load again.
    func skillsChanged(_ app: AppModel) async {
        async let page: Void = loadSkills(app)
        async let composer: Void = app.reloadSkills()
        _ = await (page, composer)
    }

    func promptsChanged(_ app: AppModel) async {
        async let page: Void = loadPrompts(app)
        async let composer: Void = app.reloadPrompts()
        _ = await (page, composer)
    }

    func toggle(_ skill: WorkspaceSkill, app: AppModel) async {
        guard let api = app.api else { return }
        // Shown at once; the reload below puts it right if the server disagrees.
        if let index = skills.firstIndex(where: { $0.id == skill.id }) { skills[index].isActive.toggle() }
        do { try await api.toggleSkill(skill.id); error = nil } catch { self.error = error.localizedDescription }
        await skillsChanged(app)
    }

    func delete(_ skill: WorkspaceSkill, app: AppModel) async {
        guard let api = app.api else { return }
        do { try await api.deleteSkill(skill.id); error = nil } catch { self.error = error.localizedDescription }
        await skillsChanged(app)
    }

    func delete(_ prompt: WorkspacePrompt, app: AppModel) async {
        guard let api = app.api else { return }
        do { try await api.deletePrompt(prompt); error = nil } catch { self.error = error.localizedDescription }
        await promptsChanged(app)
    }
}

/// Opens the skill editor: a new skill (from a SKILL.md file, perhaps) or one to change.
struct SkillEditRequest: Identifiable {
    let id = UUID()
    var skill: WorkspaceSkill?
    var file: SkillFile?
}

/// Opens the prompt editor: a new prompt, or one to change.
struct PromptEditRequest: Identifiable {
    let id = UUID()
    var prompt: WorkspacePrompt?
}

// MARK: - Lists

/// The Skills filter's list, with an empty state that says what skills are.
struct SkillsList: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let library: WorkspaceLibrary
    let query: String
    let edit: (SkillEditRequest) -> Void
    let delete: (WorkspaceSkill) -> Void

    private var shown: [WorkspaceSkill] {
        guard !query.isEmpty else { return library.skills }
        return library.skills.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
                || $0.description.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        if !library.skillsLoaded {
            ProgressView().controlSize(.small).padding(.vertical, 12)
        } else if library.skills.isEmpty {
            WorkspaceEmptyState(
                text: library.skillsFailure ?? "Skills are instructions the model follows when you ask for them: mention one with $ in a message, or switch it on for a chat from the + menu’s Skills. Each one is a SKILL.md: a name, a short description, and the instructions.",
                button: library.skillsFailure == nil ? "New Skill" : nil
            ) { edit(SkillEditRequest()) }
        } else if shown.isEmpty {
            Text("No skills match.").font(look.uiFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 12)
        } else {
            VStack(spacing: 0) {
                ForEach(shown) { skill in
                    SkillRow(skill: skill,
                             toggle: { Task { await library.toggle(skill, app: app) } },
                             edit: { edit(SkillEditRequest(skill: skill)) },
                             delete: { delete(skill) })
                    if skill.id != shown.last?.id { Divider().padding(.leading, 52) }
                }
            }
        }
    }
}

/// The Prompts filter's list.
struct PromptsList: View {
    @Environment(Look.self) private var look
    let library: WorkspaceLibrary
    let query: String
    let edit: (PromptEditRequest) -> Void
    let delete: (WorkspacePrompt) -> Void

    private var shown: [WorkspacePrompt] {
        guard !query.isEmpty else { return library.prompts }
        return library.prompts.filter {
            $0.command.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query)
                || $0.content.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        if !library.promptsLoaded {
            ProgressView().controlSize(.small).padding(.vertical, 12)
        } else if library.prompts.isEmpty {
            WorkspaceEmptyState(
                text: library.promptsFailure ?? "Prompts are text you use often. Type / and the prompt’s command in the composer to put it in your message; {{variables}} ask for values first.",
                button: library.promptsFailure == nil ? "New Prompt" : nil
            ) { edit(PromptEditRequest()) }
        } else if shown.isEmpty {
            Text("No prompts match.").font(look.uiFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 12)
        } else {
            VStack(spacing: 0) {
                ForEach(shown) { prompt in
                    PromptRow(prompt: prompt, edit: { edit(PromptEditRequest(prompt: prompt)) }, delete: { delete(prompt) })
                    if prompt.id != shown.last?.id { Divider().padding(.leading, 52) }
                }
            }
        }
    }
}

/// What skills or prompts are, in the page's notice card, with the black New pill.
private struct WorkspaceEmptyState: View {
    @Environment(Look.self) private var look
    let text: String
    let button: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: action).buttonStyle(PrimaryPillStyle())
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// The icon tile the plugin rows use.
private struct WorkspaceIcon: View {
    let systemImage: String
    var body: some View {
        RemoteIcon(url: nil, fallback: systemImage)
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A small gray chip, as the plugin rows show their kind.
private struct WorkspaceTag: View {
    @Environment(Look.self) private var look
    let text: String
    var body: some View {
        Text(text)
            .font(look.captionFont).foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }
}

private struct SkillRow: View {
    @Environment(Look.self) private var look
    let skill: WorkspaceSkill
    let toggle: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            WorkspaceIcon(systemImage: "wand.and.stars")
            VStack(alignment: .leading, spacing: 4) {
                Text(skill.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: 6) {
                    WorkspaceTag(text: "$" + skill.id)
                    if !skill.isActive { Text("Off").font(look.captionFont).foregroundStyle(.orange) }
                    if let author = skill.author {
                        Text("· by \(author)").font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    if !skill.description.isEmpty {
                        Text("· " + skill.description).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            Toggle("Active", isOn: Binding(get: { skill.isActive }, set: { _ in toggle() }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .tip(skill.isActive ? "Turn off" : "Turn on")
            PanelMenu {
                Button("Edit…", systemImage: "square.and.pencil", action: edit)
                MenuDivider()
                Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis").font(look.iconFont)
            }
            .menuStyle(.button).buttonStyle(IconButtonStyle()).menuIndicator(.hidden).fixedSize()
            .opacity(hovering ? 1 : 0.6)
            .tip("Show more actions")
            .accessibilityLabel("More actions for \(skill.name)")
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private struct PromptRow: View {
    @Environment(Look.self) private var look
    let prompt: WorkspacePrompt
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    private var preview: String {
        prompt.content.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    var body: some View {
        HStack(spacing: 14) {
            WorkspaceIcon(systemImage: "text.bubble")
            VStack(alignment: .leading, spacing: 4) {
                Text(prompt.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: 6) {
                    WorkspaceTag(text: "/" + prompt.command)
                    if !preview.isEmpty {
                        Text("· " + preview).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            PanelMenu {
                Button("Edit…", systemImage: "square.and.pencil", action: edit)
                MenuDivider()
                Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
            } label: {
                Image(systemName: "ellipsis").font(look.iconFont)
            }
            .menuStyle(.button).buttonStyle(IconButtonStyle()).menuIndicator(.hidden).fixedSize()
            .opacity(hovering ? 1 : 0.6)
            .tip("Show more actions")
            .accessibilityLabel("More actions for \(prompt.name)")
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: - Editors

/// A skill or prompt editor open as a palette over the window (the Mac; iPhone uses a sheet).
enum WorkspaceEditor: Identifiable {
    case skill(SkillEditRequest, onSaved: () async -> Void)
    case prompt(PromptEditRequest, onSaved: () async -> Void)

    var id: UUID {
        switch self {
        case .skill(let request, _): request.id
        case .prompt(let request, _): request.id
        }
    }
}

/// The open editor over the window, in the command palette's card. A click outside doesn't close it, so a
/// stray click can't lose what was typed; Esc and the close button do.
struct WorkspaceEditorOverlay: View {
    @Environment(AppModel.self) private var app
    let editor: WorkspaceEditor

    var body: some View {
        CommandPaletteOverlay(closesOnOutsideClick: false, close: close) {
            Group {
                switch editor {
                case .skill(let request, let onSaved): SkillEditor(request: request, onSaved: onSaved, close: close)
                case .prompt(let request, let onSaved): PromptEditor(request: request, onSaved: onSaved, close: close)
                }
            }
            .commandPaletteCard()
        }
        .id(editor.id)
    }

    private func close() { app.workspaceEditor = nil }
}

/// What the skill and prompt editors share, laid out as a command palette: a small caption over the
/// name as the big borderless field with the close button, the other fields under small gray headings,
/// and a footer of key hints that are also the buttons (Close esc, Save ⌘↩).
private struct EditorPanel<Fields: View>: View {
    @Environment(Look.self) private var look
    let kind: String
    @Binding var name: String
    let namePrompt: String
    let busy: Bool
    let error: String?
    let canSave: Bool
    let save: () -> Void
    let close: () -> Void
    @ViewBuilder let fields: Fields
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                HStack(spacing: 10) {
                    TextField(namePrompt, text: $name)
                        .textFieldStyle(.plain)
                        .textRole(.text)
                        .focused($nameFocused)
                    if busy { ProgressView().controlSize(.small) }
                    CommandPaletteCloseButton(action: close)
                }
            }
            .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 14)
            Divider()

            VStack(alignment: .leading, spacing: 2) { fields }
                .padding(10)
            Divider()
            footer
        }
        .background {
            // Esc closes and ⌘↩ saves from any field, the instructions box included.
            Button("Close", action: close).keyboardShortcut(.cancelAction).hidden()
            Button("Save", action: save).keyboardShortcut(.return, modifiers: .command).disabled(!canSave).hidden()
        }
        .onAppear { if name.isEmpty { nameFocused = true } }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            #if os(macOS)
            KeyHint("Close", ["esc"], action: close)
            #endif
            if let error {
                Text(error).font(look.captionFont).foregroundStyle(.red).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer()
            }
            #if os(macOS)
            KeyHint("Save", ["⌘", "↩"], action: save).disabled(!canSave)
            #else
            Button("Save", action: save).buttonStyle(PrimaryPillStyle()).disabled(!canSave)
            #endif
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
    }
}

/// A one-line field in the palette's soft row fill, a little stronger while typing in it.
private struct PaletteField: View {
    @Environment(Look.self) private var look
    var prefix: String?
    @Binding var text: String
    let prompt: String
    var plain = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 1) {
            if let prefix { Text(prefix).foregroundStyle(Palette.secondaryText) }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .autocorrectionDisabled(plain)
                #if os(iOS)
                .textInputAutocapitalization(plain ? .never : .sentences)
                #endif
        }
        .font(look.uiFont)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Palette.text.opacity(focused ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

/// The multi-line box for a skill's instructions and a prompt's text, in the same fill as the fields.
private struct PaletteTextEditor: View {
    @Environment(Look.self) private var look
    @Binding var text: String
    let placeholder: String
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(look.uiFont)
            .scrollContentBackground(.hidden)
            .focusEffectDisabled()
            .focused($focused)
            // The text view insets its text by 5 pt: 9 more lines it up with the fields' 14.
            .padding(.horizontal, 9).padding(.vertical, 10)
            #if os(macOS)
            .frame(minHeight: 96, maxHeight: 340)
            #else
            .frame(minHeight: 120, maxHeight: .infinity)   // a sheet: the box takes the room the fields leave
            #endif
            .background(Palette.text.opacity(focused ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(look.uiFont).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 14).padding(.vertical, 10).allowsHitTesting(false)
                }
            }
    }
}

/// A caption under a field, lined up with its text.
private struct FieldNote: View {
    @Environment(Look.self) private var look
    let text: String
    var isProblem = false

    var body: some View {
        Text(text).font(look.captionFont).foregroundStyle(isProblem ? .red : Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 4)
    }
}

/// New or edit skill: name, id (from the name for a new skill, fixed afterwards), description and the
/// SKILL.md instructions. Server errors show in the footer.
struct SkillEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let request: SkillEditRequest
    let onSaved: () async -> Void
    let close: () -> Void

    @State private var name = ""
    @State private var id = ""
    /// The id was typed rather than taken from the name, so the name no longer changes it.
    @State private var idEdited = false
    @State private var description = ""
    @State private var content = ""
    @State private var loading = false
    @State private var saving = false
    @State private var error: String?

    private var isNew: Bool { request.skill == nil }
    private var normalizedID: String { WorkspaceSkill.normalizedID(id) }
    private var idProblem: String? {
        guard isNew, !id.isEmpty, !WorkspaceSkill.isValidID(normalizedID) else { return nil }
        return "Use lowercase letters, digits, - and _ only."
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && WorkspaceSkill.isValidID(normalizedID)
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving && !loading
    }

    var body: some View {
        EditorPanel(kind: isNew ? "New skill" : "Edit skill", name: $name, namePrompt: "Skill name",
                    busy: loading || saving, error: error, canSave: canSave,
                    save: { Task { await save() } }, close: close) {
            CommandPaletteSection("ID")
            if isNew {
                PaletteField(prefix: "$", text: Binding(get: { id }, set: { id = $0; idEdited = true }), prompt: "code-review", plain: true)
            } else {
                // Fixed after creation: shown the way it's mentioned, in the field's place.
                Text("$" + id).font(look.uiFont).foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal, 14).frame(height: 40, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.text.opacity(0.03), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            FieldNote(text: idProblem ?? (isNew ? "Mention it in a message as $\(normalizedID.isEmpty ? "id" : normalizedID). The ID can't be changed later."
                                                : "Mention it in a message as $\(normalizedID). The ID can't be changed."),
                      isProblem: idProblem != nil)
            CommandPaletteSection("Description").padding(.top, 6)
            PaletteField(text: $description, prompt: "When the model should use it")
            CommandPaletteSection("Instructions").padding(.top, 8)
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                PaletteTextEditor(text: $content, placeholder: "What the model should do when this skill is in use (Markdown).")
            }
        }
        .onChange(of: name) { _, new in if isNew && !idEdited { id = WorkspaceSkill.id(fromName: new) } }
        .task { await prepare() }
    }

    private func prepare() async {
        if let skill = request.skill {
            name = skill.name
            id = skill.id
            description = skill.description
            // The list carries no instructions: they come with the skill itself.
            guard let api = app.api else { return }
            loading = true
            defer { loading = false }
            do {
                let detail = try await api.workspaceSkill(skill.id)
                name = detail.name
                description = detail.description
                content = detail.content ?? ""
                if detail.writeAccess == false { error = "You can read this skill but not change it." }
            } catch {
                self.error = "Couldn't load the skill: \(error.localizedDescription)"
            }
        } else if let file = request.file {
            name = file.name ?? ""
            id = WorkspaceSkill.id(fromName: name)
            description = file.description ?? ""
            content = file.content
        }
    }

    private func save() async {
        guard canSave, let api = app.api else { return }
        saving = true
        defer { saving = false }
        do {
            if let skill = request.skill {
                try await api.updateSkill(skill.id, body: WorkspaceSkill.updateBody(
                    id: skill.id, name: name, description: description, content: content, isActive: skill.isActive))
            } else {
                try await api.createSkill(WorkspaceSkill.createBody(id: normalizedID, name: name, description: description, content: content))
            }
            await onSaved()
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// New or edit prompt: name, command (without its slash) and content.
struct PromptEditor: View {
    @Environment(AppModel.self) private var app
    let request: PromptEditRequest
    let onSaved: () async -> Void
    let close: () -> Void

    @State private var name = ""
    @State private var command = ""
    @State private var commandEdited = false
    @State private var content = ""
    @State private var saving = false
    @State private var error: String?

    private var isNew: Bool { request.prompt == nil }
    private var normalizedCommand: String { WorkspacePrompt.normalizedCommand(command) }
    private var commandProblem: String? {
        guard !command.isEmpty, !WorkspacePrompt.isValidCommand(normalizedCommand) else { return nil }
        return "Use letters, digits, - and _ only."
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && WorkspacePrompt.isValidCommand(normalizedCommand)
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving
    }

    var body: some View {
        EditorPanel(kind: isNew ? "New prompt" : "Edit prompt", name: $name, namePrompt: "Prompt name",
                    busy: saving, error: error, canSave: canSave,
                    save: { Task { await save() } }, close: close) {
            CommandPaletteSection("Command")
            PaletteField(prefix: "/", text: Binding(get: { command }, set: { command = $0; commandEdited = true }), prompt: "summarize", plain: true)
            FieldNote(text: commandProblem ?? "Type /\(normalizedCommand.isEmpty ? "command" : normalizedCommand) in the composer to use it.",
                      isProblem: commandProblem != nil)
            CommandPaletteSection("Content").padding(.top, 6)
            PaletteTextEditor(text: $content, placeholder: "The text that goes into your message.")
            FieldNote(text: "{{CLIPBOARD}}, {{CURRENT_DATE}}, {{USER_NAME}} and the like are filled in; {{name}} or {{name | textarea}} asks for a value first.")
        }
        .onChange(of: name) { _, new in if isNew && !commandEdited { command = WorkspaceSkill.id(fromName: new) } }
        .onAppear {
            guard let prompt = request.prompt else { return }
            name = prompt.name
            command = prompt.command
            commandEdited = true
            content = prompt.content
        }
    }

    private func save() async {
        guard canSave, let api = app.api else { return }
        saving = true
        defer { saving = false }
        let body = WorkspacePrompt.body(command: command, name: name, content: content)
        do {
            if let prompt = request.prompt {
                try await api.updatePrompt(prompt, body: body)
            } else {
                try await api.createPrompt(body)
            }
            await onSaved()
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension UTType {
    /// SKILL.md files: Markdown, or plain text when the system doesn't know Markdown.
    static var skillFile: [UTType] { [UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 } }
}
