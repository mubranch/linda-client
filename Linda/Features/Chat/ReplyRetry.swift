import Foundation

/// What Linda does with a reply that ended in an error. Open WebUI has no retry of its own: a failed reply just
/// stops. Linda asks again by itself, up to a number set in Settings › General, but only while the reply has
/// used no tool, since asking again after a tool ran could repeat what it did (a click, a post, a command).
/// A reply that did use one gets a Continue button instead, which goes on from the steps already done.
/// Nothing here is sent to the server; 0 turns the automatic tries off.
nonisolated enum ReplyRetry {
    static let key = "replyRetries"
    /// Two more tries: one covers a model's garbled tool call or a dropped connection, a second a server that
    /// was busy for a moment. More only makes a real fault take longer to show.
    static let defaultCount = 2
    /// What the menu offers; 0 is Off.
    static let choices = [0, 1, 2, 3, 5]

    /// The saved number of tries (the default where nothing was chosen).
    static func saved(_ defaults: UserDefaults = .standard) -> Int {
        defaults.object(forKey: key) == nil ? defaultCount : max(0, defaults.integer(forKey: key))
    }

    static func label(_ value: Int) -> String {
        value == 0 ? "Off" : value == 1 ? "1 time" : "\(value) times"
    }

    /// Whether a reply did anything besides think and write: a tool call, run code, a hand-off. The memory the
    /// server reads by itself before a reply (a hidden call) changes nothing and doesn't count.
    static func toolsRan(in output: [JSONValue]) -> Bool {
        output.contains { item in
            guard let type = item["type"]?.string, type != "message", type != "reasoning" else { return false }
            return item["hidden"]?.bool != true
        }
    }

    /// Words of errors that come back the same however often the request is sent: too much text for the model,
    /// a machine that isn't there, a request the server or the provider refuses, an account or key problem,
    /// a server out of memory.
    private static let lasting = [
        "too long", "context length", "context window", "maximum context", "too many tokens", "too large",
        "unavailable", "not found", "does not exist", "no such",
        "approval", "cancelled", "canceled",
        "unauthorized", "forbidden", "permission", "not allowed", "api key", "authentication",
        "quota", "billing", "insufficient", "credit",
        "content policy", "content_filter", "safety",
        "not supported", "does not support", "unsupported", "bad request", "invalid request",
        "memory", "ram low",
    ]
    private static let lastingStatus = /\b(400|401|402|403|404|405|413|415|422)\b/

    /// Whether asking again could end differently: anything but the errors that last. A model's garbled tool
    /// call, a timeout, a dropped connection or a busy server are the usual ones.
    static func worthRetrying(_ error: String) -> Bool {
        let text = error.lowercased()
        if lasting.contains(where: text.contains) { return false }
        return text.firstMatch(of: lastingStatus) == nil
    }

    /// The wait before a try: one second, then three, then five.
    static func delay(beforeTry attempt: Int) -> Duration {
        .seconds(min(5, max(1, attempt * 2 - 1)))
    }

    /// Whether Linda asks again by itself: tries are left, the error may pass, and no tool ran.
    static func retries(error: String, output: [JSONValue], made: Int, limit: Int) -> Bool {
        made < limit && worthRetrying(error) && !toolsRan(in: output)
    }

    /// What the person reads while Linda asks again.
    static func notice(attempt: Int, limit: Int) -> String {
        limit > 1 ? "That didn't work. Trying again (\(attempt) of \(limit))…" : "That didn't work. Trying again…"
    }

    /// What the person reads beside Continue under a reply that failed after using a tool.
    static let continueHint = "Continue goes on from the steps already done, without running them again."
}
