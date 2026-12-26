import Foundation

/// Turns a schedule written in words into the editor's own fields. The model only fills in a fixed set of values;
/// they are checked here, and the rule sent to the server is always built by `AutomationSchedule`.
enum ScheduleReader {
    enum Reading: Equatable {
        case schedule(AutomationRepeat, AutomationSchedule)
        /// What's missing or can't be done, to show under the field.
        case unclear(String)
    }

    static func instructions(now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = now.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: calendar.timeZone, calendar: Calendar(identifier: .gregorian)))
        let weekday = AutomationSchedule.dayName(AutomationSchedule.weekdays[(calendar.component(.weekday, from: now) + 5) % 7])
        return """
        You turn a schedule written in plain words into JSON. Now is \(weekday), \(today), in the person's own time zone.
        Answer with one JSON object and nothing else:
        {"repeats":"once|hourly|daily|weekly|monthly","interval":1,"days":["MO","TU","WE","TH","FR","SA","SU"],"month_day":1,"hour":9,"minute":0,"date":"YYYY-MM-DD"}
        - "hour" is 0 to 23. "interval" is how many hours, days, weeks or months between runs; 1 when the words name none.
        - "days" only for weekly: weekdays are MO to FR, weekends SA and SU.
        - "month_day" only for monthly. "date" only for once, and never in the past.
        - If the time of day is missing, or the words can't be put in this form, answer {"unclear":"<one short question or reason>"} instead.
        """
    }

    /// Reads the model's answer, taking nothing from it that the editor couldn't have been set to by hand.
    static func read(_ answer: String, now: Date = Date(), calendar: Calendar = .current) -> Reading {
        let failed = Reading.unclear("Couldn't read that as a schedule. Try “weekdays at 8 AM”, or set it below.")
        // A thinking model's working comes first; the answer is the last object.
        let text = answer.components(separatedBy: "</think>").last ?? answer
        guard let from = text.firstIndex(of: "{"), let to = text.lastIndex(of: "}"), from < to,
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text[from...to].utf8)) else { return failed }
        if let reason = json["unclear"]?.string, !reason.isEmpty { return .unclear(reason) }
        guard let repeats = json["repeats"]?.string.flatMap(AutomationRepeat.init(rawValue:)), repeats.frequency != nil else { return failed }

        var schedule = AutomationSchedule(frequency: repeats.frequency ?? .daily, start: now)
        let minute = json["minute"]?.int ?? 0
        guard (0...59).contains(minute) else { return failed }
        schedule.minute = minute
        if repeats != .hourly {
            guard let hour = json["hour"]?.int, (0...23).contains(hour) else { return .unclear("What time should it run?") }
            schedule.hour = hour
        }
        let interval = json["interval"]?.int ?? 1
        switch repeats {
        case .hourly:
            guard (1...23).contains(interval) else { return failed }
            schedule.interval = interval
        case .daily:
            guard (1...30).contains(interval) else { return failed }
            schedule.interval = interval
        case .weekly:
            guard (1...52).contains(interval) else { return failed }
            schedule.interval = interval
            schedule.days = AutomationSchedule.sorted((json["days"]?.array ?? []).compactMap { $0.string?.uppercased() })
            guard !schedule.days.isEmpty else { return .unclear("Which days should it run?") }
        case .monthly:
            guard (1...24).contains(interval) else { return failed }
            schedule.interval = interval
            guard let day = json["month_day"]?.int, (1...31).contains(day) else { return .unclear("Which day of the month?") }
            schedule.monthDay = day
        case .once:
            let parts = (json["date"]?.string ?? "").split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                                                 hour: schedule.hour, minute: schedule.minute)),
                  calendar.dateComponents([.month, .day], from: date) == DateComponents(month: parts[1], day: parts[2])
            else { return .unclear("Which day should it run?") }
            guard date > now else { return .unclear("That time has already passed.") }
            schedule.start = date
        case .manual, .custom:
            return failed
        }
        return .schedule(repeats, schedule)
    }

    /// Asks `model`, outside any chat.
    static func ask(_ words: String, model: String, api: APIClient) async throws -> Reading {
        let answer = try await api.startCompletion([
            "model": .string(model), "stream": false,
            "messages": .array([["role": "system", "content": .string(instructions())], ["role": "user", "content": .string(words)]]),
        ])
        return read(answer["choices"]?.array?.first?["message"]?["content"]?.string ?? "")
    }
}
