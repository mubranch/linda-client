import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One automation: everything it is set to (its action, triggers and expiry, model, destination, machine),
/// Run Now and Pause or Resume, and its run history, each run opening the chat it answered in.
struct AutomationDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let item: AutomationItem
    let back: () -> Void
    @State private var openRun: String?
    @State private var confirmingNewURL = false

    private var store: AutomationStore { app.automations }
    /// Every run, newest first.
    private var runs: [AutomationRun] {
        (store.runs[item.id] ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                overview
                history
            }
            .frame(maxWidth: PageMetrics.maxWidth, alignment: .leading)
            #if os(iOS)
            .padding(.horizontal, 16)
            #else
            .padding(.horizontal, PageMetrics.horizontalInset)
            #endif
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .toolbar { toolbar }
        .task { await store.load(item.id, api: app.api) }
        .task {
            if item.target.isChannel { await store.loadChannels(api: app.api) }
            if item.machineId != nil, app.machines.isEmpty { await app.reloadTools() }
        }
        .refreshable { await store.load(item.id, api: app.api) }
        .uiTestContainer("automation.detail")
    }

    // MARK: Header

    private var running: Bool { store.running.contains(item.id) }

    /// The name with whether it's on; the actions are in the toolbar.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.name).font(look.titleFont).lineLimit(2)
            Text(item.isActive ? "Active" : "Paused")
                .font(look.captionFont)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background((item.isActive ? Color.green : Palette.secondaryText).opacity(0.15), in: Capsule())
                .foregroundStyle(item.isActive ? Color.green : Palette.secondaryText)
                .uiTestID(item.isActive ? "automation.status.active" : "automation.status.paused")
            Spacer()
        }
    }

    /// Back to the list; Run Now, Pause or Resume and Edit; Open Last Chat, Duplicate, Copy Link and Delete in the ⋯ menu.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: back) { Label("Automations", systemImage: "chevron.left") }
                .help("Go back to all automations")
                .uiTestID("automation.back")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            // Shown only to someone who may run or pause it; a run in progress shows as a spinner in Run's place.
            if item.canEdit {
                if running {
                    ProgressView().controlSize(.small).help("Running").accessibilityLabel("Running")
                } else {
                    Button { Task { await store.requestRun(item, userId: app.user?.id, api: app.api) } } label: { Label("Run Now", systemImage: "play") }
                        .help(item.isOwner(app.user?.id) && !item.variables.isEmpty ? "Fill in its variables and run it now" : "Run automation now")
                        .uiTestID("automation.run")
                }
                Button { Task { await store.toggle(item.id, api: app.api) } } label: {
                    Label(item.isActive ? "Pause" : "Resume", systemImage: item.isActive ? "pause" : "arrow.clockwise")
                }
                .help(item.isActive ? "Pause automation" : "Resume automation")
                .uiTestID("automation.toggle")
            }
            if item.editableHere {
                Button { store.editing = .edit(item) } label: { Label("Edit", systemImage: "pencil") }
                    .help("Edit automation")
                    .uiTestID("automation.edit")
            }
            Menu {
                if let chat = item.lastRun?.openableChatId {
                    Button("Open Last Chat", systemImage: "bubble.left") { app.selection = .chat(chat) }
                }
                if item.isOwner(app.user?.id), item.editableHere {
                    Button("Duplicate…", systemImage: "plus.square.on.square") { store.editing = .duplicate(item) }
                        .uiTestID("automation.duplicate")
                }
                if item.canShare(userId: app.user?.id, role: app.user?.role), app.allows("sharing.automations") {
                    Button("Share…", systemImage: "person.badge.plus") { store.sharing = item }
                        .uiTestID("automation.share.open")
                }
                Button("Copy Link", systemImage: "link") {
                    if let base = app.api?.baseURL { AutomationClipboard.copy(base.appending(path: "/automations/\(item.id)").absoluteString) }
                }
                .uiTestID("automation.copyLink")
                if item.userId == app.user?.id {
                    Divider()
                    Button("Delete…", systemImage: "trash", role: .destructive) { store.pendingDelete = item.id }
                        .uiTestID("automation.delete")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .help("Show more actions")
            .uiTestID("automation.more")
        }
    }

    // MARK: Overview

    /// Everything it is set to, as flat rows split by dividers (the sheets' and Settings' rows), not a card:
    /// its action, its triggers and expiry, its properties, and what the server last did with it.
    @ViewBuilder private var overview: some View {
        VStack(alignment: .leading, spacing: SheetMetrics.sectionGap) {
            SheetSection {
                switch item.action {
                case .prompt(let prompt, _, _):
                    block("Prompt") {
                        Text(prompt).font(look.uiFont).foregroundStyle(Palette.text).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .code:
                    block("Code") {
                        Text(item.code ?? "").textRole(.smallCode).foregroundStyle(Palette.text).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !item.tools.isEmpty { SheetField("Tools") { value(item.tools.joined(separator: ", ")) } }
                case .other:
                    SheetField("Action", detail: "A kind of action Linda can't show. It stays as it is.") { value("Other") }
                }
            }
            SheetSection("Triggers") {
                if item.triggers.isEmpty { SheetField("Runs") { value("Only when you run it") } }
                ForEach(Array(item.triggers.enumerated()), id: \.offset) { _, trigger in
                    switch trigger {
                    case .schedule(let rule):
                        SheetField("Schedule") { value(AutomationSchedule.summary(rule)) }
                    case .webhook(_, let allowGet):
                        webhookRow(allowGet: allowGet)
                    case .other:
                        SheetField("Trigger") { value("One Linda can't show") }
                    }
                }
                if let expires = item.expiresAt { SheetField("Expires") { value(AutomationText.full(expires)) } }
            }
            SheetSection("Properties") {
                SheetField("Status") { value(item.isActive ? "Active" : "Paused") }
                if let model = item.action.modelId { SheetField("Model") { value(app.modelName(model)) } }
                SheetField("Destination") { value(destination) }
                if let shared { SheetField("Shared with") { value(shared) } }
                SheetField("Machine", detail: item.machineDirectory.map { "Working directory: \($0)" }) { value(machine) }
            }
            SheetSection("Runtime") {
                if item.isActive {
                    let upcoming = item.nextRuns.isEmpty ? item.nextRunAt.map { [$0] } ?? [] : Array(item.nextRuns.prefix(3))
                    if upcoming.isEmpty { SheetField("Next run") { value(item.schedules.isEmpty ? "When it's run" : "None left") } }
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { index, date in
                        SheetField(index == 0 ? "Next run" : "Then") { value(AutomationText.full(date)) }
                    }
                } else {
                    SheetField("Next run") { value("Paused") }
                }
                SheetField("Last run") { value((item.lastRun?.createdAt ?? item.lastRunAt).map(AutomationText.full) ?? "Never") }
                if let state = item.state, state != .null, state != .object([:]) {
                    block("State") {
                        Text(Self.pretty(state)).textRole(.smallCode).foregroundStyle(Palette.text).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let dates { Text(dates).font(look.captionFont).foregroundStyle(Palette.secondaryText).uiTestID("automation.dates") }
        }
        .uiTestID("automation.overview")
        .confirmationDialog("Make a new webhook URL?", isPresented: $confirmingNewURL, titleVisibility: .visible) {
            Button("New URL", role: .destructive) { Task { await store.regenerateToken(item.id, api: app.api) } }
                .uiTestID("automation.webhook.regenerate.confirm")
        } message: { Text("The old URL stops working at once.") }
    }

    private func block(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SheetMetrics.rowPadding)
    }

    /// The webhook with its URL: only its owner is sent the URL, and only they copy it or make a new one.
    @ViewBuilder private func webhookRow(allowGet: Bool) -> some View {
        let url = item.webhookURL(base: app.api?.baseURL)
        SheetField("Webhook", detail: url ?? (allowGet ? "Started by a GET or POST request" : "Started by a POST request")) {
            HStack(spacing: 8) {
                if url != nil { value(allowGet ? "GET or POST" : "POST only") }
                if let url {
                    Button("Copy") { AutomationClipboard.copy(url) }.buttonStyle(SettingButtonStyle())
                        .uiTestID("automation.webhook.copy")
                    Button("New URL…") { confirmingNewURL = true }.buttonStyle(SettingButtonStyle())
                        .uiTestID("automation.webhook.regenerate")
                }
            }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.trailing)
    }

    /// Where a run answers, in words.
    private var destination: String {
        let target = item.target
        if target.isChannel {
            let name = target.channelId.flatMap { id in store.channels.first { $0.id == id }?.name }.map { "#" + $0 } ?? "A channel"
            if !target.newChat { return "\(name), in one ongoing thread" }
            return target.replyInThread ? "\(name), a new thread each run" : "\(name), a new message each run"
        }
        let kind = target.newChat ? "A new chat each run" : "One ongoing chat"
        guard let folder = item.folderId, !folder.isEmpty else { return kind }
        return "\(kind), in \(app.folders.first { $0.id == folder }?.name ?? "a folder")"
    }

    /// How many it is shared with, for its owner or an admin (nobody else is told).
    private var shared: String? {
        guard let grants = item.accessGrants else { return nil }
        let share = AutomationShare(grants)
        if share.entries.isEmpty { return "Nobody" }
        let people = share.entries.filter { $0.principal.type == "user" }.count
        let groups = share.entries.count - people
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? one : many)" }
        return [count(people, "person", "people"), count(groups, "group", "groups")].compactMap { $0 }.joined(separator: " and ")
    }

    private var machine: String {
        guard let id = item.machineId else { return "None" }
        return app.machines.first { $0.id == id }?.displayName ?? "One that isn't connected"
    }

    private var dates: String? {
        let parts = [item.createdAt.map { "Created \(AutomationText.full($0))" }, item.updatedAt.map { "Updated \(AutomationText.full($0))" }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func pretty(_ json: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(json)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    // MARK: Runs

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Run history").font(look.sectionFont).foregroundStyle(Palette.secondaryText)
            if store.runs[item.id] == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else if runs.isEmpty {
                Text("No runs yet")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .uiTestID("automation.noRuns")
            } else {
                VStack(spacing: 0) {
                    ForEach(runs) { run in
                        Divider()
                        runRow(run)
                    }
                }
                // Runs come a page at a time: the rest are a click away, down to the first.
                if store.hasEarlierRuns.contains(item.id) {
                    Button("Show Earlier Runs") { Task { await store.loadEarlierRuns(item.id, api: app.api) } }
                        .buttonStyle(SettingButtonStyle())
                        .uiTestID("automation.runs.earlier")
                }
            }
        }
    }

    private func runRow(_ run: AutomationRun) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: run.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(run.succeeded ? Color.green : Color.red)
                Text(AutomationText.full(run.createdAt)).font(look.uiFont)
                Text(run.succeeded ? "Succeeded" : "Failed").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                Spacer()
                if run.error != nil || run.output != nil {
                    Button(openRun == run.id ? "Hide" : "Details") { openRun = openRun == run.id ? nil : run.id }
                        .buttonStyle(SettingButtonStyle())
                }
                if let chat = run.openableChatId {
                    Button("View Chat") { app.selection = .chat(chat) }
                        .buttonStyle(SettingButtonStyle())
                        .uiTestID("automation.run.viewChat")
                }
            }
            if let error = run.error, openRun == run.id || run.output == nil {
                Text(error).font(look.captionFont).foregroundStyle(Color.red).lineLimit(openRun == run.id ? nil : 2)
                    .textSelection(.enabled)
            }
            if openRun == run.id, let output = run.output {
                Text(output).textRole(.smallCode).textSelection(.enabled)
            }
        }
        .padding(.vertical, SheetMetrics.rowPadding)
        .frame(minHeight: SheetMetrics.rowMinHeight)
        .uiTestID("automation.run.\(run.id)")
    }
}
