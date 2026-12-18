import Foundation

/// What Linda tells about automation runs: which runs are new since it last looked (from the socket while it
/// runs, or a background check), what their notification says, and when the next background check is due.
/// Pure decisions, so they're tested without the server or the system.
enum AutomationAnnouncer {
    /// The last run already told about, per automation.
    typealias Marks = [String: String]

    /// The latest runs not told about yet, and the marks with them added. An automation seen for the first
    /// time is marked without telling (its run is old news: it happened before Linda looked), so a fresh
    /// install or sign-in doesn't announce every automation's last run. One seen with no runs yet is marked
    /// empty, so its first run is told about.
    static func newRuns(in items: [AutomationItem], marks: Marks) -> (runs: [(item: AutomationItem, run: AutomationRun)], marks: Marks) {
        var marks = marks
        var runs: [(AutomationItem, AutomationRun)] = []
        for item in items {
            guard let run = item.lastRun else {
                if marks[item.id] == nil { marks[item.id] = "" }
                continue
            }
            defer { marks[item.id] = run.id }
            guard let seen = marks[item.id], seen != run.id else { continue }
            runs.append((item, run))
        }
        return (runs.sorted { $0.1.createdAt < $1.1.createdAt }, marks)
    }

    /// Whether a run gets a notification: notifications and automation notifications on, and Linda not in
    /// front (where the list and the chat show it).
    static func shouldNotify(frontmost: Bool, notificationsOn: Bool, automationsOn: Bool) -> Bool {
        notificationsOn && automationsOn && !frontmost
    }

    struct Notice: Equatable {
        var title: String
        var body: String
        var chatId: String?
    }

    /// "Finished: <the reply's first line>" or "Failed: <why>", titled with the automation's name.
    static func notice(name: String, succeeded: Bool, content: String?, error: String?, chatId: String?) -> Notice {
        func firstLine(_ text: String?) -> String? {
            let line = text?.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            return line.map { $0.count > 180 ? String($0.prefix(179)) + "…" : $0 }
        }
        let title = name.isEmpty ? "Automation" : name
        if succeeded {
            let reply = firstLine(content.map(SpeechPlayer.plainText))
            return Notice(title: title, body: reply.map { "Finished: \($0)" } ?? "Finished", chatId: chatId)
        }
        return Notice(title: title, body: firstLine(error).map { "Failed: \($0)" } ?? "Failed", chatId: chatId)
    }

    /// When the next background check is due: the earliest next run of an active automation, a minute after
    /// it so the run has an answer, never sooner than `minimum` from now (iOS won't run it sooner anyway);
    /// nil when nothing is scheduled.
    static func nextCheck(for items: [AutomationItem], now: Date = Date(), minimum: TimeInterval = 15 * 60) -> Date? {
        let next = items.filter(\.isActive).compactMap(\.nextRunAt).filter { $0 > now.addingTimeInterval(-60) }.min()
        return next.map { max($0.addingTimeInterval(60), now.addingTimeInterval(minimum)) }
    }
}
