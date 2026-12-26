import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the editor is for: a new automation, one to change, or a copy of one.
enum AutomationEditing: Identifiable, Hashable {
    case new
    case edit(AutomationItem)
    case duplicate(AutomationItem)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let item): item.id
        case .duplicate(let item): "copy." + item.id
        }
    }
}

/// How often, as a schedule written in words is read (`ScheduleReader`).
enum AutomationRepeat: String, CaseIterable, Identifiable {
    case manual, once, hourly, daily, weekly, monthly, custom
    var id: String { rawValue }
    var frequency: AutomationSchedule.Frequency? {
        switch self {
        case .once: .once
        case .hourly: .hourly
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        default: nil
        }
    }
}

/// One trigger in the editor, of the kinds Open WebUI 0.14.1's Add trigger offers: a repeating schedule, a
/// single run, a rule written out, or a webhook.
struct AutomationTriggerDraft: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case schedule, once, custom, webhook
        var id: String { rawValue }
        var label: String {
            switch self {
            case .schedule: "Schedule"
            case .once: "Once"
            case .custom: "Custom"
            case .webhook: "Webhook"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    /// The fields of a schedule or a single run.
    var schedule: AutomationSchedule
    /// A custom rule as written.
    var customRule = ""
    var allowGet = false
    /// The rule as the server has it, and as these fields wrote it back when it was read: a schedule nobody
    /// touched is sent as stored, so it keeps what the fields don't write (its exact start).
    var stored: String?
    var storedBuilt: String?
    /// A trigger of a kind Linda doesn't know, sent back as it came.
    var other: JSONValue?

    /// A new schedule: daily at `hour`.
    init(kind: Kind = .schedule, hour: Int = 9, start: Date = Date()) {
        self.kind = kind
        schedule = AutomationSchedule(frequency: .daily, hour: hour, minute: 0, start: start)
    }

    /// A stored trigger. A rule without a start shows `fallbackStart` (the day the automation was made).
    init(_ trigger: AutomationTrigger, fallbackStart: Date, calendar: Calendar = .current) {
        schedule = AutomationSchedule(start: fallbackStart)
        switch trigger {
        case .webhook(_, let allowGet):
            kind = .webhook
            self.allowGet = allowGet
        case .other(let json):
            kind = .custom
            other = json
        case .schedule(let rule):
            stored = rule
            if var read = AutomationSchedule(rule: rule, calendar: calendar), Self.hasFields(for: rule, read) {
                if !read.hasStart { read.start = fallbackStart }
                // A monthly rule without a day of the month runs on its start's day.
                if read.frequency == .monthly, AutomationSchedule.parse(rule).parts["BYMONTHDAY"] == nil {
                    read.monthDay = calendar.component(.day, from: read.start)
                }
                kind = read.frequency == .once ? .once : .schedule
                schedule = read
                storedBuilt = built(calendar: calendar)
            } else {
                kind = .custom
                customRule = rule
            }
        }
    }

    /// Whether the fields cover every part of the rule, so changing one writes the same schedule otherwise.
    /// An hour on an hourly rule, a day of the month on one that isn't monthly, or weekdays on a monthly one
    /// have no field: those stay custom rules.
    private static func hasFields(for rule: String, _ read: AutomationSchedule) -> Bool {
        if read.frequency == .once { return true }
        let parts = AutomationSchedule.parse(rule).parts
        if read.frequency == .hourly, parts["BYHOUR"] != nil { return false }
        if read.frequency != .monthly, parts["BYMONTHDAY"] != nil { return false }
        if read.frequency == .monthly, !read.days.isEmpty { return false }
        return true
    }

    /// The rule the fields write now.
    private func built(calendar: Calendar) -> String {
        var schedule = schedule
        if kind == .once {
            schedule.frequency = .once
            schedule.hasStart = true
        } else if schedule.frequency == .once {
            schedule.frequency = .daily
        }
        if schedule.frequency == .monthly { schedule.days = [] }
        return schedule.rule(calendar: calendar)
    }

    /// The rule to send; nil for a webhook or an empty custom rule.
    func rule(calendar: Calendar = .current) -> String? {
        switch kind {
        case .webhook: return nil
        case .custom:
            let rule = customRule.trimmingCharacters(in: .whitespacesAndNewlines)
            return rule.isEmpty ? nil : rule
        case .schedule, .once:
            let rule = built(calendar: calendar)
            return rule == storedBuilt ? stored ?? rule : rule
        }
    }

    func trigger(calendar: Calendar = .current) -> AutomationTrigger? {
        if let other { return .other(other) }
        if kind == .webhook { return .webhook(token: nil, allowGet: allowGet) }
        return rule(calendar: calendar).map(AutomationTrigger.schedule)
    }

    /// Changes what kind of trigger it is, keeping what carries over: a custom rule starts as the schedule it
    /// was, a single run starts a few minutes from now unless its day and time are still ahead.
    mutating func setKind(_ new: Kind, now: Date = Date(), calendar: Calendar = .current) {
        guard new != kind, other == nil else { return }
        if new == .custom, kind == .schedule || kind == .once { customRule = built(calendar: calendar) }
        if new == .once {
            let at = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: schedule.start) ?? now
            if at <= now {
                let soon = now.addingTimeInterval(5 * 60)
                schedule.start = soon
                schedule.hour = calendar.component(.hour, from: soon)
                schedule.minute = calendar.component(.minute, from: soon)
            }
        }
        if new == .schedule {
            if schedule.frequency == .once { schedule.frequency = .daily }
            if kind == .custom || kind == .webhook { schedule.hasStart = true }
        }
        kind = new
    }

    /// The trigger in words, under its fields.
    func summary(calendar: Calendar = .current) -> String {
        switch kind {
        case .webhook:
            return allowGet ? "A GET or POST request to its URL starts a run." : "A POST request to its URL starts a run."
        case .custom:
            if other != nil { return "A trigger Linda can't show. It stays as it is." }
            guard let rule = rule(calendar: calendar) else { return "An iCalendar rule, such as RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0." }
            let words = AutomationSchedule.summary(rule, calendar: calendar)
            return words.hasPrefix("Custom:") ? "Runs as this iCalendar rule says." : words
        case .schedule, .once:
            return AutomationSchedule.summary(built(calendar: calendar), calendar: calendar)
        }
    }
}

/// Where the server's refusal belongs in the editor, and what it says in plain words.
struct AutomationProblem: Equatable {
    enum Field: Equatable { case general, action, triggers, expires, model, destination, machine }
    var field: Field
    var text: String

    /// Open WebUI 0.14.1's answers to `/create` and `/{id}/update`, by their text.
    init(status: Int, message: String, form: AutomationForm) {
        let lower = message.lowercased()
        func number(after prefix: String) -> Int? {
            guard let range = lower.range(of: prefix) else { return nil }
            return Int(lower[range.upperBound...].prefix { $0.isNumber })
        }
        if lower.hasPrefix("schedule too frequent") {
            field = .triggers
            if let seconds = number(after: "minimum interval is ") {
                text = "This server doesn't allow runs closer together than \(Self.duration(seconds)). Pick a longer gap."
            } else {
                text = "This server doesn't allow runs that close together. Pick a longer gap."
            }
        } else if lower.hasPrefix("invalid rrule") {
            field = .triggers
            let reason = message.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            text = "The server can't read one of the schedules" + (reason.isEmpty ? "." : " (\(reason)).")
        } else if lower.contains("no future occurrences") {
            field = .triggers
            text = "One of the schedules has no runs left. Pick a later date or time."
        } else if lower.contains("count requires") {
            field = .triggers
            text = "A custom rule with COUNT needs a DTSTART line with its start, such as DTSTART:20270101T090000."
        } else if lower.contains("took too long to evaluate") {
            field = .triggers
            text = "A custom rule took the server too long to work out. Make it simpler."
        } else if lower.contains("at most one webhook") {
            field = .triggers
            text = "An automation can have only one webhook."
        } else if lower.contains("expiry time is in the past") {
            field = .expires
            text = "That expiry time has already passed."
        } else if lower.contains("expires before it first runs") {
            field = .expires
            text = "It would expire before its first run. Pick a later expiry or an earlier schedule."
        } else if lower.hasPrefix("automation limit reached") {
            field = .general
            text = number(after: "(").map { "You have this server's limit of \($0) automations. Delete one to make another." }
                ?? "You have as many automations as this server allows."
        } else if lower.contains("select a machine for the agent") {
            field = .machine
            text = "This model is an agent on a machine. Choose its machine."
        } else if lower.contains("machine is unavailable") {
            field = .machine
            text = "The server can't reach this machine for the automation. Choose another, or None."
        } else if lower.contains("requires a chat destination") || lower.contains("require a chat destination") {
            field = .destination
            text = "This machine or model can only answer in a chat, not a channel."
        } else if lower.contains("agent model is unavailable") {
            field = .model
            text = "This model isn't offered by the machine chosen below. Choose another model or machine."
        } else if lower.contains("call_tool") || lower.contains("yield") || lower.hasPrefix("no tool ") || lower.contains("syntax")
                    || (status == 400 && form.actionKind == .code && !lower.contains("rrule")) {
            field = .action
            text = message
        } else if status == 404, form.isChannel {
            field = .destination
            text = "The server couldn't find that channel, or channels are turned off."
        } else if status == 404, form.folderId?.isEmpty == false {
            field = .destination
            text = "The server couldn't find that folder, or you can't add to it."
        } else if status == 403, form.isChannel {
            field = .destination
            text = "You can't post in that channel."
        } else if status == 403, form.triggers.contains(where: { if case .webhook = $0 { true } else { false } }) {
            field = .triggers
            text = "This server doesn't let you use webhooks. Remove the webhook, or ask an admin to turn them on."
        } else if status == 403 {
            field = .general
            text = "This server doesn't let you change automations."
        } else {
            field = .general
            text = message.isEmpty ? "The server didn't save it." : message
        }
    }

    static func duration(_ seconds: Int) -> String {
        func unit(_ count: Int, _ name: String) -> String { "\(count) \(name)\(count == 1 ? "" : "s")" }
        if seconds % 86400 == 0 { return unit(seconds / 86400, "day") }
        if seconds % 3600 == 0 { return unit(seconds / 3600, "hour") }
        if seconds % 60 == 0 { return unit(seconds / 60, "minute") }
        return unit(seconds, "second")
    }
}

/// The editor's state, kept apart from the view so tests can check what it sends.
struct AutomationDraft: Equatable {
    var form: AutomationForm
    var triggers: [AutomationTriggerDraft]
    var expires: Bool
    /// Its owner changes everything; someone it's shared with for writing only its name, its schedules and
    /// whether it's on (the server keeps the rest as the owner set it).
    var isOwner = true

    init(_ item: AutomationItem?, modelId: String, now: Date = Date(), calendar: Calendar = .current, userId: String? = nil,
         copy: Bool = false) {
        if let item {
            form = AutomationForm(item)
            let fallback = item.createdAt ?? now
            triggers = item.triggers.map { AutomationTriggerDraft($0, fallbackStart: fallback, calendar: calendar) }
            if copy {
                form.name = item.name + " (Copy)"
                // A schedule copied as it is keeps its start; a single run that has passed would be refused.
            } else {
                isOwner = item.isOwner(userId)
            }
        } else {
            form = AutomationForm()
            form.modelId = modelId
            // A new one starts daily at the next hour.
            let hour = (calendar.component(.hour, from: now) + 1) % 24
            triggers = [AutomationTriggerDraft(hour: hour, start: now)]
        }
        expires = form.expiresAt != nil
    }

    var hasWebhook: Bool { triggers.contains { $0.kind == .webhook } }

    /// The kinds a trigger's menu offers: one webhook at most, where the server allows them and only to the owner.
    func kinds(for trigger: AutomationTriggerDraft, webhooksAllowed: Bool) -> [AutomationTriggerDraft.Kind] {
        AutomationTriggerDraft.Kind.allCases.filter { kind in
            kind != .webhook || trigger.kind == .webhook || (isOwner && webhooksAllowed && !hasWebhook)
        }
    }

    /// The first schedule or single run, for a schedule written in words; one is added when there is none.
    mutating func setSchedule(_ repeats: AutomationRepeat, _ schedule: AutomationSchedule) -> AutomationTriggerDraft.ID {
        let index: Int
        if let first = triggers.firstIndex(where: { $0.kind == .schedule || $0.kind == .once }) {
            index = first
        } else {
            triggers.insert(AutomationTriggerDraft(), at: 0)
            index = 0
        }
        triggers[index].kind = repeats == .once ? .once : .schedule
        triggers[index].schedule = schedule
        return triggers[index].id
    }

    /// The form as it goes to the server, with its triggers.
    func finished(calendar: Calendar = .current) -> AutomationForm {
        var form = form
        form.triggers = triggers.compactMap { $0.trigger(calendar: calendar) }
        if !expires { form.expiresAt = nil } else if form.expiresAt == nil { form.expiresAt = Date().addingTimeInterval(30 * 86400) }
        return form
    }

    /// What is still missing, in words; nil when it can be saved.
    var missing: String? {
        if let missing = form.missing { return missing }
        if triggers.contains(where: { $0.kind == .custom && $0.other == nil && $0.rule() == nil }) { return "Write the custom schedule's rule." }
        return nil
    }

    var canSave: Bool { missing == nil }
}

/// Where a run answers, as the destination menu lists it.
private enum AutomationDestination: Hashable {
    case chat
    case folder(String)
    case channel(String)
}

/// The sheet for a new automation or changing one, with everything Open WebUI's own editor sets: its name,
/// its action (a prompt or code), its triggers (schedules, single runs, custom rules and a webhook) and when
/// it expires, whether it's on, its model, where it answers and the machine it can use.
struct AutomationEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    let editing: AutomationEditing
    var saved: (AutomationItem) -> Void = { _ in }
    @State private var draft: AutomationDraft
    @State private var saving = false
    @State private var problem: AutomationProblem?
    /// The schedule in the person's words, what the model made of it, and what it couldn't.
    @State private var when = ""
    @State private var readWhen = ""
    @State private var reading = false
    @State private var unclear: String?
    /// The trigger as the words last set it: changing it by hand afterwards clears the words.
    @State private var fromWords: AutomationTriggerDraft?
    @FocusState private var whenFocused: Bool
    /// Models an agent on the chosen machine offers, and the channels a run can post in.
    @State private var agentModels: [AutomationAgentModel] = []
    @State private var channels: [AutomationChannel] = []

    init(editing: AutomationEditing, modelId: String, userId: String? = nil, saved: @escaping (AutomationItem) -> Void = { _ in }) {
        self.editing = editing
        self.saved = saved
        switch editing {
        case .new: _draft = State(initialValue: AutomationDraft(nil, modelId: modelId))
        case .edit(let item): _draft = State(initialValue: AutomationDraft(item, modelId: modelId, userId: userId))
        case .duplicate(let item): _draft = State(initialValue: AutomationDraft(item, modelId: modelId, copy: true))
        }
    }

    /// The automation being changed; nil for a new one or a copy.
    private var original: AutomationItem? { if case .edit(let item) = editing { item } else { nil } }
    private var owner: Bool { draft.isOwner }
    private var title: String {
        switch editing {
        case .new: "New Automation"
        case .edit: "Edit Automation"
        case .duplicate: "Duplicate Automation"
        }
    }
    private var webhooksAllowed: Bool { app.config?.feature("enable_automation_webhooks") ?? false }

    /// A native grouped form: labelled rows in sections, Cancel and Create as the sheet's own actions.
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.form.name, prompt: Text("Morning briefing"))
                        .uiTestID("automation.form.name")
                } footer: {
                    if !owner, let name = original?.ownerName {
                        Text("Shared by \(name). You can change its name, its schedules and whether it's on.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                actionSection
                triggersHeader
                ForEach($draft.triggers) { $trigger in triggerSection($trigger) }
                Section {
                    Button("Add Trigger", systemImage: "plus") {
                        draft.triggers.append(AutomationTriggerDraft(hour: draft.triggers.last?.schedule.hour ?? 9))
                    }
                    .uiTestID("automation.form.addTrigger")
                    Group {
                        Toggle("Expires", isOn: $draft.expires).uiTestID("automation.form.expires")
                        if draft.expires {
                            DatePicker("Expires on", selection: Binding(get: { draft.form.expiresAt ?? Date().addingTimeInterval(30 * 86400) },
                                                                        set: { draft.form.expiresAt = $0 }))
                                .uiTestID("automation.form.expiresOn")
                        }
                    }
                    .disabled(!owner)
                    problemText(.expires)
                } footer: {
                    if draft.expires { Text("It never runs after this.").frame(maxWidth: .infinity, alignment: .leading) }
                }
                propertiesSection
                if let problem, problem.field == .general {
                    Section {
                        Label(problem.text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                            .uiTestID("automation.form.error")
                    }
                }
            }
            .formStyle(.grouped)
            .onChange(of: whenFocused) { _, focused in if !focused { Task { await readWords() } } }
            .onChange(of: draft.triggers) { _, triggers in
                guard let fromWords, triggers.first(where: { $0.id == fromWords.id }) != fromWords else { return }
                when = ""; readWhen = ""; self.fromWords = nil; unclear = nil
            }
            .task(id: AgentContext(machine: draft.form.machineId, directory: draft.form.machineDirectory, chat: !draft.form.isChannel)) {
                await loadAgentModels()
            }
            .task {
                if app.machines.isEmpty { await app.reloadTools() }
                if app.config?.feature("enable_channels") == true || draft.form.isChannel, let api = app.api {
                    channels = (try? await api.automationChannels()) ?? []
                }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }.uiTestID("automation.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(original == nil ? "Create" : "Save") { Task { await save() } }
                        .disabled(!draft.canSave || saving)
                        .help(draft.missing ?? (original == nil ? "Create automation" : "Save changes"))
                        .uiTestID("automation.form.save")
                }
            }
        }
        #if os(macOS)
        .frame(width: 500)
        .frame(minHeight: 460, idealHeight: 640)
        #endif
        .uiTestID("automation.form")
    }

    // MARK: Action

    /// What a run does: a prompt for the model, or code the server runs first.
    private var actionSection: some View {
        Section {
            Picker("Action", selection: $draft.form.actionKind) {
                ForEach(AutomationForm.ActionKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .uiTestID("automation.form.action")
            switch draft.form.actionKind {
            case .prompt:
                TextField("Prompt", text: $draft.form.prompt, prompt: Text("What should it ask each time?"), axis: .vertical)
                    .lineLimit(3...8)
                    .uiTestID("automation.form.prompt")
            case .code:
                TextEditor(text: $draft.form.code)
                    .textRole(.code)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .frame(minHeight: 140)
                    .accessibilityLabel("Code")
                    .uiTestID("automation.form.code")
            }
            problemText(.action)
        } footer: {
            if draft.form.actionKind == .code {
                Text("Python the server runs on every trigger, without a model. A prompt it returns goes to the model below; its tools are worked out when you save.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .disabled(!owner)
    }

    // MARK: Triggers

    /// The Triggers heading, with a schedule in words and what goes for all of them.
    private var triggersHeader: some View {
        Section {
            LabeledContent("When") {
                HStack(spacing: 6) {
                    TextField("When", text: $when, prompt: Text("Weekdays at 8 AM"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .focused($whenFocused)
                        .onSubmit { Task { await readWords() } }
                        .uiTestID("automation.form.when")
                    if reading { ProgressView().controlSize(.mini) }
                }
            }
            if let unclear {
                Text(unclear).textRole(.small).foregroundStyle(.orange).uiTestID("automation.form.unclear")
            }
            problemText(.triggers)
        } header: {
            Text("Triggers")
        } footer: {
            if draft.triggers.isEmpty {
                Text("Without a trigger it runs only when you press Run Now.").frame(maxWidth: .infinity, alignment: .leading)
                    .uiTestID("automation.form.manual")
            }
        }
    }

    /// One trigger: its kind, that kind's fields, and Remove.
    private func triggerSection(_ trigger: Binding<AutomationTriggerDraft>) -> some View {
        let value = trigger.wrappedValue
        let index = draft.triggers.firstIndex { $0.id == value.id } ?? 0
        return Section {
            Picker("Trigger", selection: Binding(get: { value.kind }, set: { trigger.wrappedValue.setKind($0) })) {
                ForEach(draft.kinds(for: value, webhooksAllowed: webhooksAllowed)) { Text($0.label).tag($0) }
            }
            .disabled(value.other != nil)
            .uiTestID("automation.form.trigger.\(index).kind")
            switch value.kind {
            case .schedule: scheduleFields(trigger, index: index)
            case .once:
                DatePicker("Date", selection: trigger.schedule.start, in: Calendar.current.startOfDay(for: Date())...,
                           displayedComponents: .date)
                timePicker(trigger)
            case .custom:
                if value.other == nil {
                    TextField("Rule", text: trigger.customRule, prompt: Text("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0"), axis: .vertical)
                        .textRole(.code)
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .uiTestID("automation.form.trigger.\(index).rule")
                }
            case .webhook:
                if let url = original?.webhookURL(base: app.api?.baseURL) {
                    LabeledContent("URL") {
                        HStack(spacing: 8) {
                            Text(url).textRole(.smallCode).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Button("Copy") { AutomationClipboard.copy(url) }.uiTestID("automation.form.webhook.copy")
                        }
                    }
                } else {
                    LabeledContent("URL") { Text("Appears once saved").foregroundStyle(.secondary) }
                }
                Toggle("Allow GET", isOn: trigger.allowGet).uiTestID("automation.form.webhook.get")
            }
            Button("Remove Trigger", systemImage: "minus.circle", role: .destructive) {
                draft.triggers.removeAll { $0.id == value.id }
            }
            .uiTestID("automation.form.trigger.\(index).remove")
        } footer: {
            Text(value.summary()).frame(maxWidth: .infinity, alignment: .leading)
                .uiTestID("automation.form.trigger.\(index).summary")
        }
        // Someone it's shared with changes its schedules, not its webhook.
        .disabled(value.kind == .webhook && !owner)
    }

    /// Starting on a date, every so many hours, days, weeks or months, on chosen days (or a day of the
    /// month), at a time.
    @ViewBuilder private func scheduleFields(_ trigger: Binding<AutomationTriggerDraft>, index: Int) -> some View {
        let schedule = trigger.wrappedValue.schedule
        DatePicker("Starting", selection: Binding(get: { schedule.start }, set: {
            trigger.wrappedValue.schedule.start = $0
            trigger.wrappedValue.schedule.hasStart = true
        }), displayedComponents: .date)
        .uiTestID("automation.form.trigger.\(index).start")
        LabeledContent("Every") {
            HStack(spacing: 6) {
                TextField("Every", value: Binding(get: { schedule.interval }, set: { trigger.wrappedValue.schedule.interval = min(999, max(1, $0)) }),
                          format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .uiTestID("automation.form.trigger.\(index).interval")
                Stepper("Every", value: trigger.schedule.interval, in: 1...999).labelsHidden()
                Picker("Unit", selection: Binding(get: { schedule.frequency == .once ? .daily : schedule.frequency },
                                                 set: { trigger.wrappedValue.schedule.frequency = $0 })) {
                    ForEach([AutomationSchedule.Frequency.hourly, .daily, .weekly, .monthly], id: \.self) {
                        Text($0.unit(schedule.interval)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .uiTestID("automation.form.trigger.\(index).unit")
            }
        }
        if schedule.frequency == .monthly {
            LabeledContent("On day") {
                Stepper("\(schedule.monthDay)", value: trigger.schedule.monthDay, in: 1...31)
            }
        } else {
            LabeledContent("On") {
                HStack(spacing: 4) {
                    ForEach(AutomationSchedule.weekdays, id: \.self) { day in
                        Toggle(String(AutomationSchedule.dayName(day).prefix(2)),
                               isOn: Binding(get: { schedule.activeDays().contains(day) }, set: { _ in trigger.wrappedValue.schedule.toggleDay(day) }))
                            .toggleStyle(.button)
                            .accessibilityLabel(AutomationSchedule.dayName(day))
                            .uiTestID("automation.form.day.\(day)")
                    }
                }
            }
        }
        if schedule.frequency == .hourly {
            LabeledContent("Minutes past the hour") {
                Stepper(":" + String(format: "%02d", schedule.minute), value: trigger.schedule.minute, in: 0...59)
            }
        } else {
            timePicker(trigger)
        }
    }

    private func timePicker(_ trigger: Binding<AutomationTriggerDraft>) -> some View {
        DatePicker("Time", selection: Binding(get: {
            let schedule = trigger.wrappedValue.schedule
            return Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            trigger.wrappedValue.schedule.hour = parts.hour ?? 9
            trigger.wrappedValue.schedule.minute = parts.minute ?? 0
        }), displayedComponents: .hourAndMinute)
        .uiTestID("automation.form.time")
    }

    /// Sets the first schedule from the words in When, read by the automation's own model. The fields can always be
    /// set by hand, so nothing here is needed to save.
    private func readWords() async {
        let words = when.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words != readWhen, !reading else { return }
        readWhen = words
        unclear = nil
        guard !words.isEmpty, let api = app.api else { return }
        reading = true
        defer { reading = false }
        do {
            let model = draft.form.modelId.isEmpty ? app.selectedModelId : draft.form.modelId
            switch try await ScheduleReader.ask(words, model: model, api: api) {
            case .schedule(let repeats, let schedule):
                let id = draft.setSchedule(repeats, schedule)
                fromWords = draft.triggers.first { $0.id == id }
            case .unclear(let reason):
                unclear = reason
            }
        } catch {
            unclear = "Couldn't reach the model. Set the schedule below."
            readWhen = ""
        }
    }

    // MARK: Properties

    /// Whether it's on, its model, where it answers, and its machine.
    private var propertiesSection: some View {
        Section("Properties") {
            Toggle("Active", isOn: $draft.form.isActive).uiTestID("automation.form.active")
            Group {
                Picker("Model", selection: $draft.form.modelId) {
                    if !app.models.contains(where: { $0.id == draft.form.modelId }),
                       !agentModels.contains(where: { $0.id == draft.form.modelId }) {
                        Text(draft.form.modelId.isEmpty ? "Choose a model" : draft.form.modelId).tag(draft.form.modelId)
                    }
                    ForEach(app.models) { Text($0.name).tag($0.id) }
                    if !agentModels.isEmpty {
                        Section("Agents on the machine") {
                            ForEach(agentModels) { Text($0.name).tag($0.id) }
                        }
                    }
                }
                .uiTestID("automation.form.model")
                problemText(.model)

                Picker("Destination", selection: destination) {
                    Text("Chat").tag(AutomationDestination.chat)
                    if !folders.isEmpty {
                        Section("Folders") {
                            ForEach(folders, id: \.id) { Text($0.name).tag(AutomationDestination.folder($0.id)) }
                        }
                    }
                    if !channelChoices.isEmpty {
                        Section("Channels") {
                            ForEach(channelChoices) { Text("#" + $0.name).tag(AutomationDestination.channel($0.id)) }
                        }
                    }
                }
                .uiTestID("automation.form.destination")
                Toggle(draft.form.isChannel ? "New thread each run" : "New chat each run", isOn: $draft.form.newChatEachRun)
                    .uiTestID("automation.form.target")
                if draft.form.isChannel {
                    // An ongoing thread always replies in it.
                    Toggle("Reply in thread", isOn: Binding(get: { !draft.form.newChatEachRun || draft.form.replyInThread },
                                                            set: { draft.form.replyInThread = $0 }))
                        .disabled(!draft.form.newChatEachRun)
                        .uiTestID("automation.form.replyInThread")
                }
                problemText(.destination)

                Picker("Machine", selection: $draft.form.machineId) {
                    Text("None").tag("")
                    if !draft.form.machineId.isEmpty, !app.machines.contains(where: { $0.id == draft.form.machineId }) {
                        Text("A machine that isn't connected").tag(draft.form.machineId)
                    }
                    ForEach(app.machines) { Text($0.displayName).tag($0.id) }
                }
                .uiTestID("automation.form.machine")
                if !draft.form.machineId.isEmpty {
                    TextField("Working directory", text: $draft.form.machineDirectory, prompt: Text("The machine's own"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .uiTestID("automation.form.directory")
                }
                problemText(.machine)
            }
            .disabled(!owner)
        }
    }

    /// The folders a run's chats can go in (those this person may add to), each with the folders it sits in,
    /// and the one it is in now even when that can't be chosen again.
    private var folders: [(id: String, name: String)] {
        let byId = Dictionary(app.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func path(_ folder: ChatFolder) -> String {
            var names = [folder.name]
            var seen: Set<String> = [folder.id]
            var current = folder
            while let parent = current.parentId.flatMap({ byId[$0] }), seen.insert(parent.id).inserted {
                names.insert(parent.name, at: 0)
                current = parent
            }
            return names.joined(separator: " / ")
        }
        var list = app.folders.filter(\.writeAccess).map { (id: $0.id, name: path($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let current = draft.form.folderId, !current.isEmpty, !list.contains(where: { $0.id == current }) {
            list.insert((id: current, name: byId[current].map(path) ?? "A folder you can't see"), at: 0)
        }
        return list
    }

    private var channelChoices: [AutomationChannel] {
        var list = channels
        if draft.form.isChannel, !draft.form.channelId.isEmpty, !list.contains(where: { $0.id == draft.form.channelId }) {
            list.insert(AutomationChannel(id: draft.form.channelId, name: "Channel"), at: 0)
        }
        return list
    }

    private var destination: Binding<AutomationDestination> {
        Binding(get: {
            if draft.form.isChannel { return .channel(draft.form.channelId) }
            if let folder = draft.form.folderId, !folder.isEmpty { return .folder(folder) }
            return .chat
        }, set: { new in
            switch new {
            case .chat: draft.form.isChannel = false; draft.form.channelId = ""; draft.form.folderId = nil
            case .folder(let id): draft.form.isChannel = false; draft.form.channelId = ""; draft.form.folderId = id
            case .channel(let id): draft.form.isChannel = true; draft.form.channelId = id; draft.form.folderId = nil
            }
        })
    }

    private struct AgentContext: Hashable {
        var machine: String
        var directory: String
        var chat: Bool
    }

    /// Agent models depend on the machine: asked again when it, its directory or the destination changes. Only
    /// the owner picks the model, and an agent answers in a chat.
    private func loadAgentModels() async {
        agentModels = []
        let machine = draft.form.machineId
        guard !machine.isEmpty, !draft.form.isChannel, owner, let api = app.api else { return }
        // Typing a directory asks once it settles.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let directory = draft.form.machineDirectory.trimmingCharacters(in: .whitespaces)
        if let models = try? await api.automationModels(machine: machine, directory: directory, automation: original?.id), !Task.isCancelled {
            agentModels = models
        }
    }

    /// The server's refusal, under the setting it is about.
    @ViewBuilder private func problemText(_ field: AutomationProblem.Field) -> some View {
        if let problem, problem.field == field {
            Label(problem.text, systemImage: "exclamationmark.triangle")
                .textRole(.small)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .uiTestID("automation.form.error")
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        problem = nil
        let form = draft.finished()
        do {
            let item: AutomationItem?
            if let original {
                item = try await app.automations.update(original.id, form, api: app.api)
            } else {
                item = try await app.automations.create(form, api: app.api)
            }
            if let item { saved(item) }
            dismiss()
        } catch let failure as APIError {
            problem = AutomationProblem(status: failure.status, message: failure.message, form: form)
        } catch {
            problem = AutomationProblem(status: 0, message: error.localizedDescription, form: form)
        }
    }
}

extension AutomationSchedule.Frequency {
    /// The unit of "every N …".
    func unit(_ count: Int) -> String {
        let name = switch self {
        case .hourly: "hour"
        case .daily, .once: "day"
        case .weekly: "week"
        case .monthly: "month"
        }
        return count == 1 ? name : name + "s"
    }
}

enum AutomationClipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
