import SwiftUI

/// What the editor is for: a new automation, or one to change.
enum AutomationEditing: Identifiable, Hashable {
    case new
    case edit(AutomationItem)
    var id: String { if case .edit(let item) = self { item.id } else { "new" } }
}

/// How often, as the editor's schedule picker offers it: by hand, the web editor's kinds, or a rule it
/// can't show (kept as written).
enum AutomationRepeat: String, CaseIterable, Identifiable {
    case manual, once, hourly, daily, weekly, monthly, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .manual: "Only when run"
        case .once: "Once"
        case .hourly: "Hourly"
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .custom: "Custom (set on the web)"
        }
    }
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

/// The editor's state, kept apart from the view so tests can check what it sends.
struct AutomationDraft: Equatable {
    var form: AutomationForm
    var repeats: AutomationRepeat
    var schedule: AutomationSchedule
    /// The rule as it was, for a custom one the editor leaves alone.
    var customRule: String?
    var expires: Bool

    init(_ item: AutomationItem?, modelId: String, now: Date = Date(), calendar: Calendar = .current) {
        if let item {
            form = AutomationForm(item)
        } else {
            form = AutomationForm()
            form.modelId = modelId
        }
        expires = form.expiresAt != nil
        let rule = form.schedule
        if let rule {
            if var read = AutomationSchedule(rule: rule, calendar: calendar), let frequency = read.frequency.repeatKind,
               Self.hasFields(for: rule, read) {
                // A weekly rule without days runs on its start's weekday: show that day.
                if read.frequency == .weekly, read.days.isEmpty {
                    read.days = [AutomationSchedule.weekdays[(calendar.component(.weekday, from: read.start) + 5) % 7]]
                }
                // A monthly one without a day of the month runs on its start's day.
                if read.frequency == .monthly, AutomationSchedule.parse(rule).parts["BYMONTHDAY"] == nil {
                    read.monthDay = calendar.component(.day, from: read.start)
                }
                schedule = read
                repeats = frequency
            } else {
                schedule = AutomationSchedule(start: now)
                repeats = .custom
                customRule = rule
            }
        } else if item == nil {
            // A new one starts daily at the next hour, as the web editor does.
            let hour = (calendar.component(.hour, from: now) + 1) % 24
            schedule = AutomationSchedule(frequency: .daily, hour: hour, minute: 0, start: now)
            repeats = .daily
        } else {
            schedule = AutomationSchedule(start: now)
            repeats = .manual
        }
    }

    /// Whether the editor has a field for every part of the rule, so saving it writes the same schedule.
    /// Days on a daily, hourly or monthly rule, an hour on an hourly one, or a day of the month on one that
    /// isn't monthly have none: those stay custom.
    private static func hasFields(for rule: String, _ read: AutomationSchedule) -> Bool {
        if read.frequency != .weekly, !read.days.isEmpty { return false }
        let parts = AutomationSchedule.parse(rule).parts
        if read.frequency == .hourly, parts["BYHOUR"] != nil { return false }
        if read.frequency != .monthly, parts["BYMONTHDAY"] != nil { return false }
        return true
    }

    /// The form as it goes to the server, with the schedule picked.
    func finished(calendar: Calendar = .current) -> AutomationForm {
        var form = form
        switch repeats {
        case .manual: form.schedule = nil
        case .custom: form.schedule = customRule
        default:
            var schedule = schedule
            schedule.frequency = repeats.frequency ?? .daily
            if schedule.frequency == .weekly, schedule.days.isEmpty {
                schedule.days = [AutomationSchedule.weekdays[(calendar.component(.weekday, from: schedule.start) + 5) % 7]]
            }
            if schedule.frequency != .weekly { schedule.days = [] }
            form.schedule = schedule.rule(calendar: calendar)
        }
        if !expires { form.expiresAt = nil } else if form.expiresAt == nil { form.expiresAt = Date().addingTimeInterval(30 * 86400) }
        return form
    }

    var canSave: Bool {
        form.isComplete && !(repeats == .weekly && schedule.days.isEmpty)
    }
}

private extension AutomationSchedule.Frequency {
    var repeatKind: AutomationRepeat? {
        switch self {
        case .once: .once
        case .hourly: .hourly
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        }
    }
}

/// The sheet for a new automation or changing one: name, prompt, model, where it answers, its schedule
/// (as Open WebUI's schedule editor offers it), when it expires, and whether it's on.
struct AutomationEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    let editing: AutomationEditing
    var saved: (AutomationItem) -> Void = { _ in }
    @State private var draft: AutomationDraft
    @State private var saving = false
    @State private var error: String?

    init(editing: AutomationEditing, modelId: String, saved: @escaping (AutomationItem) -> Void = { _ in }) {
        self.editing = editing
        self.saved = saved
        if case .edit(let item) = editing {
            _draft = State(initialValue: AutomationDraft(item, modelId: modelId))
        } else {
            _draft = State(initialValue: AutomationDraft(nil, modelId: modelId))
        }
    }

    private var isNew: Bool { editing == .new }
    private var isChannel: Bool {
        if case .edit(let item) = editing, case .prompt(_, _, let target) = item.action { return target.isChannel }
        return false
    }

    var body: some View {
        SheetContainer(isNew ? "New Automation" : "Edit Automation", width: .form,
                       primary: SheetAction(title: isNew ? "Create" : "Save", isEnabled: draft.canSave, isBusy: saving) {
                           Task { await save() }
                       },
                       error: error, id: "automation.form") {
            SheetSection {
                SheetField("Name") {
                    TextField("Name", text: $draft.form.name, prompt: Text("Morning briefing"))
                        .uiTestID("automation.form.name")
                }
                SheetTextArea(label: "Prompt", text: $draft.form.prompt, placeholder: "What should it ask each time?")
                    .uiTestID("automation.form.prompt")
                SheetField("Model") {
                    Picker("Model", selection: $draft.form.modelId) {
                        if !app.models.contains(where: { $0.id == draft.form.modelId }) {
                            Text(draft.form.modelId.isEmpty ? "Choose a model" : draft.form.modelId).tag(draft.form.modelId)
                        }
                        ForEach(app.models) { Text($0.name).tag($0.id) }
                    }
                    .fixedSize()
                    .uiTestID("automation.form.model")
                }
                SheetField(isChannel ? "Each run" : "Answers in") {
                    Picker(isChannel ? "Each run" : "Answers in", selection: $draft.form.newChatEachRun) {
                        Text(isChannel ? "Starts a new thread" : "A new chat each run").tag(true)
                        Text(isChannel ? "Answers in one thread" : "One ongoing chat").tag(false)
                    }
                    .fixedSize()
                    .uiTestID("automation.form.target")
                }
            }
            SheetSection("Schedule") {
                SheetField("Repeats", detail: summary) {
                    Picker("Repeats", selection: $draft.repeats) {
                        ForEach(AutomationRepeat.allCases.filter { $0 != .custom || draft.customRule != nil }) {
                            Text($0.label).tag($0)
                        }
                    }
                    .fixedSize()
                    .uiTestID("automation.form.repeats")
                }
                scheduleFields
            }
            SheetSection {
                SheetField("Expires") {
                    Toggle("Expires", isOn: $draft.expires).toggleStyle(.switch).uiTestID("automation.form.expires")
                }
                if draft.expires {
                    SheetField("Expires on") {
                        DatePicker("Expires on", selection: Binding(get: { draft.form.expiresAt ?? Date().addingTimeInterval(30 * 86400) },
                                                                    set: { draft.form.expiresAt = $0 }),
                                   in: Date()...)
                    }
                }
                SheetField("Active") {
                    Toggle("Active", isOn: $draft.form.isActive).toggleStyle(.switch).uiTestID("automation.form.active")
                }
            }
        }
    }

    /// The schedule in words, under Repeats.
    private var summary: String {
        switch draft.repeats {
        case .manual: "Runs only when you press Run Now."
        case .custom: AutomationSchedule.summary(draft.customRule ?? "")
        default: AutomationSchedule.summary(draft.finished().schedule ?? "")
        }
    }

    @ViewBuilder private var scheduleFields: some View {
        switch draft.repeats {
        case .once:
            SheetField("Date") {
                DatePicker("Date", selection: $draft.schedule.start, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
            }
            timePicker
        case .hourly:
            SheetStepper("Every", value: $draft.schedule.interval, in: 1...23) { $0 == 1 ? "hour" : "\($0) hours" }
            SheetStepper("Minutes past the hour", value: $draft.schedule.minute, in: 0...59, step: 5) { ":" + String(format: "%02d", $0) }
        case .daily:
            SheetStepper("Every", value: $draft.schedule.interval, in: 1...30) { $0 == 1 ? "day" : "\($0) days" }
            timePicker
        case .weekly:
            SheetField("On") {
                HStack(spacing: 4) {
                    ForEach(AutomationSchedule.weekdays, id: \.self) { day in
                        let on = draft.schedule.days.contains(day)
                        Button(String(AutomationSchedule.dayName(day).prefix(2))) {
                            if on { draft.schedule.days.removeAll { $0 == day } } else { draft.schedule.days.append(day) }
                            draft.schedule.days = AutomationSchedule.sorted(draft.schedule.days)
                        }
                        .buttonStyle(IconButtonStyle(isOn: on))
                        .uiTestID("automation.form.day.\(day)")
                    }
                }
            }
            timePicker
        case .monthly:
            SheetStepper("Day of the month", value: $draft.schedule.monthDay, in: 1...31) { "\($0)" }
            timePicker
        case .custom, .manual:
            EmptyView()
        }
    }

    private var timePicker: some View {
        SheetField("Time") {
            DatePicker("Time", selection: Binding(get: {
                Calendar.current.date(bySettingHour: draft.schedule.hour, minute: draft.schedule.minute, second: 0, of: Date()) ?? Date()
            }, set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.schedule.hour = parts.hour ?? 9
                draft.schedule.minute = parts.minute ?? 0
            }), displayedComponents: .hourAndMinute)
            .uiTestID("automation.form.time")
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let form = draft.finished()
        do {
            let item: AutomationItem?
            if case .edit(let original) = editing {
                item = try await app.automations.update(original.id, form, api: app.api)
            } else {
                item = try await app.automations.create(form, api: app.api)
            }
            if let item { saved(item) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
