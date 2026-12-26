import Foundation
import Testing
@testable import Linda

/// Schedules read from words, folder settings and the follow-ups limit.
struct RedesignTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10))! }

    private func read(_ answer: String) -> ScheduleReader.Reading { ScheduleReader.read(answer, now: now, calendar: calendar) }

    @Test func readsAWeeklySchedule() throws {
        guard case .schedule(let repeats, let schedule) = read("""
        <think>{"repeats":"daily"}</think>```json
        {"repeats":"weekly","interval":1,"days":["fr","MO"],"hour":8,"minute":30}
        ```
        """) else { Issue.record("not read"); return }
        #expect(repeats == .weekly)
        #expect(schedule.days == ["MO", "FR"])
        #expect(schedule.rule(calendar: calendar) == "DTSTART:20261223T083000\nRRULE:FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=8;BYMINUTE=30")
    }

    @Test func refusesWhatTheEditorCouldNotHold() {
        let bad = [#"{"repeats":"daily","hour":24}"#, #"{"repeats":"weekly","days":["XX"],"hour":9}"#, #"{"repeats":"yearly","hour":9}"#,
                   #"{"repeats":"monthly","hour":9,"month_day":32}"#, #"{"repeats":"daily"}"#, #"{"repeats":"once","hour":9,"date":"2026-12-23"}"#,
                   #"{"repeats":"once","hour":9,"date":"2027-02-30"}"#, "Every day at nine.", ""]
        for answer in bad {
            if case .schedule = read(answer) { Issue.record("took \(answer)") }
        }
        #expect(read(#"{"unclear":"What time?"}"#) == .unclear("What time?"))
    }

    @Test func folderSettingsKeepWhatTheyDoNotList() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"id":"f","name":"Work","data":{"model_ids":["m"],"system_prompt":"Be brief","files":[{"type":"file","id":"x","name":"a.pdf"}]}}
        """#.utf8))
        var settings = FolderSettings(json: json)
        #expect(settings.modelId == "m" && settings.systemPrompt == "Be brief")
        let base = KnowledgeBase(id: "k", name: "Docs", description: "", updatedAt: nil)
        settings.set(base, on: true)
        settings.set(base, on: true)
        #expect(settings.files.count == 2 && settings.has(base))
        settings.set(base, on: false)
        #expect(settings.data["files"]?.array?.first?["id"]?.string == "x")
    }

    @Test func followUpLimit() {
        #expect(FollowUpLimit.shown(["a", "b", "c"], limit: 2) == ["a", "b"])
        #expect(FollowUpLimit.shown(["a", "b"], limit: FollowUpLimit.all) == ["a", "b"])
        // An offer in the model's voice reads as the person's request; their own questions stay as written.
        #expect(FollowUpVoice.asUser("Would you like me to draft a guide for running the server on Linux?") == "Draft a guide for running the server on Linux")
        #expect(FollowUpVoice.asUser("I can suggest a specific cloud gaming service for your setup.") == "Suggest a specific cloud gaming service for my setup")
        #expect(FollowUpVoice.asUser("If you’d like, I can compare the two for you.") == "Compare the two for me")
        #expect(FollowUpVoice.asUser("Which service has PUBG right now?") == "Which service has PUBG right now?")
        #expect(FollowUpVoice.asUser("Can you check GeForce Now?") == "Can you check GeForce Now?")
    }

    /// Open WebUI keeps the to-do list beside the chat, not inside it.
    @Test func savedTodosAreRead() throws {
        let record = try ChatRecord(json: ["id": "c", "title": "T", "archived": false, "chat": ["history": ["messages": [:]]],
                                           "todos": [["id": "a", "content": "Plan", "status": "completed"],
                                                     ["id": "b", "content": "Build", "status": "pending"]]])
        #expect(TodoItem.list(record.todos?.array ?? []).map(\.status) == ["completed", "pending"])
        #expect(try ChatRecord(json: ["id": "c", "title": "T", "archived": false, "chat": [:], "todos": nil]).todos?.array == nil)
    }
}

@Suite struct ReplyDurationTests {
    @Test func aReplysTimeReadsShort() {
        let start = Date(timeIntervalSince1970: 1_000)
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(12.9)) == "12s")
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(72)) == "1m 12s")
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(3_790)) == "1h 3m")
        // No time is shown for one that is not real.
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(0.4)) == nil)
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(-5)) == nil)
        #expect(ReplyDuration.text(from: start, to: start.addingTimeInterval(90_000)) == nil)
    }

    @Test func aReplyEndsWhenItsLastStepDid() {
        let items: [JSONValue] = [.object(["type": "reasoning", "started_at": .number(10), "ended_at": .number(12.5)]),
                                  .object(["type": "function_call", "started_at": .number(13), "ended_at": .number(40.25)]),
                                  .object(["type": "reasoning", "started_at": .number(41)])]
        #expect(ReplyDuration.lastStepEnd(items) == Date(timeIntervalSince1970: 40.25))
        #expect(ReplyDuration.lastStepEnd([.object(["type": "message"])]) == nil)
    }

    @Test func aRunningStepsNameHasNoDots() {
        #expect(ReplyDuration.withoutDots("Reading 10 pages…") == "Reading 10 pages")
        #expect(ReplyDuration.withoutDots("Searching...") == "Searching")
        #expect(ReplyDuration.withoutDots("Thinking") == "Thinking")
    }

    @Test func aForkKeepsTheChatsTitle() {
        #expect(AppModel.forkTitle("Fork of Heat pumps", original: "Heat pumps") == "Heat pumps")
        #expect(AppModel.forkTitle("Fork of Heat pumps", original: nil) == "Heat pumps")
        #expect(AppModel.forkTitle("Heat pumps", original: "") == "Heat pumps")
    }
}

@Suite struct ContextAfterCompactionTests {
    @Test func theContextAfterACompactionCountsTheSummaryAndWhatFollows() {
        var old = ChatMessage(id: "a", parentId: nil, role: "user", content: String(repeating: "x", count: 4_000))
        old.done = true
        var checkpoint = ChatMessage(id: "b", parentId: "a", role: "user", content: String(repeating: "y", count: 400))
        checkpoint.contextSummary = String(repeating: "s", count: 800)
        let reply = ChatMessage(id: "c", parentId: "b", role: "assistant", content: String(repeating: "z", count: 1_200))
        // 800 of summary, 400 and 1,200 of messages kept: 2,400 characters, about 600 tokens. The 4,000 before go.
        #expect(ChatContextRing.afterCompaction([old, checkpoint, reply], checkpoint: "b") == 600)
    }
}

@Suite struct ContextTokensTests {
    @Test func aReplyOfSeveralCallsCountsItsLastCallNotTheirSum() {
        var reply = ChatMessage(id: "r", parentId: nil, role: "assistant", content: "")
        reply.usage = .object(["prompt_tokens": .number(54_696), "completion_tokens": .number(149),
                               "input_tokens": .number(509_568), "output_tokens": .number(2_892),
                               "total_tokens": .number(512_460)])
        #expect(reply.contextTokens == 54_845)
        reply.usage = .object(["input_tokens": .number(1_000), "output_tokens": .number(200)])
        #expect(reply.contextTokens == 1_200)
        reply.usage = .object(["total_tokens": .number(900)])
        #expect(reply.contextTokens == 900)
        reply.usage = .object(["incomplete": .bool(true)])
        #expect(reply.contextTokens == nil)
    }
}

@Suite struct AutomationOrderTests {
    @Test func namesSortIgnoringCaseWithNumbersByValueAndReverse() {
        let names = ["report 10", "Zebra", "apple", "Report 2", "Banana"]
        #expect(PageSort.sorted(names, reversed: false) { .name($0) } == ["apple", "Banana", "Report 2", "report 10", "Zebra"])
        #expect(PageSort.sorted(names, reversed: true) { .name($0) } == ["Zebra", "report 10", "Report 2", "Banana", "apple"])
    }

    @Test func datesSortNewestFirstWithMissingOnesLast() {
        let dates: [Date?] = [Date(timeIntervalSince1970: 10), nil, Date(timeIntervalSince1970: 30), Date(timeIntervalSince1970: 20)]
        let seconds = { (d: Date?) in d.map { Int($0.timeIntervalSince1970) } }
        #expect(PageSort.sorted(dates, reversed: false) { .date($0) }.map(seconds) == [30, 20, 10, nil])
        #expect(PageSort.sorted(dates, reversed: true) { .date($0) }.map(seconds) == [10, 20, 30, nil])
    }
}
