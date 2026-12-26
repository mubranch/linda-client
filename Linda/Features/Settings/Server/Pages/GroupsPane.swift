import SwiftUI

/// The rules of Open WebUI's groups (routers/groups.py and models/groups.py of 0.14.1), apart from the views.
nonisolated enum ServerGroups {
    /// The server's page length for a group's members; it isn't a parameter.
    static let memberPageSize = 30
    /// How many people a search for new members lists.
    static let candidateLimit = 8

    static func name(_ group: JSONValue) -> String {
        let name = group["name"]?.string ?? ""
        return name.isEmpty ? "Unnamed group" : name
    }

    /// A group's own permissions: an object, also for a group that has none stored yet.
    static func permissions(of group: JSONValue) -> JSONValue {
        group["permissions"]?.object.map { JSONValue.object($0) } ?? JSONValue.object([:])
    }

    /// The server refuses a name that is empty once trimmed.
    static func canSave(name: String) -> Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The body of `POST /api/v1/groups/create` (GroupForm: name and description are both required).
    static func createBody(name: String, description: String) -> JSONValue {
        .object(["name": .string(name.trimmingCharacters(in: .whitespaces)), "description": .string(description)])
    }

    static func isChanged(group: JSONValue, name: String, description: String, permissions: JSONValue) -> Bool {
        name.trimmingCharacters(in: .whitespaces) != (group["name"]?.string ?? "")
            || description != (group["description"]?.string ?? "")
            || permissions != ServerGroups.permissions(of: group)
    }

    /// The body of `POST /api/v1/groups/id/{id}/update` (GroupUpdateForm). Name and description always go:
    /// the form requires them. `permissions` replaces the stored object whole, so it goes only when it was
    /// edited, and then as the stored object with the edits on it. `parent_group_id` is never sent: the
    /// server takes its mere presence, null included, as a move to that parent. `data` is never sent either,
    /// so the group's sharing setting and default models stay.
    static func updateBody(group: JSONValue, name: String, description: String, permissions: JSONValue) -> JSONValue {
        var body: [String: JSONValue] = ["name": .string(name.trimmingCharacters(in: .whitespaces)), "description": .string(description)]
        if permissions.object != nil, permissions != ServerGroups.permissions(of: group) { body["permissions"] = permissions }
        return .object(body)
    }

    /// The body of `…/users/add` and `…/users/remove` (UserIdsForm).
    static func membersBody(_ ids: [String]) -> JSONValue { .object(["user_ids": .array(ids.map { .string($0) })]) }

    /// Only somebody who is in the group itself can be taken out of it; a member through a subgroup leaves there.
    static func canRemove(member: JSONValue) -> Bool { member["membership_type"]?.string == "direct" }

    /// Whether a row of the user list is in the group itself (its `group_ids` are the direct ones).
    static func isMember(_ user: JSONValue, of groupID: String) -> Bool {
        user["group_ids"]?.array?.contains(.string(groupID)) ?? false
    }

    /// The people a search offers to add: not yet in the group itself, the first few.
    static func candidates(from users: [JSONValue], groupID: String) -> [JSONValue] {
        Array(users.filter { $0["id"]?.string != nil && !isMember($0, of: groupID) }.prefix(candidateLimit))
    }

    /// "3 members", then where the group sits and what it's for.
    static func detail(of group: JSONValue, among groups: [JSONValue]) -> String {
        let count = group["member_count"]?.int ?? 0
        var parts = [count == 1 ? "1 member" : "\(count) members"]
        if let parent = group["parent_group_id"]?.string,
           let parentGroup = groups.first(where: { $0["id"]?.string == parent }) {
            parts.append("In " + name(parentGroup))
        }
        if let description = group["description"]?.string, !description.isEmpty { parts.append(description) }
        return parts.joined(separator: " · ")
    }
}

/// Admin › Users › Groups: the server's groups, their members and what each group allows.
struct ServerGroupsPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private enum Phase: Equatable { case loading, ready, failed(String) }
    private struct Picked: Identifiable {
        let group: JSONValue
        var id: String { group["id"]?.string ?? "" }
    }

    @State private var phase = Phase.loading
    @State private var groups: [JSONValue] = []
    @State private var notice: String?
    @State private var working: String?
    @State private var editing: Picked?
    @State private var adding = false
    @State private var deleting: JSONValue?

    var body: some View {
        SettingsPage {
            if let notice { SettingsNotice(text: notice) { self.notice = nil } }
            SettingsGroup {
                SettingRow("New group", detail: "Groups give their members more permissions, and things can be shared with a group.") {
                    Button("Add Group…") { adding = true }.buttonStyle(SettingButtonStyle())
                        .uiTestID("settings.server.groups.add")
                }
            }
            switch phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading from the server…").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).font(look.settingsFont).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { Task { await reload() } }.buttonStyle(SettingButtonStyle())
                }
            case .ready:
                SettingsGroup(groups.count == 1 ? "1 group" : "\(groups.count) groups") {
                    if groups.isEmpty {
                        SettingRow("No groups", detail: "Groups you add appear here.") { EmptyView() }
                    }
                    ForEach(groups, id: \.self) { group in groupRow(group) }
                }
            }
        }
        .task { await reload() }
        // Members change while the sheet is open, so the list is read again whenever it closes.
        .sheet(item: $editing, onDismiss: { Task { await reload() } }) { picked in
            ServerGroupEditSheet(group: picked.group)
        }
        .sheet(isPresented: $adding) {
            ServerGroupAddSheet { await reload() }
        }
        .confirmationDialog("Delete \(ServerGroups.name(deleting ?? .null))?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { group in
            Button("Delete Group", role: .destructive) { Task { await delete(group) } }
        } message: { group in
            Text("\(ServerGroups.name(group)) is deleted from the server. Its members keep their accounts but lose what the group allowed and what was shared with it. Its subgroups move up a level, and tasks its members can no longer edit are unassigned. This can't be undone.")
        }
    }

    @ViewBuilder
    private func groupRow(_ group: JSONValue) -> some View {
        let id = group["id"]?.string ?? ""
        SettingRow(ServerGroups.name(group), detail: ServerGroups.detail(of: group, among: groups)) {
            if working == id {
                ProgressView().controlSize(.small)
            } else {
                HStack(spacing: 6) {
                    Button("Edit…") { editing = Picked(group: group) }
                        .uiTestID("settings.server.groups.edit.\(id)")
                    Button("Delete…", role: .destructive) { deleting = group }
                }
                .buttonStyle(SettingButtonStyle())
            }
        }
    }

    private func reload() async {
        guard let api = app.api else { return }
        do {
            let answer: JSONValue = try await api.get("/api/v1/groups/")
            groups = (answer.array ?? []).sorted {
                ServerGroups.name($0).localizedCaseInsensitiveCompare(ServerGroups.name($1)) == .orderedAscending
            }
            phase = .ready
        } catch {
            let message = ServerConfigStore.message(for: error, saving: false)
            if phase == .ready { notice = message } else { phase = .failed(message) }
        }
    }

    private func delete(_ group: JSONValue) async {
        guard let api = app.api, let id = group["id"]?.string, working == nil else { return }
        working = id
        defer { working = nil }
        do {
            try await api.delete("/api/v1/groups/id/\(id)/delete")
            notice = nil
        } catch {
            notice = ServerConfigStore.message(for: error, saving: true)
        }
        await reload()
        // What people may do can have changed with it.
        await app.refresh(force: true)
    }
}

/// A new group: its name and what it's for. Members and permissions are set once it exists.
private struct ServerGroupAddSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var added: () async -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        SheetContainer("Add Group", width: .small, compact: true,
                       primary: SheetAction(title: "Add", isEnabled: ServerGroups.canSave(name: name), isBusy: saving) {
                           Task { await add() }
                       },
                       error: error, id: "settings.server.group.add") {
            SheetSection {
                SheetField("Name") { TextField("Name", text: $name, prompt: Text("Required")) }
                SheetField("Description") { TextField("Description", text: $description, prompt: Text("Optional")) }
            }
        }
    }

    private func add() async {
        guard let api = app.api else { return }
        saving = true
        defer { saving = false }
        do {
            let _: JSONValue = try await api.post("/api/v1/groups/create", body: ServerGroups.createBody(name: name, description: description))
            await added()
            dismiss()
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}

/// One group: its name and description, who is in it, and what it allows. Name, description and permissions
/// are saved together with Save; adding or removing a member happens at once.
private struct ServerGroupEditSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The group as the server last gave it.
    @State private var group: JSONValue
    @State private var name: String
    @State private var description: String
    @State private var permissions: JSONValue
    /// The default permissions: the list of what a group can allow.
    @State private var shape: JSONValue?
    @State private var members: [JSONValue] = []
    @State private var removing: JSONValue?
    @State private var memberTotal = 0
    @State private var memberPages = 1
    @State private var membersLoaded = false
    @State private var search = ""
    @State private var candidates: [JSONValue] = []
    @State private var working: String?
    @State private var saving = false
    @State private var error: String?

    init(group: JSONValue) {
        _group = State(initialValue: group)
        _name = State(initialValue: group["name"]?.string ?? "")
        _description = State(initialValue: group["description"]?.string ?? "")
        _permissions = State(initialValue: ServerGroups.permissions(of: group))
    }

    private var id: String { group["id"]?.string ?? "" }
    private var changed: Bool { ServerGroups.isChanged(group: group, name: name, description: description, permissions: permissions) }

    var body: some View {
        SheetContainer("Edit Group", width: .form, height: 640,
                       primary: SheetAction(title: "Save", isEnabled: changed && ServerGroups.canSave(name: name), isBusy: saving) {
                           Task { await save() }
                       },
                       error: error, id: "settings.server.group") {
            SheetSection {
                SheetField("Name") { TextField("Name", text: $name) }
                SheetField("Description") { TextField("Description", text: $description, prompt: Text("Optional")) }
            }
            SheetSection(memberTotal == 1 ? "1 member" : "\(memberTotal) members") {
                if membersLoaded && members.isEmpty { SheetNote(text: "Nobody is in this group yet.") }
                ForEach(members, id: \.self) { member in memberRow(member) }
                if members.count < memberTotal {
                    SheetField("Showing \(members.count) of \(memberTotal)") {
                        Button("Load More") { Task { await loadMembers(pages: memberPages + 1) } }.buttonStyle(SettingButtonStyle())
                    }
                }
            }
            SheetSection("Add members") {
                SheetField("Search") {
                    TextField("Search", text: $search, prompt: Text("Name or email")).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
                ForEach(candidates, id: \.self) { user in candidateRow(user) }
            }
            SheetSection {
                SheetNote(text: "Members may do what is switched on here, as well as what the default permissions and their other groups allow. Switching something off here takes it from nobody who has it from those.")
            }
            ServerPermissionsEditor(permissions: $permissions, shape: shape, inSheet: true)
        }
        .task {
            await loadMembers(pages: 1)
            guard let api = app.api else { return }
            shape = try? await api.get("/api/v1/users/default/permissions")
        }
        .task(id: search) {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            await findCandidates()
        }
    }

    @ViewBuilder
    private func memberRow(_ member: JSONValue) -> some View {
        let memberID = member["id"]?.string ?? ""
        let direct = ServerGroups.canRemove(member: member)
        SheetField(ServerUsers.name(member), detail: memberDetail(member, direct: direct)) {
            if working == memberID {
                ProgressView().controlSize(.small)
            } else if direct {
                Button("Remove…") { removing = member }.buttonStyle(SettingButtonStyle())
                    .confirmationDialog("Remove \(ServerUsers.name(member)) from the group?",
                                        isPresented: Binding(get: { removing?["id"]?.string == memberID }, set: { if !$0 { removing = nil } })) {
                        Button("Remove", role: .destructive) { Task { await change(memberID, path: "remove") } }
                    } message: {
                        Text("They lose what the group allowed and what was shared with it, and tasks they can no longer edit are unassigned. Adding them back doesn't restore those.")
                    }
            }
        }
    }

    private func memberDetail(_ member: JSONValue, direct: Bool) -> String {
        var parts = [member["email"]?.string ?? ""].filter { !$0.isEmpty }
        if !direct { parts.append("Through a subgroup") }
        if ServerUsers.isArchived(member) { parts.append("Archived") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func candidateRow(_ user: JSONValue) -> some View {
        let userID = user["id"]?.string ?? ""
        SheetField(ServerUsers.name(user), detail: user["email"]?.string) {
            if working == userID {
                ProgressView().controlSize(.small)
            } else {
                Button("Add") { Task { await change(userID, path: "add") } }.buttonStyle(SettingButtonStyle())
            }
        }
    }

    // MARK: Requests

    private func loadMembers(pages wanted: Int? = nil) async {
        guard let api = app.api, !id.isEmpty else { return }
        let count = max(1, wanted ?? memberPages)
        do {
            var read: [[JSONValue]] = []
            var total = 0
            for page in 1...count {
                let answer: JSONValue = try await api.get("/api/v1/groups/id/\(id)/members",
                                                         query: ["membership": "effective", "page": String(page)])
                let items = answer["items"]?.array ?? []
                read.append(items)
                total = answer["total"]?.int ?? total
                if items.count < ServerGroups.memberPageSize { break }
            }
            members = ServerUsers.merged(read)
            memberTotal = max(total, members.count)
            memberPages = read.count
            membersLoaded = true
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    /// Active accounts matching the search that aren't in the group itself. The server leaves archived ones out of a group.
    private func findCandidates() async {
        guard let api = app.api, !id.isEmpty else { return }
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { candidates = []; return }
        do {
            let answer: JSONValue = try await api.get("/api/v1/users/",
                                                     query: ServerUsers.listQuery(search: text, sort: .name, page: 1, archived: false))
            if Task.isCancelled { return }
            candidates = ServerGroups.candidates(from: answer["users"]?.array ?? [], groupID: id)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError { return }
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    /// Adds or removes one member, then reads the members and the search again from the server.
    private func change(_ userID: String, path: String) async {
        guard let api = app.api, working == nil, !userID.isEmpty else { return }
        working = userID
        defer { working = nil }
        do {
            let _: JSONValue = try await api.post("/api/v1/groups/id/\(id)/users/\(path)", body: ServerGroups.membersBody([userID]))
            error = nil
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
        await loadMembers()
        await findCandidates()
    }

    private func save() async {
        guard let api = app.api, !id.isEmpty else { return }
        saving = true
        defer { saving = false }
        do {
            // The group as it is now, so permissions somebody else changed meanwhile aren't put back:
            // only the switches flipped here go onto the server's object.
            let current: JSONValue = try await api.get("/api/v1/groups/id/\(id)")
            var merged = ServerGroups.permissions(of: current)
            let mine = ServerGroups.permissions(of: group)
            for section in PermissionCatalog.sections(of: permissions) {
                for row in section.rows where permissions.value(at: row.path) != mine.value(at: row.path) {
                    merged = merged.setting(row.path, to: permissions.value(at: row.path) ?? .null)
                }
            }
            // The server always writes the name and description, so one left alone here goes back as the server
            // has it now, not as this sheet loaded it: another admin's rename isn't undone.
            let sameName = name == (group["name"]?.string ?? ""), sameDescription = description == (group["description"]?.string ?? "")
            let body = ServerGroups.updateBody(group: current, name: sameName ? current["name"]?.string ?? name : name,
                                               description: sameDescription ? current["description"]?.string ?? "" : description,
                                               permissions: merged)
            let _: JSONValue = try await api.post("/api/v1/groups/id/\(id)/update", body: body)
            await app.refresh(force: true)
            dismiss()
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}
