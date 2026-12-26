import Foundation

/// The ceiling on one reply. A model in a tool loop can go on for hours (the server's own limit is 1024 steps),
/// so Linda stops a reply that passes any of these and says which one it passed. Nothing here is sent to the
/// server; 0 turns a limit off. Set in Settings › General, for every chat on this device.
nonisolated struct TurnLimit: Equatable, Sendable {
    /// Tool calls made in the reply.
    var steps = TurnLimit.defaultSteps
    /// Minutes since the reply began, the time it waits on sub-agents included.
    var minutes = TurnLimit.defaultMinutes
    /// Times the server summarized the context while the reply ran.
    var summaries = TurnLimit.defaultSummaries

    /// Above what a long run takes: a lead waiting on six sub-agents takes a few minutes. The runs these stop went on past 300 steps or an hour.
    static let defaultSteps = 200
    static let defaultMinutes = 90
    static let defaultSummaries = 5

    static let stepsKey = "turnLimitSteps"
    static let minutesKey = "turnLimitMinutes"
    static let summariesKey = "turnLimitSummaries"

    /// What the menus offer; 0 is Off.
    static let stepChoices = [0, 50, 100, 200, 400, 800]
    static let minuteChoices = [0, 15, 30, 60, 90, 180, 360]
    static let summaryChoices = [0, 2, 3, 5, 10]

    /// The saved limits (the defaults where nothing was chosen).
    static func saved(_ defaults: UserDefaults = .standard) -> TurnLimit {
        func value(_ key: String, _ fallback: Int) -> Int {
            defaults.object(forKey: key) == nil ? fallback : max(0, defaults.integer(forKey: key))
        }
        return TurnLimit(steps: value(stepsKey, defaultSteps), minutes: value(minutesKey, defaultMinutes),
                         summaries: value(summariesKey, defaultSummaries))
    }

    enum Reason: Equatable, Sendable {
        case steps(Int), minutes(Int), summaries(Int)

        /// What the person reads under the stopped reply.
        var notice: String {
            switch self {
            case .steps(let n): "Linda stopped this reply after \(n) steps, the limit in Settings › General. Continue picks it up again."
            case .minutes(let n): "Linda stopped this reply after \(n) minutes, the limit in Settings › General. Continue picks it up again."
            case .summaries(let n): "Linda stopped this reply after its context was summarized \(n) times, the limit in Settings › General. Continue picks it up again."
            }
        }
    }

    /// Which limit a running reply has reached, if any: steps first, then summaries, then time.
    func reached(steps made: Int, seconds: TimeInterval, summaries done: Int) -> Reason? {
        if steps > 0, made >= steps { return .steps(steps) }
        if summaries > 0, done >= summaries { return .summaries(summaries) }
        if minutes > 0, seconds >= Double(minutes) * 60 { return .minutes(minutes) }
        return nil
    }

    /// The tool calls in a reply's output.
    static func steps(in output: [JSONValue]) -> Int {
        output.reduce(0) { $0 + ($1["type"]?.string == "function_call" ? 1 : 0) }
    }

    static func label(_ value: Int, unit: String) -> String {
        value == 0 ? "Off" : "\(value) \(unit)"
    }
}
