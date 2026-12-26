import SwiftUI

/// Who an automation is shared with, as Open WebUI's Share sets it: people and groups, each able to view it
/// and its runs, or also to change it. Its owner or an admin sets it; the whole list is saved at once.
struct AutomationShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let item: AutomationItem
    @State private var share: AutomationShare
    @State private var groups: [AutomationShare.Principal] = []
    @State private var query = ""
    @State private var found: [AutomationShare.Principal] = []
    @State private var searching = false
    @State private var saving = false
    @State private var problem: String?

    init(item: AutomationItem) {
        self.item = item
        _share = State(initialValue: AutomationShare(item.accessGrants ?? []))
    }

    /// The server's words for a refused share, plainly.
    static func problem(status: Int, message: String) -> String {
        if message.lowercased().contains("requested audience") {
            return "This server doesn't let you share with some of these people or groups. Remove them, or ask an admin."
        }
        if status == 403 { return "Only its owner or an admin can change who it's shared with." }
        return message.isEmpty ? "The server didn't save it." : message
    }

    private var groupsToAdd: [AutomationShare.Principal] { groups.filter { !share.contains($0) } }
    private var peopleToAdd: [AutomationShare.Principal] { found.filter { !share.contains($0) && $0.id != item.userId } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if share.entries.isEmpty {
                        Text("Only \(item.isOwner(app.user?.id) ? "you" : item.ownerName ?? "its owner") can see it.")
                            .foregroundStyle(.secondary)
                            .uiTestID("automation.share.empty")
                    }
                    ForEach($share.entries) { $entry in
                        HStack(spacing: 8) {
                            Label(Self.name(entry.principal), systemImage: Self.symbol(entry.principal.type))
                            Spacer()
                            Picker("Access", selection: $entry.canEdit) {
                                Text("Can view").tag(false)
                                Text("Can edit").tag(true)
                            }
                            .labelsHidden()
                            .fixedSize()
                            .uiTestID("automation.share.access.\(entry.id)")
                            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                share.entries.removeAll { $0.id == entry.id }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Stop sharing with \(Self.name(entry.principal))")
                            .uiTestID("automation.share.remove.\(entry.id)")
                        }
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle").textRole(.small).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .uiTestID("automation.share.error")
                    }
                } header: {
                    Text("Shared with")
                } footer: {
                    Text("Anyone it's shared with sees it and its runs. Those who can edit also rename it, change its schedules and pause it. Every run uses \(item.isOwner(app.user?.id) ? "your" : "its owner's") account.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section("Add") {
                    if !groupsToAdd.isEmpty {
                        Menu {
                            ForEach(groupsToAdd) { group in Button(group.name) { share.add(group) } }
                        } label: {
                            Label("Add Group", systemImage: "person.2")
                        }
                        .uiTestID("automation.share.addGroup")
                    }
                    LabeledContent("Person") {
                        HStack(spacing: 6) {
                            TextField("Person", text: $query, prompt: Text("Name or email"))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .autocorrectionDisabled()
                                #if os(iOS)
                                .textInputAutocapitalization(.never)
                                #endif
                                .uiTestID("automation.share.search")
                            if searching { ProgressView().controlSize(.mini) }
                        }
                    }
                    ForEach(peopleToAdd.prefix(8)) { person in
                        Button {
                            share.add(person)
                        } label: {
                            LabeledContent {
                                Image(systemName: "plus.circle")
                            } label: {
                                Text(person.name)
                                if let email = person.detail, !email.isEmpty { Text(email) }
                            }
                        }
                        .uiTestID("automation.share.add.\(person.id)")
                    }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty, !searching, peopleToAdd.isEmpty {
                        Text("Nobody by that name to add.").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .task { await load() }
            .task(id: query) { await search() }
            .navigationTitle("Share “\(item.name)”")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }.uiTestID("automation.share.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || share == AutomationShare(item.accessGrants ?? []).named(from: share))
                        .uiTestID("automation.share.save")
                }
            }
        }
        #if os(macOS)
        .frame(width: 460)
        .frame(minHeight: 380, idealHeight: 480)
        #endif
        .uiTestID("automation.share")
    }

    static func name(_ principal: AutomationShare.Principal) -> String {
        if !principal.name.isEmpty { return principal.name }
        switch principal.type {
        case "group": return "A group"
        case "team": return "A team"
        default: return "Someone"
        }
    }

    static func symbol(_ type: String) -> String {
        switch type {
        case "group": "person.2"
        case "team": "person.3"
        default: "person"
        }
    }

    /// The groups to offer, and the names of the people and groups already on the list.
    private func load() async {
        guard let api = app.api else { return }
        groups = (try? await api.shareGroups()) ?? []
        for index in share.entries.indices where share.entries[index].principal.name.isEmpty {
            let principal = share.entries[index].principal
            var name: String?
            if principal.type == "group" {
                name = groups.first { $0.id == principal.id }?.name
            } else if principal.type == "user" {
                name = try? await api.shareUserName(principal.id)
            }
            if let name, let at = share.entries.firstIndex(where: { $0.id == principal.key }) { share.entries[at].principal.name = name }
        }
    }

    private func search() async {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, let api = app.api else { found = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        if let people = try? await api.shareUsers(matching: words), !Task.isCancelled { found = people }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        problem = nil
        do {
            try await app.automations.share(item.id, share, api: app.api)
            dismiss()
        } catch let failure as APIError {
            problem = Self.problem(status: failure.status, message: failure.message)
        } catch {
            problem = error.localizedDescription
        }
    }
}

extension AutomationShare {
    /// The same list with the names `other` has learned, so a list nobody changed compares equal to it.
    func named(from other: AutomationShare) -> AutomationShare {
        var copy = self
        for index in copy.entries.indices {
            if let known = other.entries.first(where: { $0.id == copy.entries[index].id }) { copy.entries[index].principal = known.principal }
        }
        return copy
    }
}
