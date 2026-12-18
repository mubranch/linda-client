import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The sidebar's Automations page, as Open WebUI 0.14.1's: the person's automations (theirs and ones shared
/// with them) with whether each is on, its schedule, its next and last run; one opened shows what it does,
/// its next runs and its run history, with Run Now, Pause or Resume and Delete.
struct AutomationsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var openId: String?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", active = "Active", paused = "Paused"
        var id: String { rawValue }
    }

    private var store: AutomationStore { app.automations }

    private var shown: [AutomationItem] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.items.filter { item in
            (filter == .all || (filter == .active) == item.isActive)
                && (needle.isEmpty || item.name.lowercased().contains(needle)
                    || (item.action.prompt ?? "").lowercased().contains(needle))
        }
    }

    var body: some View {
        Group {
            if let openId, let item = store.item(openId) {
                AutomationDetailView(item: item, back: { self.openId = nil })
                    .id(openId)
            } else {
                list
            }
        }
        .background(Palette.canvas)
        .navigationTitle("Automations")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.refresh(api: app.api) }
        .confirmationDialog("Delete \(store.pendingDelete.flatMap(store.item)?.name ?? "this automation")?",
                            isPresented: Binding(get: { store.pendingDelete != nil }, set: { if !$0 { store.pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let id = store.pendingDelete else { return }
                if openId == id { openId = nil }
                Task { await store.delete(id, api: app.api) }
            }
            .uiTestID("automation.delete.confirm")
        } message: { Text("Its runs go with it. The chats it answered in stay.") }
        .sheet(item: Binding(get: { store.editing }, set: { store.editing = $0 })) { editing in
            AutomationEditor(editing: editing, modelId: app.selectedModelId) { item in
                if editing == .new { openId = item.id }
            }
            .environment(app).environment(look)
        }
        .alert("Automations", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !store.loaded {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40)
                } else if store.unavailable {
                    empty("Automations are turned off", "Your Open WebUI server doesn't let this account use automations.")
                } else if store.items.isEmpty {
                    empty("No automations yet", "Automations run a prompt on a schedule and answer in a chat.")
                } else if shown.isEmpty {
                    empty("No automations found", "Try another search or filter.")
                } else {
                    VStack(spacing: 8) {
                        ForEach(shown) { item in
                            Button { openId = item.id } label: { AutomationRow(item: item, running: store.running.contains(item.id),
                                                                        shared: item.userId != app.user?.id) }
                                .buttonStyle(CardButtonStyle())
                                .contextMenu { AutomationActions(item: item) }
                                .uiTestID("automations.row.\(item.id)")
                        }
                    }
                }
            }
            .frame(maxWidth: PageMetrics.maxWidth, alignment: .leading)
            .padding(.horizontal, compact ? 16 : PageMetrics.horizontalInset)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await store.refresh(api: app.api) }
        #if os(iOS)
        .searchable(text: $query, prompt: "Search automations")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { filterMenu }
            if !store.unavailable { ToolbarItem(placement: .topBarTrailing) { newButton } }
        }
        #else
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .uiTestID("automations.filter")
            }
            ToolbarItem(placement: .primaryAction) {
                ToolbarSearchField(text: $query, prompt: "Search automations")
                    .frame(width: 220)
                    .uiTestID("automations.search")
            }
            if !store.unavailable { ToolbarItem(placement: .primaryAction) { newButton } }
        }
        #endif
    }

    /// New Automation (⇧⌘N), in the toolbar.
    private var newButton: some View {
        Button { store.editing = .new } label: { Label("New Automation", systemImage: "plus") }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .help("New Automation")
            .uiTestID("automations.new")
    }

    #if os(iOS)
    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            Label("Show", systemImage: filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .uiTestID("automations.filter")
    }
    #endif

    private var compact: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "alarm").font(.system(size: 28, weight: .light)).foregroundStyle(Palette.secondaryText)
            Text(title).font(look.uiFont).foregroundStyle(Palette.text)
            Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .uiTestID("automations.empty")
    }
}

/// One automation in the list: on or paused, its name, schedule, and its next and last run.
struct AutomationRow: View {
    @Environment(Look.self) private var look
    let item: AutomationItem
    var running = false
    /// Someone else's, shared with this person.
    var shared = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(item.isActive ? Color.green : Palette.secondaryText.opacity(0.5))
                .frame(width: 8, height: 8)
                .padding(.top, 6)
                .accessibilityLabel(item.isActive ? "Active" : "Paused")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                    if let owner = item.ownerName, shared {
                        Text("Shared by \(owner)").font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                }
                Text(AutomationText.schedule(item)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 3) {
                if running {
                    HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Running") }
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                } else if let next = item.nextRunAt, item.isActive {
                    Text("Next \(AutomationText.when(next))").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                } else {
                    Text(item.isActive ? "Not scheduled" : "Paused").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
                if let run = item.lastRun {
                    HStack(spacing: 4) {
                        Image(systemName: run.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(run.succeeded ? Palette.secondaryText : Color.red)
                        Text("Ran \(run.createdAt.relativeDescription)")
                    }
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Run Now, Pause or Resume, View Last Chat and Delete, for the list's context menu and the detail's ⋯.
struct AutomationActions: View {
    @Environment(AppModel.self) private var app
    let item: AutomationItem

    var body: some View {
        if item.editableHere {
            Button("Edit…", systemImage: "pencil") { app.automations.editing = .edit(item) }
        }
        Button("Run Now", systemImage: "play") { Task { await app.automations.run(item.id, api: app.api) } }
            .disabled(!item.canEdit)
        Button(item.isActive ? "Pause" : "Resume", systemImage: item.isActive ? "pause" : "arrow.clockwise") {
            Task { await app.automations.toggle(item.id, api: app.api) }
        }
        .disabled(!item.canEdit)
        if let chat = item.lastRun?.openableChatId {
            Button("Open Last Chat", systemImage: "bubble.left") { app.selection = .chat(chat) }
        }
        if item.userId == app.user?.id || item.userId.isEmpty {
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { app.automations.pendingDelete = item.id }
                .uiTestID("automation.delete")
        }
    }
}

enum AutomationText {
    static func schedule(_ item: AutomationItem) -> String {
        var parts = item.schedules.map { AutomationSchedule.summary($0) }
        if item.hasWebhook { parts.append("Webhook") }
        return parts.isEmpty ? "Runs when you run it" : parts.joined(separator: " · ")
    }

    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + " at \(time)"
    }

    static func full(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
}
