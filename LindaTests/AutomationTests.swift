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
        #expect(items[0].action == .code(modelId: "m") && items[0].editableHere && items[0].code == "x" && items[0].schedules.isEmpty)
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
        #expect(draft.triggers.count == 1 && draft.triggers[0].kind == .schedule)
        #expect(draft.triggers[0].schedule.frequency == .daily && draft.triggers[0].schedule.hour == 6 && draft.triggers[0].schedule.minute == 0)
        #expect(draft.form.modelId == "m" && draft.form.isActive && draft.form.newChatEachRun && !draft.expires && draft.isOwner)
        #expect(!draft.canSave)  // no name or prompt yet
        var named = draft
        named.form.name = "Brief"; named.form.prompt = "News?"
        #expect(named.canSave)
        #expect(named.finished(calendar: utc).schedule == "DTSTART:20251206T060000\nRRULE:FREQ=DAILY;BYHOUR=6;BYMINUTE=0")
    }

    @Test func theEditorReadsBackWhatItWroteAndKeepsWhatItCantShow() {
        var draft = AutomationDraft(item("w"), modelId: "x", calendar: utc)
        #expect(draft.triggers.map(\.kind) == [.schedule] && draft.form.modelId == "m" && draft.triggers[0].schedule.hour == 9)
        // A rule without a start shows the day it was made, and is written without one until a day is picked.
        #expect(!draft.triggers[0].schedule.hasStart)
        #expect(utc.dateComponents([.year, .month, .day], from: draft.triggers[0].schedule.start) == DateComponents(year: 2023, month: 11, day: 14))
        draft.triggers[0].schedule.frequency = .weekly
        draft.triggers[0].schedule.days = ["FR", "MO"]
        #expect(draft.canSave)
        let rule = draft.finished(calendar: utc).schedule ?? ""
        #expect(rule == "RRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=0")
        #expect(AutomationSchedule.summary(rule, calendar: utc, locale: en).replacingOccurrences(of: "\u{202F}", with: " ")
                == "Every Monday and Friday at 9:00 AM")
        // Every 2 weeks from a chosen day.
        draft.triggers[0].schedule.interval = 2
        draft.triggers[0].schedule.start = utc.date(from: DateComponents(year: 2026, month: 12, day: 28))!
        draft.triggers[0].schedule.hasStart = true
        #expect(draft.finished(calendar: utc).schedule == "DTSTART:20261228T090000\nRRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=0")
        // Monthly drops the days; no trigger is left to run it once they are removed.
        draft.triggers[0].schedule.interval = 1
        draft.triggers[0].schedule.frequency = .monthly
        draft.triggers[0].schedule.monthDay = 15
        #expect(draft.finished(calendar: utc).schedule?.hasSuffix("RRULE:FREQ=MONTHLY;BYMONTHDAY=15;BYHOUR=9;BYMINUTE=0") == true)
        draft.triggers.removeAll()
        #expect(draft.finished(calendar: utc).schedule == nil && draft.finished(calendar: utc).json["data"]?["triggers"]?.array?.isEmpty == true)

        // A rule the fields can't show is a custom one, as written, and can be rewritten.
        var kept = AutomationDraft(scheduled("RRULE:FREQ=DAILY;BYHOUR=9,17"), modelId: "m", calendar: utc)
        #expect(kept.triggers[0].kind == .custom && kept.finished(calendar: utc).schedule == "RRULE:FREQ=DAILY;BYHOUR=9,17")
        kept.triggers[0].customRule = "  RRULE:FREQ=MINUTELY;INTERVAL=30 \n"
        #expect(kept.finished(calendar: utc).schedule == "RRULE:FREQ=MINUTELY;INTERVAL=30")
        kept.triggers[0].customRule = " "
        #expect(!kept.canSave && kept.missing == "Write the custom schedule's rule.")
    }

    private func scheduled(_ rule: String) -> AutomationItem {
        AutomationItem(json: .object([
            "id": .string("s"), "user_id": .string("u"), "name": .string("Brief"), "is_active": .bool(true),
            "data": .object(["triggers": .array([.object(["type": .string("schedule"), "rrule": .string(rule)])]),
                             "action": .object(["type": .string("prompt"), "prompt": .string("Hi"), "model_id": .string("m")])]),
            "created_at": .number(1.7e18),
        ]))!
    }

    /// Renaming an automation must not change when it runs: a schedule nobody touched goes back exactly as stored,
    /// with its start (zone and seconds included) and without parts added to it.
    @Test func savingWithoutTouchingTheScheduleSendsItAsStored() {
        for rule in ["DTSTART:20261218T100000\nRRULE:FREQ=DAILY;BYDAY=SA,SU;BYHOUR=10;BYMINUTE=0",
                     "DTSTART:20261218T000000\nRRULE:FREQ=HOURLY;BYDAY=MO,TU,WE,TH,FR;BYMINUTE=15",
                     "DTSTART:20261218T000000\nRRULE:FREQ=HOURLY;BYHOUR=9;BYMINUTE=15",
                     "DTSTART:20261218T090000\nRRULE:FREQ=MONTHLY;BYDAY=MO;BYHOUR=9;BYMINUTE=0",
                     "DTSTART:20261218T090000\nRRULE:FREQ=DAILY;BYMONTHDAY=1;BYHOUR=9;BYMINUTE=0",
                     "DTSTART:20261218T090000\nRRULE:FREQ=WEEKLY;BYHOUR=9;BYMINUTE=0",
                     "DTSTART:20261218T090000\nRRULE:FREQ=MONTHLY;BYHOUR=9;BYMINUTE=0",
                     "DTSTART;TZID=Europe/Berlin:20261217T080012\nRRULE:FREQ=DAILY;INTERVAL=1;BYHOUR=8;BYMINUTE=0",
                     "DTSTART:20261218T090000\nRRULE:FREQ=DAILY;COUNT=1",
                     "RRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0"] {
            var draft = AutomationDraft(scheduled(rule), modelId: "m", calendar: utc)
            draft.form.name = "Renamed"
            #expect(draft.canSave)
            #expect(draft.finished(calendar: utc).schedule == rule, "\(rule)")
        }
    }

    /// A weekly rule with no day runs on its start's weekday and a monthly one on its start's day: the fields show that.
    @Test func aRuleWithoutDaysShowsItsStartsDay() {
        // Dec 18, 2026 is a Friday.
        var weekly = AutomationDraft(scheduled("DTSTART:20261218T090000\nRRULE:FREQ=WEEKLY;BYHOUR=9;BYMINUTE=0"), modelId: "m", calendar: utc)
        #expect(weekly.triggers[0].schedule.activeDays(calendar: utc) == ["FR"])
        weekly.triggers[0].schedule.toggleDay("MO", calendar: utc)
        #expect(weekly.finished(calendar: utc).schedule == "DTSTART:20261218T090000\nRRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=9;BYMINUTE=0")
        // The last day can't be switched off, and the start's own day alone is written without days.
        weekly.triggers[0].schedule.toggleDay("MO", calendar: utc)
        weekly.triggers[0].schedule.toggleDay("FR", calendar: utc)
        #expect(weekly.triggers[0].schedule.activeDays(calendar: utc) == ["FR"] && weekly.triggers[0].schedule.days.isEmpty)

        var monthly = AutomationDraft(scheduled("DTSTART:20261218T090000\nRRULE:FREQ=MONTHLY;BYHOUR=9;BYMINUTE=0"), modelId: "m", calendar: utc)
        #expect(monthly.triggers[0].schedule.monthDay == 18)
        monthly.triggers[0].schedule.hour = 10
        #expect(monthly.finished(calendar: utc).schedule == "DTSTART:20261218T100000\nRRULE:FREQ=MONTHLY;BYMONTHDAY=18;BYHOUR=10;BYMINUTE=0")

        // A daily one runs on all days until some are switched off.
        var daily = AutomationDraft(scheduled("DTSTART:20261218T090000\nRRULE:FREQ=DAILY;BYHOUR=9;BYMINUTE=0"), modelId: "m", calendar: utc)
        #expect(daily.triggers[0].schedule.activeDays(calendar: utc).count == 7)
        daily.triggers[0].schedule.toggleDay("SA", calendar: utc)
        daily.triggers[0].schedule.toggleDay("SU", calendar: utc)
        #expect(daily.finished(calendar: utc).schedule == "DTSTART:20261218T090000\nRRULE:FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=9;BYMINUTE=0")
    }

    @Test func expiryIsSentOnlyWhileItsSwitchIsOn() {
        var draft = AutomationDraft(nil, modelId: "m", calendar: utc)
        draft.form.expiresAt = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(draft.finished(calendar: utc).expiresAt == nil)
        draft.expires = true
        #expect(draft.finished(calendar: utc).expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(draft.finished(calendar: utc).json["expires_at"]?.double == 1.8e18)
    }

    /// Everything Open WebUI's page sets, in one automation: two schedules and a webhook, code with its arguments
    /// and tools, a machine with a directory, and a channel's ongoing thread.
    private func full(owner: String = "u") throws -> AutomationItem {
        let json = try JSONValue.parse(Data(#"""
        {"id":"full","user_id":"\#(owner)","name":"Everything","is_active":true,"expires_at":1900000000000000000,
         "created_at":1700000000000000000,"updated_at":1700000500000000000,"write_access":true,
         "state":{"seen":3},
         "data":{"triggers":[{"type":"schedule","rrule":"DTSTART:20261217T080000\nRRULE:FREQ=DAILY;BYHOUR=8;BYMINUTE=0"},
                             {"type":"webhook","token":"tok","allow_get":true},
                             {"type":"schedule","rrule":"DTSTART:20261217T180000\nRRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;BYHOUR=18;BYMINUTE=0"}],
                 "action":{"type":"code","code":"return 1","args":{"a":1},"tools":[{"namespace":"web","name":"search"}],
                           "model_id":"m","machine":{"server_id":"m1","cwd":"/work","extra":true},
                           "target":{"type":"channel","channel_id":"ch","new_thread":false,"thread_id":"th"}}}}
        """#.utf8))
        return try #require(AutomationItem(json: json))
    }

    @Test func savingKeepsEveryTriggerTheCodeTheMachineAndTheThread() throws {
        let item = try full()
        #expect(item.editableHere && item.tools == ["web.search"] && item.machineId == "m1" && item.machineDirectory == "/work")
        #expect(item.webhookURL(base: URL(string: "https://s.test")!) == "https://s.test/api/v1/automations/hooks/full/tok")
        #expect(item.state?["seen"]?.int == 3 && item.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        var draft = AutomationDraft(item, modelId: "x", calendar: utc, userId: "u")
        #expect(draft.isOwner && draft.expires && draft.triggers.map(\.kind) == [.schedule, .webhook, .schedule])
        #expect(draft.triggers[2].schedule.interval == 2 && draft.triggers[1].allowGet)
        #expect(draft.form.actionKind == .code && draft.form.code == "return 1" && draft.form.isChannel && draft.form.channelId == "ch")
        #expect(!draft.form.newChatEachRun && draft.form.replyInThread && draft.form.machineId == "m1" && draft.form.machineDirectory == "/work")
        draft.form.name = "Renamed"
        let body = draft.finished(calendar: utc).json
        #expect(body["data"]?["triggers"] == item.data["triggers"].map { stored in
            // The token is the server's: it isn't sent back.
            .array((stored.array ?? []).map { trigger in
                guard trigger["type"]?.string == "webhook" else { return trigger }
                return ["type": "webhook", "allow_get": true]
            })
        })
        #expect(body["data"]?["action"] == item.data["action"])
        #expect(body["folder_id"]?.isNull == true && body["expires_at"]?.double == 1.9e18 && body["name"]?.string == "Renamed")

        // Changing what it does replaces only that.
        draft.form.machineDirectory = ""
        draft.form.newChatEachRun = true
        draft.form.replyInThread = false
        draft.triggers[1].allowGet = false
        draft.triggers.remove(at: 0)
        let changed = draft.finished(calendar: utc).json
        #expect(changed["data"]?["action"]?["machine"] == ["server_id": "m1", "extra": true])
        #expect(changed["data"]?["action"]?["target"]?["new_thread"]?.bool == true)
        #expect(changed["data"]?["action"]?["target"]?["reply_in_thread"]?.bool == false)
        #expect(changed["data"]?["action"]?["args"]?["a"]?.int == 1)
        #expect((changed["data"]?["triggers"]?.array ?? []).map { $0["type"]?.string } == ["webhook", "schedule"])
        #expect(changed["data"]?["triggers"]?.array?.first?["allow_get"]?.bool == false)

        // A prompt in a folder's chat instead: nothing of the code or the channel is left.
        draft.form.actionKind = .prompt
        draft.form.prompt = "Hello"
        draft.form.isChannel = false
        draft.form.channelId = ""
        draft.form.folderId = "f1"
        draft.form.machineId = ""
        let prompt = draft.finished(calendar: utc).json
        #expect(prompt["data"]?["action"] == ["type": "prompt", "prompt": "Hello", "model_id": "m", "machine": .null,
                                                "target": ["type": "chat", "new_chat": true]])
        #expect(prompt["folder_id"]?.string == "f1")
    }

    @Test func aNewCodeAutomationInAChannelIsWrittenAsTheWebEditorWritesIt() {
        var draft = AutomationDraft(nil, modelId: "m", now: Date(timeIntervalSince1970: 1_765_000_000), calendar: utc)
        draft.form.name = "Coded"
        draft.form.actionKind = .code
        #expect(draft.missing == "Write its code.")
        draft.form.code = "return 'hi'"
        draft.form.isChannel = true
        #expect(draft.missing == "Choose a channel.")
        draft.form.channelId = "ch"
        draft.form.machineId = "m1"
        draft.form.machineDirectory = " /srv "
        draft.triggers = [AutomationTriggerDraft(kind: .webhook)]
        draft.triggers[0].allowGet = true
        #expect(draft.canSave)
        #expect(draft.finished(calendar: utc).json["data"] == [
            "triggers": [["type": "webhook", "allow_get": true]],
            "action": ["type": "code", "code": "return 'hi'", "tools": [], "model_id": "m", "machine": ["server_id": "m1", "cwd": "/srv"],
                       "target": ["type": "channel", "channel_id": "ch", "new_thread": true]],
        ])
    }

    @Test func aTriggerChangesKindAndOnlyOneIsAWebhook() throws {
        let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 16, minute: 10))!
        var draft = AutomationDraft(nil, modelId: "m", now: now, calendar: utc)
        #expect(draft.kinds(for: draft.triggers[0], webhooksAllowed: true) == [.schedule, .once, .custom, .webhook])
        #expect(draft.kinds(for: draft.triggers[0], webhooksAllowed: false) == [.schedule, .once, .custom])
        // A custom rule starts as the schedule it was.
        var custom = draft.triggers[0]
        custom.setKind(.custom, now: now, calendar: utc)
        #expect(custom.customRule == "DTSTART:20261224T170000\nRRULE:FREQ=DAILY;BYHOUR=17;BYMINUTE=0")
        // Once keeps a time still ahead, and takes one a few minutes from now when it has passed.
        var once = draft.triggers[0]
        once.setKind(.once, now: now, calendar: utc)
        #expect(once.rule(calendar: utc) == "DTSTART:20261224T170000\nRRULE:FREQ=DAILY;COUNT=1")
        once.schedule.hour = 9
        once.setKind(.schedule, now: now, calendar: utc)
        once.setKind(.once, now: now, calendar: utc)
        #expect(once.rule(calendar: utc) == "DTSTART:20261224T161500\nRRULE:FREQ=DAILY;COUNT=1")
        // A second webhook isn't offered, and someone it's shared with is offered none.
        draft.triggers.append(AutomationTriggerDraft(kind: .webhook))
        #expect(draft.kinds(for: draft.triggers[0], webhooksAllowed: true) == [.schedule, .once, .custom])
        #expect(draft.kinds(for: draft.triggers[1], webhooksAllowed: true).contains(.webhook))
        let shared = AutomationDraft(try full(owner: "someone"), modelId: "m", calendar: utc, userId: "u")
        #expect(!shared.isOwner && !shared.kinds(for: shared.triggers[0], webhooksAllowed: true).contains(.webhook))
        // A copy is the person's own, under a new name.
        let copy = AutomationDraft(try full(owner: "someone"), modelId: "m", calendar: utc, userId: "u", copy: true)
        #expect(copy.isOwner && copy.form.name == "Everything (Copy)" && copy.triggers.count == 3)
    }

    @Test func aScheduleInWordsSetsTheFirstScheduleOrAddsOne() {
        var draft = AutomationDraft(nil, modelId: "m", calendar: utc)
        draft.triggers = [AutomationTriggerDraft(kind: .webhook)]
        guard case .schedule(let repeats, let schedule) = ScheduleReader.read(#"{"repeats":"weekly","interval":2,"days":["mo"],"hour":8,"minute":30}"#) else {
            Issue.record("not read"); return
        }
        #expect(schedule.interval == 2)
        let id = draft.setSchedule(repeats, schedule)
        #expect(draft.triggers.map(\.kind) == [.schedule, .webhook] && draft.triggers[0].id == id)
        #expect(draft.finished(calendar: utc).schedule?.hasSuffix("RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO;BYHOUR=8;BYMINUTE=30") == true)
    }

    /// The server's refusals, under the setting they are about and in plain words.
    @Test func aRefusalGoesToTheSettingItIsAbout() {
        var form = AutomationForm()
        func problem(_ status: Int, _ message: String) -> AutomationProblem { AutomationProblem(status: status, message: message, form: form) }
        #expect(problem(400, "Schedule too frequent. Minimum interval is 3600 seconds.")
                == AutomationProblem(status: 400, message: "Schedule too frequent. Minimum interval is 3600 seconds.", form: form))
        #expect(problem(400, "Schedule too frequent. Minimum interval is 3600 seconds.").field == .triggers)
        #expect(problem(400, "Schedule too frequent. Minimum interval is 3600 seconds.").text.contains("1 hour"))
        #expect(problem(400, "Invalid RRULE: unknown parameter name").field == .triggers)
        #expect(problem(400, "RRULE has no future occurrences").field == .triggers)
        #expect(problem(400, "An automation has at most one webhook.").field == .triggers)
        #expect(problem(400, "The expiry time is in the past.").field == .expires)
        #expect(problem(400, "The automation expires before it first runs.").field == .expires)
        #expect(problem(400, "Select a machine for the agent.").field == .machine)
        #expect(problem(400, "The configured machine is unavailable for this automation.").field == .machine)
        #expect(problem(400, "This machine requires a chat destination.").field == .destination)
        #expect(problem(400, "Agent automations require a chat destination.").field == .destination)
        #expect(problem(400, "Agent model is unavailable on the configured machine.").field == .model)
        #expect(problem(403, "Automation limit reached (5)").text.contains("5 automations"))
        #expect(problem(403, "Automation limit reached (5)").field == .general)
        #expect(problem(500, "Something else").text == "Something else")
        form.isChannel = true; form.channelId = "ch"
        #expect(problem(404, "Not found").field == .destination && problem(403, "Unauthorized").field == .destination)
        form.isChannel = false
        form.triggers = [.webhook(token: nil, allowGet: false)]
        #expect(problem(403, "Unauthorized").field == .triggers)
        form.triggers = []
        form.actionKind = .code
        #expect(problem(400, "Automation code cannot use yield").field == .action)
        #expect(AutomationProblem.duration(90) == "90 seconds" && AutomationProblem.duration(120) == "2 minutes" && AutomationProblem.duration(86400) == "1 day")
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
