import SwiftUI

/// A person's notification targets: webhook addresses outside Open WebUI that the server tells about that
/// person's events. They belong to the signed-in account, admin or not; the server offers them only with
/// `enable_user_webhooks` on, and to a non-admin only with the `features.webhooks` permission.
///
/// Open WebUI 0.14.1 knows one kind of target, `webhook`, whose `config` holds its `url`. The list never
/// gives the address back: it answers `config.url_masked` (the host and the address's last four characters)
/// in its place. So the editor shows the masked address and takes a new one only when one is typed; an
/// update sends just what changed, and the server keeps the rest, the address included.
nonisolated struct NotificationTarget: Identifiable, Hashable, Sendable {
    var id: String
    var enabled: Bool
    var events: [String]
    /// When the server sends: `away` (only while the person isn't using Open WebUI) or `always`.
    var delivery: String
    var isDefault: Bool
    /// The address as the list shows it, with its path hidden. Never the address itself.
    var maskedAddress: String
}

nonisolated struct NotificationEvent: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var detail: String?
}

nonisolated enum NotificationTargets {
    nonisolated static let root = "/api/v1/notifications"
    nonisolated static let targetsPath = root + "/targets"
    /// The only kind of target the server takes.
    nonisolated static let kind = "webhook"
    /// The delivery a target has when none is stored, as the server reads it.
    nonisolated static let defaultDelivery = "away"
    nonisolated static let deliveries: [(String, String)] = [("away", "Only while I'm away"), ("always", "Always")]

    nonisolated static func path(_ id: String, _ rest: String...) -> String {
        ([targetsPath, id] + rest).joined(separator: "/")
    }

    /// The targets of the list answer, `{"targets": [...]}`. The default one carries `is_default`.
    nonisolated static func rows(from answer: JSONValue) -> [NotificationTarget] {
        (answer["targets"]?.array ?? []).compactMap { entry in
            guard let id = entry["id"]?.string, !id.isEmpty else { return nil }
            let delivery = entry["delivery"]?.string ?? ""
            return NotificationTarget(id: id, enabled: entry["enabled"]?.bool ?? true,
                                      events: entry["events"]?.array?.compactMap(\.string) ?? [],
                                      delivery: delivery.isEmpty ? defaultDelivery : delivery,
                                      isDefault: entry["is_default"]?.bool ?? false,
                                      maskedAddress: entry["config"]?["url_masked"]?.string ?? "")
        }
    }

    /// The events a target can be told about, from `{"events": [{"event", "label", "description"}]}`.
    nonisolated static func events(from answer: JSONValue) -> [NotificationEvent] {
        (answer["events"]?.array ?? []).compactMap { entry in
            guard let id = entry["event"]?.string, !id.isEmpty else { return nil }
            let label = entry["label"]?.string ?? "", description = entry["description"]?.string ?? ""
            return NotificationEvent(id: id, title: label.isEmpty ? readable(id) : label,
                                     detail: description.isEmpty ? nil : description)
        }
    }

    /// `chat.response_completed` as "Chat response completed".
    nonisolated static func readable(_ name: String) -> String {
        let words = name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: ":", with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// A target's name in the list: where it sends to, by host. The server names a target only by an ID it
    /// makes from that host, so two to one host are told apart by the ID.
    nonisolated static func title(of target: NotificationTarget) -> String {
        guard let host = URLComponents(string: target.maskedAddress)?.host, !host.isEmpty else { return "Webhook \(target.id)" }
        let made = host.lowercased().replacingOccurrences(of: ".", with: "-")
        return target.id == made ? "Webhook to \(host)" : "Webhook to \(host) (\(target.id))"
    }

    nonisolated static func detail(of target: NotificationTarget, events catalog: [NotificationEvent]) -> String {
        var parts: [String] = []
        if target.events.isEmpty {
            parts.append("No events chosen")
        } else if target.events.count <= 2 {
            parts.append(target.events.map { id in catalog.first { $0.id == id }?.title ?? readable(id) }.joined(separator: ", "))
        } else {
            parts.append("\(target.events.count) events")
        }
        if target.delivery == "always" { parts.append("Also while you're here") }
        if !target.enabled { parts.append("Turned off") }
        return parts.joined(separator: " · ")
    }

    /// The events with one switched: the others keep their order, including ones the catalog doesn't list.
    nonisolated static func events(_ events: [String], setting id: String, on: Bool) -> [String] {
        if on { return events.contains(id) ? events : events + [id] }
        return events.filter { $0 != id }
    }

    /// Why a typed address can't be sent; nil when it can. The server reads an address with three dots in
    /// it as the masked one coming back and silently keeps the old address, so that is refused here.
    nonisolated static func addressProblem(_ address: String, isNew: Bool) -> String? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty { return isNew ? "Type the address the server should send to." : nil }
        if address.contains("...") { return "Type the whole address: the server ignores one with “...” in it." }
        let scheme = URLComponents(string: address)?.scheme?.lowercased()
        if scheme != "http" && scheme != "https" { return "The address has to start with https:// or http://." }
        return nil
    }

    /// What a new target sends. The server makes its ID from the address's host.
    nonisolated static func createBody(address: String, enabled: Bool, events: [String], delivery: String) -> JSONValue {
        .object(["type": .string(kind), "enabled": .bool(enabled), "events": .array(events.map { .string($0) }),
                 "delivery": .string(delivery),
                 "config": .object(["url": .string(address.trimmingCharacters(in: .whitespacesAndNewlines))])])
    }

    /// What an update sends: only what was changed, as the server keeps whatever a form leaves out. A new
    /// address goes as `config.url`, which the server puts onto the config it holds; none typed keeps the
    /// address.
    nonisolated static func changes(to target: NotificationTarget, address: String, enabled: Bool, events: [String],
                                    delivery: String) -> JSONValue {
        var body: [String: JSONValue] = [:]
        if enabled != target.enabled { body["enabled"] = .bool(enabled) }
        if events != target.events { body["events"] = .array(events.map { .string($0) }) }
        if delivery != target.delivery { body["delivery"] = .string(delivery) }
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty { body["config"] = .object(["url": .string(address)]) }
        return .object(body)
    }

    /// What a failed request says. The server answers 404 while notification targets are turned off.
    nonisolated static func failure(_ doing: String, _ error: Error) -> String {
        if let api = error as? APIError {
            if api.status == 404 { return "Couldn't \(doing): this server has notification targets turned off, or the target is gone." }
            if api.status == 403 { return "Couldn't \(doing): your account isn't allowed to use notification targets." }
            if api.status == 400 { return "Couldn't \(doing): \(api.message)." }
        }
        return ServerListText.failure(doing, error)
    }
}

/// Notification targets of the signed-in account.
struct NotificationTargetsPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private enum Phase: Equatable { case loading, ready, failed(String) }

    private struct Editing: Identifiable {
        let id = UUID()
        /// nil: a new target.
        var target: NotificationTarget?
    }

    @State private var phase: Phase = .loading
    @State private var targets: [NotificationTarget] = []
    @State private var events: [NotificationEvent] = []
    @State private var editing: Editing?
    @State private var removing: NotificationTarget?
    @State private var busy: String?
    @State private var error: String?
    @State private var done: String?

    var body: some View {
        SettingsPage {
            switch phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading from the server…").font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Text(message).font(look.settingsFont).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    Button("Try Again") { Task { await load() } }.buttonStyle(SettingButtonStyle())
                }
            case .ready:
                ServerPaneMessages(error: $error, done: done)
                list
            }
        }
        .task { await load() }
        .sheet(item: $editing) { item in
            NotificationTargetEditor(target: item.target, events: events) { message in
                done = message
                Task { await load() }
            }
        }
        .confirmationDialog("Remove \(removing.map { NotificationTargets.title(of: $0) } ?? "this target")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let target = removing { Task { await remove(target) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The server stops sending your notifications there. This can't be undone.")
        }
    }

    private var list: some View {
        SettingsGroup("Notification targets") {
            ForEach(targets) { target in
                SettingRow(NotificationTargets.title(of: target), tag: target.isDefault ? "Default" : nil,
                           detail: NotificationTargets.detail(of: target, events: events)) {
                    HStack(spacing: 8) {
                        if busy == target.id { ProgressView().controlSize(.small) }
                        Button("Edit…") { editing = Editing(target: target) }.buttonStyle(SettingButtonStyle())
                        Menu("More") {
                            Button("Send Test") { Task { await test(target) } }
                            if !target.isDefault { Button("Make Default") { Task { await makeDefault(target) } } }
                            Divider()
                            Button("Remove…", role: .destructive) { removing = target }
                        }
                        .fixedSize()
                        .disabled(busy != nil)
                    }
                }
            }
            SettingRow("New target", detail: "A webhook address outside Open WebUI that the server tells about your events.") {
                Button("Add…") { editing = Editing(target: nil) }
                    .buttonStyle(SettingButtonStyle())
                    .uiTestID("settings.notificationTargets.add")
            }
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        do {
            let answer: JSONValue = try await api.get(NotificationTargets.targetsPath, reportsUnauthorized: false)
            targets = NotificationTargets.rows(from: answer)
            phase = .ready
        } catch {
            let message = NotificationTargets.failure("load your notification targets", error)
            if phase != .ready { phase = .failed(message) } else { self.error = message }
            return
        }
        // Without the catalog the editor still works: events are typed by name.
        if let catalog: JSONValue = try? await api.get(NotificationTargets.root + "/events", reportsUnauthorized: false) {
            events = NotificationTargets.events(from: catalog)
        }
    }

    private func work(on target: NotificationTarget, doing: String, _ body: (APIClient) async throws -> String) async {
        guard let api = app.api else { return }
        busy = target.id
        defer { busy = nil }
        do {
            done = try await body(api)
            error = nil
            await load()
        } catch {
            self.error = NotificationTargets.failure(doing, error)
        }
    }

    private func test(_ target: NotificationTarget) async {
        let name = NotificationTargets.title(of: target)
        await work(on: target, doing: "send a test to \(name)") { api in
            // The server answers `{"ok": true}` once the address took the test, and refuses with 400 otherwise.
            _ = try await api.adminSend(try api.adminRequest("POST", NotificationTargets.path(target.id, "test")))
            return "Sent a test to \(name)."
        }
    }

    private func makeDefault(_ target: NotificationTarget) async {
        let name = NotificationTargets.title(of: target)
        await work(on: target, doing: "make \(name) the default") { api in
            _ = try await api.adminSend(try api.adminRequest("PUT", NotificationTargets.path(target.id, "default")))
            return "\(name) is the default target."
        }
    }

    private func remove(_ target: NotificationTarget) async {
        let name = NotificationTargets.title(of: target)
        await work(on: target, doing: "remove \(name)") { api in
            try await api.delete(NotificationTargets.path(target.id))
            return "Removed \(name)."
        }
    }
}

/// One target being made or edited. Save sends it to the server at once.
private struct NotificationTargetEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let target: NotificationTarget?
    let catalog: [NotificationEvent]
    /// Called with what to say once the server took it.
    let saved: (String) -> Void

    /// A new address. Left empty for a target the server has, its address stays.
    @State private var address = ""
    @State private var enabled: Bool
    @State private var events: [String]
    @State private var eventNames: String
    @State private var delivery: String
    @State private var saving = false
    @State private var error: String?

    init(target: NotificationTarget?, events catalog: [NotificationEvent], saved: @escaping (String) -> Void) {
        self.target = target
        self.catalog = catalog
        self.saved = saved
        _enabled = State(initialValue: target?.enabled ?? true)
        _events = State(initialValue: target?.events ?? [])
        _eventNames = State(initialValue: (target?.events ?? []).joined(separator: ", "))
        _delivery = State(initialValue: target?.delivery ?? NotificationTargets.defaultDelivery)
    }

    private var isNew: Bool { target == nil }
    private var chosenEvents: [String] {
        catalog.isEmpty ? (ConfigFieldText.list(eventNames).array?.compactMap(\.string) ?? []) : events
    }
    private var addressDetail: String {
        guard let target else { return "Where the server posts a message for each event." }
        let held = target.maskedAddress.isEmpty ? "The server doesn't show the address it holds."
                                                : "The server holds \(target.maskedAddress) and doesn't show the rest."
        return held + " Leave this empty to keep it."
    }

    var body: some View {
        SheetContainer(isNew ? "New Notification Target" : "Edit Notification Target", width: .form,
                       primary: SheetAction(title: "Save", isEnabled: !saving && (!isNew || !address.isEmpty), isBusy: saving) {
                           Task { await save() }
                       },
                       error: error, id: "notificationTarget.edit") {
            SheetSection {
                // A webhook's address often carries its key.
                SheetField(isNew ? "Address" : "New address", detail: addressDetail) {
                    TextField("Address", text: $address, prompt: Text("https://…")).serverEntry(url: true).privacySensitive()
                }
                SheetField("Send notifications here", detail: "Off keeps the target without sending anything to it.") {
                    Toggle("Send notifications here", isOn: $enabled).toggleStyle(.switch)
                }
                SheetField("When", detail: "Away: only while you don't have Open WebUI open.") {
                    Picker("When", selection: $delivery) {
                        ServerChoices(list: NotificationTargets.deliveries, current: delivery)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SheetSection("Notify about") {
                if catalog.isEmpty {
                    SheetField("Events", detail: "Event names, with commas between them.") {
                        TextField("Events", text: $eventNames, prompt: Text("None")).serverEntry()
                    }
                } else {
                    ForEach(catalog) { event in
                        SheetField(event.title, detail: event.detail) {
                            Toggle(event.title, isOn: Binding(get: { events.contains(event.id) },
                                                              set: { events = NotificationTargets.events(events, setting: event.id, on: $0) }))
                                .toggleStyle(.switch)
                        }
                    }
                }
            }
        }
    }

    private func save() async {
        guard let api = app.api else { return }
        if let problem = NotificationTargets.addressProblem(address, isNew: isNew) {
            error = problem
            return
        }
        saving = true
        defer { saving = false }
        do {
            if let target {
                let body = NotificationTargets.changes(to: target, address: address, enabled: enabled, events: chosenEvents,
                                                       delivery: delivery)
                if body.object?.isEmpty == false {
                    _ = try await api.adminSend(try api.adminRequest("PUT", NotificationTargets.path(target.id), json: body))
                }
                saved("Saved the target.")
            } else {
                let body = NotificationTargets.createBody(address: address, enabled: enabled, events: chosenEvents, delivery: delivery)
                let _: JSONValue = try await api.post(NotificationTargets.targetsPath, body: body)
                saved("Added the target.")
            }
            dismiss()
        } catch {
            let message = NotificationTargets.failure(isNew ? "add the target" : "save the target", error)
            // An answer may repeat what was sent.
            self.error = ServerListText.hiding(address.trimmingCharacters(in: .whitespacesAndNewlines), in: message)
        }
    }
}
