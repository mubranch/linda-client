import Foundation

/// A schedule as Open WebUI 0.14.1's schedule editor builds it (ScheduleTrigger.svelte): an RRULE with a
/// DTSTART line in the owner's local time. Once is `FREQ=DAILY;COUNT=1` from its date; the others repeat
/// hourly, daily, weekly (on chosen days) or monthly (on a day of the month) at a time.
struct AutomationSchedule: Hashable, Sendable {
    enum Frequency: String, CaseIterable, Sendable {
        case once = "ONCE", hourly = "HOURLY", daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY"

        var label: String {
            switch self {
            case .once: "Once"
            case .hourly: "Hourly"
            case .daily: "Daily"
            case .weekly: "Weekly"
            case .monthly: "Monthly"
            }
        }
    }

    static let weekdays = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]

    var frequency: Frequency = .daily
    var interval = 1
    /// Weekday codes (MO…SU), in that order.
    var days: [String] = []
    var monthDay = 1
    var hour = 9
    var minute = 0
    /// The start date (Once: the day it runs). Its time of day is ignored: `hour` and `minute` hold it.
    var start = Date()
    /// False for a stored rule without a DTSTART line: it is written back without one until a start is picked
    /// (the web's editor does the same), and `start` is only the date shown for it.
    var hasStart = true

    /// The RRULE (with its DTSTART line) the server takes.
    func rule(calendar: Calendar = .current) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: start)
        let date = String(format: "%04d%02d%02d", day.year ?? 2026, day.month ?? 1, day.day ?? 1)
        if frequency == .once {
            return "DTSTART:\(date)T\(String(format: "%02d%02d", hour, minute))00\nRRULE:FREQ=DAILY;COUNT=1"
        }
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if frequency != .monthly, !days.isEmpty { parts.append("BYDAY=\(Self.sorted(days).joined(separator: ","))") }
        if frequency == .monthly { parts.append("BYMONTHDAY=\(monthDay)") }
        if frequency != .hourly { parts.append("BYHOUR=\(hour)") }
        parts.append("BYMINUTE=\(minute)")
        let startTime = frequency == .hourly ? String(format: "00%02d", minute) : String(format: "%02d%02d", hour, minute)
        return (hasStart ? "DTSTART:\(date)T\(startTime)00\n" : "") + "RRULE:\(parts.joined(separator: ";"))"
    }

    /// Reads a rule this editor (or the web's) can show; nil for one it can't (several hours, COUNT other
    /// than a single run, BYSETPOS…), which is kept and shown as written.
    init?(rule: String, calendar: Calendar = .current) {
        let (start, parts) = Self.parse(rule)
        guard let freq = parts["FREQ"] else { return nil }
        let known: Set<String> = ["FREQ", "INTERVAL", "BYDAY", "BYMONTHDAY", "BYHOUR", "BYMINUTE", "COUNT"]
        guard Set(parts.keys).isSubset(of: known), !(parts["BYHOUR"] ?? "").contains(","),
              !(parts["BYMINUTE"] ?? "").contains(","), !(parts["BYMONTHDAY"] ?? "").contains(",") else { return nil }
        if let startDate = start.flatMap({ Self.date($0, calendar: calendar) }) { self.start = startDate } else { hasStart = false }
        let startTime = start.flatMap(Self.time)
        if let count = parts["COUNT"] {
            guard count == "1", let startTime, hasStart else { return nil }
            frequency = .once
            (hour, minute) = startTime
            return
        }
        guard let frequency = Frequency(rawValue: freq), frequency != .once else { return nil }
        self.frequency = frequency
        interval = Int(parts["INTERVAL"] ?? "1") ?? 1
        days = parts["BYDAY"].map { $0.split(separator: ",").map(String.init) } ?? []
        guard days.allSatisfy(Self.weekdays.contains) else { return nil }
        monthDay = Int(parts["BYMONTHDAY"] ?? "") ?? 1
        hour = Int(parts["BYHOUR"] ?? "") ?? startTime?.0 ?? 9
        minute = Int(parts["BYMINUTE"] ?? "") ?? startTime?.1 ?? 0
    }

    init(frequency: Frequency = .daily, hour: Int = 9, minute: Int = 0, days: [String] = [], start: Date = Date()) {
        self.frequency = frequency
        self.hour = hour
        self.minute = minute
        self.days = days
        self.start = start
    }

    // MARK: Summary

    /// The schedule in words: "Every day at 9:00", "Weekdays at 8:30", "Every 2 hours at :15",
    /// "Once on Dec 18 at 9:00"; a rule it can't read reads as written.
    static func summary(_ rule: String, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let schedule = AutomationSchedule(rule: rule, calendar: calendar) else {
            return parse(rule).parts.isEmpty ? rule : "Custom: " + rule.replacingOccurrences(of: "\n", with: " ")
        }
        return schedule.summary(calendar: calendar, locale: locale)
    }

    func summary(calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = Self.timeText(hour, minute, calendar: calendar, locale: locale)
        let every = interval > 1
        switch frequency {
        case .once:
            let date = start.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar,
                                                        timeZone: calendar.timeZone))
            return "Once on \(date) at \(time)"
        case .hourly:
            let hours = every ? "Every \(interval) hours" : "Every hour"
            return days.isEmpty ? "\(hours) at :\(String(format: "%02d", minute))"
                : "\(hours) at :\(String(format: "%02d", minute)) on \(Self.daysText(days))"
        case .daily:
            if !days.isEmpty { return "\(Self.daysText(days, capitalized: true)) at \(time)" }
            return every ? "Every \(interval) days at \(time)" : "Every day at \(time)"
        case .weekly:
            let weeks = every ? "Every \(interval) weeks" : "Every week"
            if days.isEmpty {
                let weekday = start.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                    .weekday(.wide))
                return every ? "\(weeks) on \(weekday) at \(time)" : "Every \(weekday) at \(time)"
            }
            if !every, Set(days) == Set(["MO", "TU", "WE", "TH", "FR"]) { return "Weekdays at \(time)" }
            if !every, Set(days) == Set(["SA", "SU"]) { return "Weekends at \(time)" }
            return every ? "\(weeks) on \(Self.daysText(days)) at \(time)" : "Every \(Self.daysText(days)) at \(time)"
        case .monthly:
            let months = every ? "Every \(interval) months" : "Every month"
            return "\(months) on the \(Self.ordinal(monthDay, locale: locale)) at \(time)"
        }
    }

    // MARK: Parsing

    /// The DTSTART value and the RRULE's parts.
    static func parse(_ rule: String) -> (start: String?, parts: [String: String]) {
        var start: String?
        var parts: [String: String] = [:]
        for line in rule.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let upper = line.uppercased()
            if upper.hasPrefix("DTSTART") {
                start = line.split(separator: ":", maxSplits: 1).last.map(String.init)
            } else {
                let body = upper.hasPrefix("RRULE:") ? String(line.dropFirst(6)) : line
                for part in body.split(separator: ";") {
                    let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                    if pair.count == 2 { parts[pair[0].uppercased()] = pair[1].uppercased() }
                }
            }
        }
        return (start, parts)
    }

    private static func date(_ value: String, calendar: Calendar) -> Date? {
        let digits = value.prefix(8)
        guard digits.count == 8, let year = Int(digits.prefix(4)), let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.suffix(2)) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    private static func time(_ value: String) -> (Int, Int)? {
        guard let t = value.firstIndex(of: "T") else { return nil }
        let clock = value[value.index(after: t)...].prefix(4)
        guard clock.count == 4, let hour = Int(clock.prefix(2)), let minute = Int(clock.suffix(2)) else { return nil }
        return (hour, minute)
    }

    static func sorted(_ days: [String]) -> [String] { weekdays.filter(days.contains) }

    /// The weekday code (MO…SU) of a date.
    static func weekday(of date: Date, calendar: Calendar = .current) -> String {
        weekdays[(calendar.component(.weekday, from: date) + 5) % 7]
    }

    /// The days a rule without BYDAY runs on: a weekly one on its start's weekday, the others every day.
    func defaultDays(calendar: Calendar = .current) -> [String] {
        frequency == .weekly ? [Self.weekday(of: start, calendar: calendar)] : Self.weekdays
    }

    /// The days it runs on, as the day buttons show them.
    func activeDays(calendar: Calendar = .current) -> [String] {
        days.isEmpty ? defaultDays(calendar: calendar) : Self.sorted(days)
    }

    /// Turns a day on or off. The last day stays on; days that match the rule's default are written as none.
    mutating func toggleDay(_ day: String, calendar: Calendar = .current) {
        var active = activeDays(calendar: calendar)
        if active.contains(day) { active.removeAll { $0 == day } } else { active.append(day) }
        guard !active.isEmpty else { return }
        days = Set(active) == Set(defaultDays(calendar: calendar)) ? [] : Self.sorted(active)
    }

    static func dayName(_ code: String) -> String {
        ["MO": "Monday", "TU": "Tuesday", "WE": "Wednesday", "TH": "Thursday", "FR": "Friday", "SA": "Saturday",
         "SU": "Sunday"][code] ?? code
    }

    static func daysText(_ days: [String], capitalized: Bool = false) -> String {
        let set = Set(days)
        if set == Set(["MO", "TU", "WE", "TH", "FR"]) { return capitalized ? "Weekdays" : "weekdays" }
        if set == Set(["SA", "SU"]) { return capitalized ? "Weekends" : "weekends" }
        if set.count == 7 { return capitalized ? "Every day" : "every day" }
        let names = sorted(days).map(dayName)
        return names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? ""
    }

    static func timeText(_ hour: Int, _ minute: Int, calendar: Calendar, locale: Locale) -> String {
        var calendar = calendar
        calendar.locale = locale
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                               timeZone: calendar.timeZone))
    }

    static func ordinal(_ day: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }
}
