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
    @State private var filter: Filter = .all
    /// The order of the list, kept between launches: by name A to Z until changed.
    @AppStorage("automations.sort") private var sortField = "name"
    @AppStorage("automations.sortReversed") private var sortReversed = false
    @State private var openId: String?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", active = "Active", paused = "Paused"
        var id: String { rawValue }
    }

    private var store: AutomationStore { app.automations }

    private var shown: [AutomationItem] {
        // The All, Active and Paused tabs pick which automations show, the sort menu their order. No search
        // field (he asked for search deleted here and a sort people can decide; the tabs
        // were removed once and he asked for them back: "add the pickers back to the top").
        PageSort.sorted(store.items.filter { filter == .all || (filter == .active) == $0.isActive }, reversed: sortReversed) {
            switch sortField {
            case "lastRun": .date($0.lastRunAt)
            case "nextRun": .date($0.nextRunAt)
            default: .name($0.name)
            }
        }
    }

    private var sortMenu: some View {
        SortMenu(fields: [.init(id: "name", title: "Name"), .init(id: "lastRun", title: "Last Run", isDate: true),
                          .init(id: "nextRun", title: "Next Run", isDate: true)],
                 field: $sortField, reversed: $sortReversed, testID: "automations.sort")
    }

    var body: some View {
        Group {
            // The one opened from the list, or picked in Spotlight (once the list has it).
            if let openId = store.requestedOpen ?? openId, let item = store.item(openId) {
                AutomationDetailView(item: item, back: { self.openId = nil; store.requestedOpen = nil })
                    .id(openId)
            } else {
                list
            }
        }
        .background(Palette.canvas)
        .pageTitle("Automations")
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
            AutomationEditor(editing: editing, modelId: app.selectedModelId, userId: app.user?.id) { item in
                if case .edit = editing {} else { openId = item.id }
            }
            .environment(app).environment(look)
        }
        .sheet(item: Binding(get: { store.sharing }, set: { store.sharing = $0 })) { item in
            AutomationShareSheet(item: item).environment(app).environment(look)
        }
        // Run Now on a prompt with input variables asks its owner for them first.
        .sheet(item: Binding(get: { store.pendingRun }, set: { store.pendingRun = $0 })) { item in
            PromptVariablesForm(pending: .init(content: item.action.prompt ?? "", variables: item.variables), action: "Run") { values in
                store.pendingRun = nil
                Task { await store.run(item.id, variables: AutomationItem.runVariables(values), api: app.api) }
            } cancel: { store.pendingRun = nil }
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
                    empty("No automations found", "Try another filter.")
                } else {
                    VStack(spacing: 8) {
                        ForEach(shown) { item in
                            Button { store.requestedOpen = nil; openId = item.id } label: { AutomationRow(item: item, running: store.running.contains(item.id),
                                                                        shared: item.userId != app.user?.id) }
                                .buttonStyle(CardButtonStyle())
                                // Beside the row's button, not in it: the switch turns it on or off, the rest opens it.
                                .overlay(alignment: .trailing) { AutomationSwitch(item: item).padding(.trailing, 14) }
                                .iconContextMenu { AutomationActions(item: item) }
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { filterMenu }
            ToolbarItem(placement: .topBarTrailing) { sortMenu }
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
            ToolbarItem(placement: .primaryAction) { sortMenu }
            if !store.unavailable { ToolbarItem(placement: .primaryAction) { newButton } }
        }
        #endif
    }

    /// New Automation (⇧⌘N), in the toolbar.
    private var newButton: some View {
        Button { store.editing = .new } label: { Label("New Automation", systemImage: "plus") }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .help("Create new automation")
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

/// One automation in the list: its name, schedule, and its next and last run. The list adds its switch.
struct AutomationRow: View {
    @Environment(Look.self) private var look
    let item: AutomationItem
    var running = false
    /// Someone else's, shared with this person.
    var shared = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // The name keeps its room: where the row is too narrow for the name beside the run text,
            // the run text moves under the schedule instead of shortening the name to a word.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) { name; schedule }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 3) { nextRun; lastRun }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    name
                    schedule
                    HStack(spacing: 10) { nextRun; lastRun }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineLimit(1)
            // Room for the switch at the row's end: a hidden one, so it is exactly as wide as the system draws it.
            Toggle("", isOn: .constant(false)).labelsHidden().toggleStyle(.switch).hidden().accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var name: some View {
        HStack(spacing: 6) {
            Text(item.name).font(look.uiFont).foregroundStyle(Palette.text)
            if let owner = item.ownerName, shared {
                Text("Shared by \(owner)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private var schedule: some View {
        Text(AutomationText.schedule(item)).font(look.captionFont).foregroundStyle(Palette.secondaryText)
    }

    @ViewBuilder private var nextRun: some View {
        if running {
            HStack(spacing: 5) { ProgressView().controlSize(.mini); Text("Running") }
                .font(look.captionFont).foregroundStyle(Palette.secondaryText)
        } else if let next = item.nextRunAt, item.isActive {
            Text("Next \(AutomationText.when(next))").font(look.captionFont).foregroundStyle(Palette.secondaryText)
        } else if item.isActive {
            Text("Not scheduled").font(look.captionFont).foregroundStyle(Palette.secondaryText)
        } else {
            Text("Paused").font(look.captionFont).foregroundStyle(Palette.secondaryText)
        }
    }

    @ViewBuilder private var lastRun: some View {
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

/// An automation's switch at the end of its row.
struct AutomationSwitch: View {
    @Environment(AppModel.self) private var app
    let item: AutomationItem
    var body: some View {
        Toggle(item.name, isOn: Binding(get: { item.isActive }, set: { _ in Task { await app.automations.toggle(item.id, api: app.api) } }))
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!item.canEdit)
            .help(item.isActive ? "Turn off automation" : "Turn on automation")
            .uiTestID("automations.switch.\(item.id)")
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
        Button(item.isOwner(app.user?.id) && !item.variables.isEmpty ? "Run Now…" : "Run Now", systemImage: "play") {
            Task { await app.automations.requestRun(item, userId: app.user?.id, api: app.api) }
        }
            .disabled(!item.canEdit)
        Button(item.isActive ? "Pause" : "Resume", systemImage: item.isActive ? "pause" : "arrow.clockwise") {
            Task { await app.automations.toggle(item.id, api: app.api) }
        }
        .disabled(!item.canEdit)
        if let chat = item.lastRun?.openableChatId {
            Button("Open Last Chat", systemImage: "bubble.left") { app.selection = .chat(chat) }
        }
        if item.isOwner(app.user?.id), item.editableHere {
            Button("Duplicate…", systemImage: "plus.square.on.square") { app.automations.editing = .duplicate(item) }
        }
        if item.canShare(userId: app.user?.id, role: app.user?.role), app.allows("sharing.automations") {
            Button("Share…", systemImage: "person.badge.plus") { app.automations.sharing = item }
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
