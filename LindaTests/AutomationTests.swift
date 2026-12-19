import Foundation
import Testing
@testable import Linda

/// Automations as Open WebUI 0.14.1 serves them, their schedules in words and as the RRULEs its editor
/// writes, and which runs Linda tells about and when it looks again in the background.
struct AutomationTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let en = Locale(identifier: "en_US")

    private func item(_ id: String, active: Bool = true, next: Double? = nil, run: String? = nil, runAt: Double = 1_700_000_000) -> AutomationItem {
        var json: [String: JSONValue] = [
            "id": .string(id), "user_id": .string("u"), "name": .string("Daily brief " + id), "is_active": .bool(active),
            "data": .object(["triggers": .array([.object(["type": .string("schedule"), "rrule": .string("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0")])]),
                             "action": .object(["type": .string("prompt"), "prompt": .string("Summarize"), "model_id": .string("m")])]),
            "created_at": .number(1.7e18), "updated_at": .number(1.7e18),
        ]
        if let next { json["next_run_at"] = .number(next * 1e9) }
        if let run {
            json["last_run"] = .object(["id": .string(run), "automation_id": .string(id), "status": .string("success"),
                                        "chat_id": .string("c-" + run), "created_at": .number(runAt * 1e9)])
        }
        return AutomationItem(json: .object(json))!
    }

    // MARK: Decoding

    @Test func decodesAnAutomationWithItsRunsAndKeepsItsData() throws {
        let json = try JSONValue.parse(Data("""
        {"id":"a1","user_id":"u","folder_id":"f","name":"Morning news","is_active":false,
         "last_run_at":1765000000000000000,"next_run_at":1765090000000000000,"expires_at":null,
         "data":{"triggers":[{"type":"schedule","rrule":"DTSTART:20261218T090000\\nRRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=0"},
                             {"type":"webhook","token":null,"allow_get":true}],
                 "action":{"type":"prompt","prompt":"News?","model_id":"gpt","machine":{"server_id":"m1"},
                           "target":{"type":"chat","new_chat":false,"chat_id":"c9"}}},
         "meta":{"x":1},"created_at":1,"updated_at":2,
         "last_run":{"id":"r1","automation_id":"a1","chat_id":"c9","status":"error","error":"Model gone","created_at":1765000000000000000},
         "next_runs":[1765090000000000000,1765176400000000000],"write_access":true,"user":{"name":"Mustafa"}}
        """.utf8))
        let item = try #require(AutomationItem(json: json))
        #expect(item.name == "Morning news" && !item.isActive && item.folderId == "f")
        #expect(item.nextRunAt == Date(timeIntervalSince1970: 1_765_090_000))
        #expect(item.expiresAt == nil && item.nextRuns.count == 2 && item.ownerName == "Mustafa")
        #expect(item.schedules.count == 1 && item.hasWebhook)
        #expect(item.action == .prompt(prompt: "News?", modelId: "gpt", target: { var t = AutomationTarget(newChat: false); t.isChannel = false; return t }()))
        let run = try #require(item.lastRun)
        #expect(!run.succeeded && run.error == "Model gone" && run.openableChatId == "c9")
        #expect(item.editableHere)

        // An edit keeps the webhook, the machine and the folder, and replaces the prompt and the schedule.
        var form = AutomationForm(item)
        #expect(form.prompt == "News?" && !form.newChatEachRun && form.schedule?.contains("BYDAY=MO,FR") == true)
        form.prompt = "Headlines?"
        form.schedule = AutomationSchedule(frequency: .daily, hour: 7).rule(calendar: utc)
        let body = form.json
        #expect(body["folder_id"]?.string == "f" && body["meta"]?["x"]?.int == 1)
        #expect(body["data"]?["action"]?["prompt"]?.string == "Headlines?")
        #expect(body["data"]?["action"]?["machine"]?["server_id"]?.string == "m1")
        #expect(body["data"]?["action"]?["target"]?["new_chat"]?.bool == false)
        let triggers = body["data"]?["triggers"]?.array ?? []
        #expect(triggers.map { $0["type"]?.string } == ["schedule", "webhook"])
        #expect(triggers[0]["rrule"]?.string?.contains("FREQ=DAILY;BYHOUR=7") == true)
    }

    /// The web's editor keeps several schedule triggers; an edit here changes the first and keeps the rest.
    @Test func anEditKeepsTheOtherSchedules() throws {
        let json = try JSONValue.parse(Data(#"{"id":"a","name":"Twice","is_active":true,"data":{"triggers":[{"type":"schedule","rrule":"DTSTART:20261201T080000Z\nRRULE:FREQ=DAILY"},{"type":"webhook"},{"type":"schedule","rrule":"DTSTART:20261201T180000Z\nRRULE:FREQ=DAILY"}],"action":{"type":"prompt","prompt":"P","model_id":"m","target":{"type":"chat","new_chat":true}}}}"#.utf8))
        let item = try #require(AutomationItem(json: json))
        var form = AutomationForm(item)
        form.schedule = "DTSTART:20261201T070000Z\nRRULE:FREQ=DAILY"
        let triggers = form.json["data"]?["triggers"]?.array ?? []
        #expect(triggers.map { $0["type"]?.string } == ["schedule", "webhook", "schedule"])
        #expect(triggers.compactMap { $0["rrule"]?.string } == ["DTSTART:20261201T070000Z\nRRULE:FREQ=DAILY", "DTSTART:20261201T180000Z\nRRULE:FREQ=DAILY"])
        // Run by hand only: no schedule is left to run it, the other triggers stay.
        form.schedule = nil
        #expect((form.json["data"]?["triggers"]?.array ?? []).map { $0["type"]?.string } == ["webhook"])
    }

    @Test func aListPageAndRunsDecode() throws {
        let page = try JSONValue.parse(Data(#"{"items":[{"id":"a","name":"A","is_active":true,"data":{"triggers":[],"action":{"type":"code","code":"x","model_id":"m"}}},{"name":"no id"}],"total":2}"#.utf8))
        let items = AutomationItem.list(from: page)
        #expect(items.map(\.id) == ["a"])
        #expect(items[0].action == .code(modelId: "m") && !items[0].editableHere && items[0].schedules.isEmpty)
        let run = AutomationRun(json: try JSONValue.parse(Data(#"{"id":"r","automation_id":"a","chat_id":"channel:x","status":"success","created_at":1765000000000000000}"#.utf8)))
        #expect(run?.succeeded == true && run?.openableChatId == nil)
        let result = AutomationResult(json: try JSONValue.parse(Data(#"{"name":"A","status":"success","chat_id":"c","created_at":1765000000,"content":"Hi"}"#.utf8)))
        #expect(result.succeeded == true && result.content == "Hi")
    }

    @Test func aNewAutomationRunsByHandWithoutASchedule() {
        var form = AutomationForm()
        #expect(!form.isComplete)
        form.name = "UITest"; form.prompt = "Say hi"; form.modelId = "m"
        #expect(form.isComplete)
        #expect(form.json["data"]?["triggers"]?.array?.isEmpty == true)
        #expect(form.json["data"]?["action"]?["target"]?["new_chat"]?.bool == true)
        #expect(form.json["expires_at"]?.isNull == true)
    }

    // MARK: Schedules

    @Test func schedulesAreWrittenAsTheWebEditorWritesThem() {
        let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
        var once = AutomationSchedule(frequency: .once, hour: 9, minute: 5, start: start)
        #expect(once.rule(calendar: utc) == "DTSTART:20261218T090500\nRRULE:FREQ=DAILY;COUNT=1")
        once.frequency = .weekly; once.days = ["FR", "MO"]
        #expect(once.rule(calendar: utc) == "DTSTART:20261218T090500\nRRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=5")
        var hourly = AutomationSchedule(frequency: .hourly, minute: 15, start: start)
        hourly.interval = 2
        #expect(hourly.rule(calendar: utc) == "DTSTART:20261218T001500\nRRULE:FREQ=HOURLY;INTERVAL=2;BYMINUTE=15")
        var monthly = AutomationSchedule(frequency: .monthly, hour: 8, start: start)
        monthly.monthDay = 3
        #expect(monthly.rule(calendar: utc) == "DTSTART:20261218T080000\nRRULE:FREQ=MONTHLY;BYMONTHDAY=3;BYHOUR=8;BYMINUTE=0")
        // Read back as written.
        for schedule in [once, hourly, monthly] {
            #expect(AutomationSchedule(rule: schedule.rule(calendar: utc), calendar: utc)?.rule(calendar: utc) == schedule.rule(calendar: utc))
        }
        // One this editor can't show stays a custom rule.
        #expect(AutomationSchedule(rule: "RRULE:FREQ=DAILY;BYHOUR=9,17", calendar: utc) == nil)
        #expect(AutomationSchedule(rule: "RRULE:FREQ=MONTHLY;BYDAY=MO;BYSETPOS=1", calendar: utc) == nil)
    }

    @Test func schedulesReadInWords() {
        func words(_ rule: String) -> String {
            AutomationSchedule.summary(rule, calendar: utc, locale: en).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        #expect(words("RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0") == "Every day at 9:00 AM")
        #expect(words("DTSTART:20261218T083000\nRRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=8;BYMINUTE=30") == "Weekdays at 8:30 AM")
        #expect(words("RRULE:FREQ=WEEKLY;BYDAY=FR,MO;BYHOUR=17;BYMINUTE=0") == "Every Monday and Friday at 5:00 PM")
        #expect(words("RRULE:FREQ=HOURLY;INTERVAL=2;BYMINUTE=15") == "Every 2 hours at :15")
        #expect(words("RRULE:FREQ=DAILY;BYDAY=SA,SU;BYHOUR=10;BYMINUTE=0") == "Weekends at 10:00 AM")
        #expect(words("RRULE:FREQ=MONTHLY;BYMONTHDAY=1;BYHOUR=9;BYMINUTE=0") == "Every month on the 1st at 9:00 AM")
        #expect(words("DTSTART:20261218T090000\nRRULE:FREQ=DAILY;COUNT=1") == "Once on Dec 18, 2026 at 9:00 AM")
        #expect(words("RRULE:FREQ=DAILY;BYHOUR=9,17") == "Custom: RRULE:FREQ=DAILY;BYHOUR=9,17")
    }

    // MARK: Telling about runs

    @Test func onlyRunsAfterTheFirstLookAreAnnounced() {
        // First look: everything is marked, nothing announced.
        let first = AutomationAnnouncer.newRuns(in: [item("a", run: "r1"), item("b"), item("c", run: "r3")], marks: [:])
        #expect(first.runs.isEmpty && first.marks == ["a": "r1", "b": "", "c": "r3"])
        // Later: a new run of a and b's first run (b was seen with none), c unchanged; oldest first.
        let later = AutomationAnnouncer.newRuns(in: [item("a", run: "r2", runAt: 1_765_000_200), item("b", run: "r9", runAt: 1_765_000_100), item("c", run: "r3")],
                                                marks: first.marks)
        #expect(later.runs.map(\.run.id) == ["r9", "r2"])
        #expect(later.marks == ["a": "r2", "b": "r9", "c": "r3"])
        // Nothing new: nothing announced.
        #expect(AutomationAnnouncer.newRuns(in: [item("a", run: "r2")], marks: later.marks).runs.isEmpty)
    }

    @Test func notificationsAreOnlyForLindaInTheBackgroundWithBothSwitchesOn() {
        #expect(AutomationAnnouncer.shouldNotify(frontmost: false, notificationsOn: true, automationsOn: true))
        #expect(!AutomationAnnouncer.shouldNotify(frontmost: true, notificationsOn: true, automationsOn: true))
        #expect(!AutomationAnnouncer.shouldNotify(frontmost: false, notificationsOn: false, automationsOn: true))
        #expect(!AutomationAnnouncer.shouldNotify(frontmost: false, notificationsOn: true, automationsOn: false))
    }

    @Test func aNotificationSaysWhatTheRunAnswered() {
        let ok = AutomationAnnouncer.notice(name: "Daily brief", succeeded: true, content: "\n**Three** things today.\nMore below.",
                                            error: nil, chatId: "c")
        #expect(ok == .init(title: "Daily brief", body: "Finished: Three things today.", chatId: "c"))
        #expect(AutomationAnnouncer.notice(name: "", succeeded: true, content: nil, error: nil, chatId: nil).body == "Finished")
        let failed = AutomationAnnouncer.notice(name: "Daily brief", succeeded: false, content: nil, error: "Model not found\ntrace", chatId: nil)
        #expect(failed.body == "Failed: Model not found")
        let long = AutomationAnnouncer.notice(name: "A", succeeded: true, content: String(repeating: "x", count: 400), error: nil, chatId: nil)
        #expect(long.body.count == "Finished: ".count + 180)
    }

    @Test func theNextBackgroundCheckFollowsTheEarliestActiveRun() {
        let base: Double = 1_765_000_000
        let now = Date(timeIntervalSince1970: base)
        let soon = item("a", next: base + 60)            // in a minute: no sooner than 15 minutes
        let later = item("b", next: base + 3600)
        let paused = item("c", active: false, next: base + 1200)
        #expect(AutomationAnnouncer.nextCheck(for: [later, paused], now: now)!.timeIntervalSince1970 == base + 3660)
        #expect(AutomationAnnouncer.nextCheck(for: [later, soon], now: now) == now.addingTimeInterval(15 * 60))
        #expect(AutomationAnnouncer.nextCheck(for: [paused, item("d")], now: now) == nil)
    }

    // MARK: Editor

    @Test func aNewAutomationStartsDailyAtTheNextHourWithTheOpenModel() {
        let now = Date(timeIntervalSince1970: 1_765_000_000)  // 05:46 UTC, Dec 6 2025
        let draft = AutomationDraft(nil, modelId: "m", now: now, calendar: utc)
        #expect(draft.repeats == .daily && draft.schedule.hour == 6 && draft.schedule.minute == 0)
        #expect(draft.form.modelId == "m" && draft.form.isActive && draft.form.newChatEachRun && !draft.expires)
        #expect(!draft.canSave)  // no name or prompt yet
        var named = draft
        named.form.name = "Brief"; named.form.prompt = "News?"
        #expect(named.canSave)
        #expect(named.finished(calendar: utc).schedule == "DTSTART:20251206T060000\nRRULE:FREQ=DAILY;BYHOUR=6;BYMINUTE=0")
    }

    @Test func theEditorReadsBackWhatItWroteAndKeepsWhatItCantShow() {
        let weekly = item("w")
        var draft = AutomationDraft(weekly, modelId: "x", calendar: utc)
        #expect(draft.repeats == .daily && draft.form.modelId == "m" && draft.schedule.hour == 9)
        draft.repeats = .weekly
        #expect(!draft.canSave)  // a weekly one needs a day
        draft.schedule.days = ["FR", "MO"]
        #expect(draft.canSave)
        let rule = draft.finished(calendar: utc).schedule ?? ""
        #expect(rule.hasSuffix("RRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=0"))
        #expect(AutomationSchedule.summary(rule, calendar: utc, locale: en).replacingOccurrences(of: "\u{202F}", with: " ")
                == "Every Monday and Friday at 9:00 AM")
        // Monthly drops the days; by hand drops the schedule.
        draft.repeats = .monthly
        draft.schedule.monthDay = 15
        #expect(draft.finished(calendar: utc).schedule?.hasSuffix("RRULE:FREQ=MONTHLY;BYMONTHDAY=15;BYHOUR=9;BYMINUTE=0") == true)
        draft.repeats = .manual
        #expect(draft.finished(calendar: utc).schedule == nil)

        // A rule the editor can't show stays as written unless another is picked.
        let custom = AutomationItem(json: .object([
            "id": .string("c"), "user_id": .string("u"), "name": .string("Twice"), "is_active": .bool(true),
            "data": .object(["triggers": .array([.object(["type": .string("schedule"), "rrule": .string("RRULE:FREQ=DAILY;BYHOUR=9,17")])]),
                             "action": .object(["type": .string("prompt"), "prompt": .string("Hi"), "model_id": .string("m")])]),
        ]))!
        let kept = AutomationDraft(custom, modelId: "m", calendar: utc)
        #expect(kept.repeats == .custom && kept.finished(calendar: utc).schedule == "RRULE:FREQ=DAILY;BYHOUR=9,17")
    }

    private func scheduled(_ rule: String) -> AutomationItem {
        AutomationItem(json: .object([
            "id": .string("s"), "user_id": .string("u"), "name": .string("Brief"), "is_active": .bool(true),
            "data": .object(["triggers": .array([.object(["type": .string("schedule"), "rrule": .string(rule)])]),
                             "action": .object(["type": .string("prompt"), "prompt": .string("Hi"), "model_id": .string("m")])]),
        ]))!
    }

    /// Renaming an automation must not change when it runs, for rules the editor has no fields for.
    @Test func savingWithoutTouchingTheScheduleKeepsItsDaysAndHours() {
        for rule in ["DTSTART:20261218T100000\nRRULE:FREQ=DAILY;BYDAY=SA,SU;BYHOUR=10;BYMINUTE=0",
                     "DTSTART:20261218T000000\nRRULE:FREQ=HOURLY;BYDAY=MO,TU,WE,TH,FR;BYMINUTE=15",
                     "DTSTART:20261218T000000\nRRULE:FREQ=HOURLY;BYHOUR=9;BYMINUTE=15",
                     "DTSTART:20261218T090000\nRRULE:FREQ=MONTHLY;BYDAY=MO;BYHOUR=9;BYMINUTE=0",
                     "DTSTART:20261218T090000\nRRULE:FREQ=DAILY;BYMONTHDAY=1;BYHOUR=9;BYMINUTE=0"] {
            var draft = AutomationDraft(scheduled(rule), modelId: "m", calendar: utc)
            draft.form.name = "Renamed"
            let sent = AutomationSchedule.parse(draft.finished(calendar: utc).schedule ?? "").parts
            #expect(sent == AutomationSchedule.parse(rule).parts, "\(rule)")
        }
    }

    /// A weekly rule with no BYDAY runs on its start's weekday; the editor shows that day and can save.
    @Test func aWeeklyRuleWithoutDaysCanBeSaved() {
        // Dec 18, 2026 is a Friday.
        var draft = AutomationDraft(scheduled("DTSTART:20261218T090000\nRRULE:FREQ=WEEKLY;BYHOUR=9;BYMINUTE=0"), modelId: "m", calendar: utc)
        draft.form.name = "Renamed"
        #expect(draft.canSave)
        #expect(draft.finished(calendar: utc).schedule?.hasSuffix("RRULE:FREQ=WEEKLY;BYDAY=FR;BYHOUR=9;BYMINUTE=0") == true)
    }

    /// A monthly rule without BYMONTHDAY runs on its start's day of the month, not the 1st.
    @Test func aMonthlyRuleWithoutADayKeepsItsStartDay() {
        var draft = AutomationDraft(scheduled("DTSTART:20261218T090000\nRRULE:FREQ=MONTHLY;BYHOUR=9;BYMINUTE=0"), modelId: "m", calendar: utc)
        draft.form.name = "Renamed"
        #expect(draft.finished(calendar: utc).schedule?.hasSuffix("RRULE:FREQ=MONTHLY;BYMONTHDAY=18;BYHOUR=9;BYMINUTE=0") == true)
    }

    @Test func expiryIsSentOnlyWhileItsSwitchIsOn() {
        var draft = AutomationDraft(nil, modelId: "m", calendar: utc)
        draft.form.expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(draft.finished(calendar: utc).expiresAt == nil)
        draft.expires = true
        #expect(draft.finished(calendar: utc).expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
    }

    // MARK: Watching

    @Test @MainActor func runsToldAboutAreRememberedPerAccount() throws {
        let defaults = try #require(UserDefaults(suiteName: "AutomationTests.\(UUID().uuidString)"))
        // First look: marked, nothing told about.
        let first = AutomationAnnouncer.newRuns(in: [item("a", run: "r1")], marks: AutomationWatcher.marks(account: "s|u", in: defaults))
        #expect(first.runs.isEmpty)
        AutomationWatcher.save(first.marks, account: "s|u", in: defaults)
        // A later look after a new run: told about once.
        let second = AutomationAnnouncer.newRuns(in: [item("a", run: "r2")], marks: AutomationWatcher.marks(account: "s|u", in: defaults))
        #expect(second.runs.map(\.run.id) == ["r2"])
        AutomationWatcher.save(second.marks, account: "s|u", in: defaults)
        #expect(AutomationAnnouncer.newRuns(in: [item("a", run: "r2")], marks: AutomationWatcher.marks(account: "s|u", in: defaults)).runs.isEmpty)
        // One seen before its first run: that run is told about.
        let fresh = AutomationAnnouncer.newRuns(in: [item("b")], marks: [:])
        #expect(fresh.runs.isEmpty && fresh.marks["b"] == "")
        #expect(AutomationAnnouncer.newRuns(in: [item("b", run: "r1")], marks: fresh.marks).runs.map(\.run.id) == ["r1"])
        // Another account starts with no marks.
        #expect(AutomationWatcher.marks(account: "s|other", in: defaults).isEmpty)
    }

    @Test @MainActor func automationNotificationsAreOnUntilTurnedOff() {
        let saved = UserDefaults.standard.object(forKey: AutomationWatcher.enabledKey)
        defer { UserDefaults.standard.set(saved, forKey: AutomationWatcher.enabledKey) }
        UserDefaults.standard.removeObject(forKey: AutomationWatcher.enabledKey)
        #expect(AutomationWatcher.enabled)
        AutomationWatcher.enabled = false
        #expect(!AutomationWatcher.enabled)
        #expect(!AutomationAnnouncer.shouldNotify(frontmost: false, notificationsOn: true, automationsOn: AutomationWatcher.enabled))
    }
}
