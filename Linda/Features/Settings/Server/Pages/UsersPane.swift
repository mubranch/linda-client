import SwiftUI

/// The rules of Open WebUI's user administration (routers/users.py and auths.py of 0.14.1), apart from the views:
/// what is asked for, what is sent, and what the server would refuse.
nonisolated enum ServerUsers {
    /// The server's page length for `GET /api/v1/users/`; it isn't a parameter.
    static let pageSize = 30
    static let roles = ["pending", "user", "admin"]

    nonisolated enum Action: Hashable, Sendable { case edit, changeRole, revokeSessions, archive, restore, delete }

    nonisolated enum Sort: String, CaseIterable, Identifiable, Sendable {
        case name, email, lastActive, created, role
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: "Name"
            case .email: "Email"
            case .lastActive: "Last active"
            case .created: "Date added"
            case .role: "Role"
            }
        }
        /// `order_by` and `direction` as the handler reads them.
        var order: (by: String, direction: String) {
            switch self {
            case .name: ("name", "asc")
            case .email: ("email", "asc")
            case .lastActive: ("last_active_at", "desc")
            case .created: ("created_at", "desc")
            case .role: ("role", "asc")
            }
        }
    }

    static func roleTitle(_ role: String) -> String {
        switch role {
        case "admin": "Admin"
        case "user": "User"
        case "pending": "Pending"
        default: PermissionCatalog.fallbackTitle(role)
        }
    }

    /// The query of one page of the list. `archived` nil lists active and archived accounts alike.
    static func listQuery(search: String, sort: Sort, page: Int, archived: Bool? = nil) -> [String: String] {
        var query = ["page": String(max(1, page)), "order_by": sort.order.by, "direction": sort.order.direction]
        let text = search.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { query["query"] = text }
        if let archived { query["archived"] = archived ? "true" : "false" }
        return query
    }

    /// The query whose first row is the primary admin's candidates: the oldest accounts first.
    static let oldestFirstQuery = ["page": "1", "order_by": "created_at", "direction": "asc"]

    /// The primary admin, as the server picks it (`Users.get_first_user`): the account made first; of several
    /// made in the same second an admin, then the lowest id. `rows` must hold the oldest accounts.
    static func primaryAdminID(oldest rows: [JSONValue]) -> String? {
        rows.compactMap { row -> (created: Int, admin: Int, id: String)? in
            guard let id = row["id"]?.string, let created = row["created_at"]?.int else { return nil }
            return (created, row["role"]?.string == "admin" ? 0 : 1, id)
        }
        .min { ($0.created, $0.admin, $0.id) < ($1.created, $1.admin, $1.id) }?.id
    }

    static func isArchived(_ row: JSONValue) -> Bool { row["archived_at"]?.int != nil }

    /// What can be done to `row` by the admin `me`. The server refuses every change to the primary admin by
    /// anybody else, a role change of the primary admin, and deleting or archiving the primary admin or
    /// yourself; those are left out. Changing your own role and signing yourself out everywhere are left
    /// out too, although the server would do them: they lock this app out.
    static func actions(for row: JSONValue, me: String?, primaryAdmin: String?) -> Set<Action> {
        guard let id = row["id"]?.string else { return [] }
        let isMe = id == me, isPrimary = id == primaryAdmin
        var actions: Set<Action> = []
        if !isPrimary || isMe { actions.insert(.edit) }
        if !isPrimary, !isMe {
            actions.formUnion([.changeRole, .revokeSessions, .delete])
            actions.insert(isArchived(row) ? .restore : .archive)
        }
        return actions
    }

    /// What an admin changes of an account. nil: left as it is.
    nonisolated struct Change: Equatable, Sendable {
        var role: String?
        var name: String?
        var email: String?
        /// Sent only when typed. Never kept after the request.
        var password: String?
    }

    /// The body of `POST /api/v1/users/{id}/update` (UserUpdateForm: role, name, email, profile_image_url and
    /// password, each optional, and the server changes only the ones it is given). So only what differs from
    /// the row goes: an unchanged field stays as the server has it, even if somebody else changed it meanwhile.
    /// The picture is never sent. nil: nothing to change.
    static func updateBody(row: JSONValue, change: Change) -> JSONValue? {
        var body: [String: JSONValue] = [:]
        if let role = change.role, role != row["role"]?.string { body["role"] = .string(role) }
        if let name = change.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name != row["name"]?.string {
            body["name"] = .string(name)
        }
        // The server trims and lowercases an email before it compares and saves it.
        if let email = change.email?.trimmingCharacters(in: .whitespaces).lowercased(), !email.isEmpty,
           email != row["email"]?.string?.lowercased() {
            body["email"] = .string(email)
        }
        if let password = change.password, !password.isEmpty { body["password"] = .string(password) }
        return body.isEmpty ? nil : .object(body)
    }

    /// The body of `POST /api/v1/auths/add` (AddUserForm: name, email and password are required; role is
    /// optional and "pending" when left out; a picture is optional and never sent).
    static func addBody(name: String, email: String, password: String, role: String) -> JSONValue {
        .object(["name": .string(name.trimmingCharacters(in: .whitespaces)),
                 "email": .string(email.trimmingCharacters(in: .whitespaces).lowercased()),
                 "password": .string(password), "role": .string(role)])
    }

    /// Whether the add form can be sent: the server needs all three, and checks the email's form, that it
    /// isn't taken, and the password itself. It would take an empty name; Linda doesn't.
    static func canAdd(name: String, email: String, password: String) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && email.contains("@") && !password.isEmpty
    }

    /// Pages put together: a row that moved between pages while they were read is listed once.
    static func merged(_ pages: [[JSONValue]]) -> [JSONValue] {
        var seen = Set<String>()
        return pages.joined().filter { row in
            guard let id = row["id"]?.string else { return false }
            return seen.insert(id).inserted
        }
    }

    static func name(_ row: JSONValue) -> String {
        let name = row["name"]?.string ?? ""
        return name.isEmpty ? (row["email"]?.string ?? "Unnamed") : name
    }
}

/// Admin › Users: everybody with an account on the server.
struct ServerUsersPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private enum Phase: Equatable { case loading, ready, failed(String) }
    private struct Picked: Identifiable {
        let row: JSONValue
        var id: String { row["id"]?.string ?? "" }
    }
    nonisolated private struct Listing: Equatable, Sendable {
        var search: String
        var sort: ServerUsers.Sort
    }

    @State private var phase = Phase.loading
    @State private var rows: [JSONValue] = []
    @State private var total = 0
    @State private var pages = 1
    @State private var search = ""
    @State private var sort = ServerUsers.Sort.name
    @State private var primaryAdmin: String?
    /// What the last action that failed says.
    @State private var notice: String?
    /// The account an action is running on.
    @State private var working: String?
    @State private var loadingMore = false
    @State private var editing: Picked?
    @State private var adding = false
    @State private var deleting: JSONValue?
    @State private var revoking: JSONValue?
    @State private var archiving: JSONValue?

    var body: some View {
        SettingsPage {
            if let notice { SettingsNotice(text: notice) { self.notice = nil } }
            SettingsGroup {
                SettingRow("Search") {
                    TextField("Name or email", text: $search)
                        .textFieldStyle(SoftTextFieldStyle()).frame(width: 200)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .uiTestID("settings.server.users.search")
                }
                SettingRow("Sort by") {
                    Picker("Sort by", selection: $sort) {
                        ForEach(ServerUsers.Sort.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("New account", detail: "Add somebody with a name, an email and a password.") {
                    Button("Add User…") { adding = true }.buttonStyle(SettingButtonStyle())
                        .uiTestID("settings.server.users.add")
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
                SettingsGroup(total == 1 ? "1 user" : "\(total) users") {
                    if rows.isEmpty {
                        SettingRow("No users found", detail: search.isEmpty ? nil : "Nobody's name or email contains what you typed.") { EmptyView() }
                    }
                    ForEach(rows, id: \.self) { row in userRow(row) }
                    if rows.count < total {
                        SettingRow("Showing \(rows.count) of \(total)") {
                            if loadingMore { ProgressView().controlSize(.small) } else {
                                Button("Load More") { Task { await loadMore() } }.buttonStyle(SettingButtonStyle())
                            }
                        }
                    }
                }
            }
        }
        // Typing waits a moment before it asks the server; a newer search replaces an older one.
        .task(id: Listing(search: search, sort: sort)) {
            if phase == .ready {
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            await reload(pages: 1)
        }
        .sheet(item: $editing) { picked in
            ServerUserEditSheet(row: picked.row) { await reload() }
        }
        .sheet(isPresented: $adding) {
            ServerUserAddSheet { await reload() }
        }
        .confirmationDialog("Delete \(ServerUsers.name(deleting ?? .null))?", isPresented: presenting($deleting), presenting: deleting) { row in
            Button("Delete User", role: .destructive) {
                Task { await run(on: row) { try await $0.delete("/api/v1/users/\($1)") } }
            }
        } message: { row in
            Text("\(ServerUsers.name(row))'s account and all of their chats are deleted from the server, and they leave every group. This can't be undone.")
        }
        // Archiving also ends the account's sessions and forgets its connected sign-ins, which Restore doesn't bring back.
        .confirmationDialog("Archive \(ServerUsers.name(archiving ?? .null))?", isPresented: presenting($archiving), presenting: archiving) { row in
            Button("Archive") {
                Task { await run(on: row) { let _: JSONValue = try await $0.post("/api/v1/users/\($1)/archive") } }
            }
        } message: { row in
            Text("\(ServerUsers.name(row)) can't sign in until restored. They are signed out everywhere now, and their connected sign-ins (such as Google or Microsoft) are removed for good.")
        }
        .confirmationDialog("Sign \(ServerUsers.name(revoking ?? .null)) out everywhere?", isPresented: presenting($revoking), presenting: revoking) { row in
            Button("Sign Out Everywhere", role: .destructive) {
                Task { await run(on: row) { let _: JSONValue = try await $0.post("/api/v1/users/\($1)/sessions/revoke") } }
            }
        } message: { row in
            Text("\(ServerUsers.name(row)) is signed out of every browser and app and has to sign in again. This can't be undone.")
        }
    }

    private func presenting(_ item: Binding<JSONValue?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    @ViewBuilder
    private func userRow(_ row: JSONValue) -> some View {
        let id = row["id"]?.string ?? ""
        let actions = ServerUsers.actions(for: row, me: app.user?.id, primaryAdmin: primaryAdmin)
        SettingRow(ServerUsers.name(row), tag: ServerUsers.roleTitle(row["role"]?.string ?? ""), detail: detail(row)) {
            if working == id {
                ProgressView().controlSize(.small)
            } else if !actions.isEmpty {
                Menu {
                    if actions.contains(.changeRole) {
                        Picker("Role", selection: Binding(get: { row["role"]?.string ?? "" },
                                                          set: { role in Task { await update(row, ServerUsers.Change(role: role)) } })) {
                            ForEach(ServerUsers.roles, id: \.self) { Text(ServerUsers.roleTitle($0)).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    if actions.contains(.edit) {
                        Button("Edit…", systemImage: "pencil") { editing = Picked(row: row) }
                    }
                    if actions.contains(.revokeSessions) {
                        Button("Sign Out Everywhere…", systemImage: "rectangle.portrait.and.arrow.right") { revoking = row }
                    }
                    if actions.contains(.archive) {
                        Button("Archive…", systemImage: "archivebox") { archiving = row }
                    }
                    if actions.contains(.restore) {
                        Button("Restore", systemImage: "arrow.uturn.backward") {
                            Task { await run(on: row) { let _: JSONValue = try await $0.post("/api/v1/users/\($1)/restore") } }
                        }
                    }
                    if actions.contains(.delete) {
                        MenuDivider()
                        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = row }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(look.iconFont)
                }
                .menuStyle(.button).buttonStyle(IconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Actions for \(ServerUsers.name(row))")
                .uiTestID("settings.server.users.actions.\(id)")
            }
        }
    }

    private func detail(_ row: JSONValue) -> String {
        var parts: [String] = []
        if row["id"]?.string == app.user?.id { parts.append("You") }
        if let email = row["email"]?.string, !email.isEmpty { parts.append(email) }
        if ServerUsers.isArchived(row) {
            parts.append("Archived, can't sign in")
        } else if let active = row["last_active_at"]?.int, active > 0 {
            parts.append("Active " + Date(serverTime: active).relativeDescription)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Requests

    /// Reads the list again from its first page to the last one shown, so it is what the server holds.
    private func reload(pages wanted: Int? = nil) async {
        guard let api = app.api else { return }
        let count = max(1, wanted ?? pages)
        let search = search, sort = sort
        do {
            var read: [[JSONValue]] = []
            var newTotal = 0
            for page in 1...count {
                let answer: JSONValue = try await api.get("/api/v1/users/", query: ServerUsers.listQuery(search: search, sort: sort, page: page))
                let users = answer["users"]?.array ?? []
                read.append(users)
                newTotal = answer["total"]?.int ?? newTotal
                if users.count < ServerUsers.pageSize { break }
            }
            if primaryAdmin == nil {
                // Who the server protects: asked once, the first account never changes.
                let oldest: JSONValue? = try? await api.get("/api/v1/users/", query: ServerUsers.oldestFirstQuery)
                primaryAdmin = ServerUsers.primaryAdminID(oldest: oldest?["users"]?.array ?? [])
            }
            if Task.isCancelled { return }
            rows = ServerUsers.merged(read)
            total = max(newTotal, rows.count)
            pages = read.count
            phase = .ready
        } catch {
            // A search replaced by a newer one says nothing.
            if Task.isCancelled || (error as? URLError)?.code == .cancelled || error is CancellationError { return }
            let message = ServerConfigStore.message(for: error, saving: false)
            if phase == .ready { notice = message } else { phase = .failed(message) }
        }
    }

    private func loadMore() async {
        loadingMore = true
        defer { loadingMore = false }
        await reload(pages: pages + 1)
    }

    private func update(_ row: JSONValue, _ change: ServerUsers.Change) async {
        guard let body = ServerUsers.updateBody(row: row, change: change) else { return }
        await run(on: row) { let _: JSONValue = try await $0.post("/api/v1/users/\($1)/update", body: body) }
    }

    /// One action on one account, then the list as the server has it, whether it worked or not.
    private func run(on row: JSONValue, _ work: (APIClient, String) async throws -> Void) async {
        guard let api = app.api, let id = row["id"]?.string, working == nil else { return }
        working = id
        defer { working = nil }
        do {
            try await work(api, id)
            notice = nil
        } catch {
            notice = ServerConfigStore.message(for: error, saving: true)
        }
        await reload()
    }
}

/// Name, email and a new password for one account.
private struct ServerUserEditSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let row: JSONValue
    var saved: () async -> Void
    @State private var name: String
    @State private var email: String
    @State private var password = ""
    @State private var saving = false
    @State private var error: String?

    init(row: JSONValue, saved: @escaping () async -> Void) {
        self.row = row
        self.saved = saved
        _name = State(initialValue: row["name"]?.string ?? "")
        _email = State(initialValue: row["email"]?.string ?? "")
    }

    private var change: ServerUsers.Change { ServerUsers.Change(name: name, email: email, password: password) }

    var body: some View {
        SheetContainer("Edit User", width: .small, compact: true,
                       primary: SheetAction(title: "Save", isEnabled: ServerUsers.updateBody(row: row, change: change) != nil, isBusy: saving) {
                           Task { await save() }
                       },
                       error: error, id: "settings.server.user") {
            SheetSection {
                SheetField("Name") { TextField("Name", text: $name) }
                SheetField("Email") {
                    TextField("Email", text: $email).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                        #endif
                }
                // A new password ends every session of the account, so your own is changed in Account, which signs in again.
                if row["id"]?.string != app.user?.id {
                    SheetField("New password", detail: "Leave empty to keep the password they have. A new one signs them out everywhere.") {
                        SecureField("New password", text: $password, prompt: Text("Unchanged")).privacySensitive()
                    }
                }
            }
        }
    }

    private func save() async {
        guard let api = app.api, let id = row["id"]?.string, let body = ServerUsers.updateBody(row: row, change: change) else { return }
        saving = true
        defer { saving = false }
        do {
            let _: JSONValue = try await api.post("/api/v1/users/\(id)/update", body: body)
            password = ""
            await saved()
            dismiss()
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}

/// A new account made by an admin.
private struct ServerUserAddSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var added: () async -> Void
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var role = "user"
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        SheetContainer("Add User", width: .small, compact: true,
                       primary: SheetAction(title: "Add", isEnabled: ServerUsers.canAdd(name: name, email: email, password: password), isBusy: saving) {
                           Task { await add() }
                       },
                       error: error, id: "settings.server.user.add") {
            SheetSection {
                SheetField("Name") { TextField("Name", text: $name, prompt: Text("Required")) }
                SheetField("Email") {
                    TextField("Email", text: $email, prompt: Text("Required")).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.emailAddress)
                        #endif
                }
                SheetField("Password") {
                    SecureField("Password", text: $password, prompt: Text("Required")).privacySensitive()
                }
                SheetField("Role", detail: "A pending account can't use the server until an admin makes it a user.") {
                    Picker("Role", selection: $role) {
                        ForEach(ServerUsers.roles, id: \.self) { Text(ServerUsers.roleTitle($0)).tag($0) }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func add() async {
        guard let api = app.api else { return }
        saving = true
        defer { saving = false }
        do {
            // The answer holds a session of the new account. It is read and dropped, never kept.
            let _: JSONValue = try await api.post("/api/v1/auths/add", body: ServerUsers.addBody(name: name, email: email, password: password, role: role))
            password = ""
            await added()
            dismiss()
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: true)
        }
    }
}
