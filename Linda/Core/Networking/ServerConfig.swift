import Foundation

/// A place in a settings group's JSON: its keys from the top down.
typealias ConfigPath = [String]

extension JSONValue {
    nonisolated func value(at path: ConfigPath) -> JSONValue? {
        var value: JSONValue? = self
        for key in path { value = value?[key] }
        return value
    }

    /// This value with `path` set, making the objects on the way that aren't there.
    nonisolated func setting(_ path: ConfigPath, to value: JSONValue) -> JSONValue {
        guard let key = path.first else { return value }
        var object = self.object ?? [:]
        object[key] = (object[key] ?? .object([:])).setting(Array(path.dropFirst()), to: value)
        return .object(object)
    }
}

/// Putting an admin's edits onto what the server holds now. Open WebUI saves a settings group whole, so what
/// goes back is the server's current group with only the edited places replaced: a setting Linda doesn't show,
/// or one somebody else changed meanwhile, is sent back as the server has it.
enum ServerConfigMerge {
    struct Result: Equatable, Sendable {
        var merged: JSONValue
        /// Edited places the server also changed since they were loaded, to another value than the edit.
        var conflicts: [ConfigPath]
    }

    /// `base`: the group as loaded; `mine`: the edited copy; `theirs`: the server's group now; `paths`: the
    /// places that were edited.
    nonisolated static func merge(base: JSONValue, mine: JSONValue, theirs: JSONValue, paths: Set<ConfigPath>) -> Result {
        var merged = theirs
        var conflicts: [ConfigPath] = []
        for path in paths.sorted(by: { $0.joined(separator: ".") < $1.joined(separator: ".") }) {
            let was = base.value(at: path), now = theirs.value(at: path), edit = mine.value(at: path)
            guard edit != was else { continue }
            if now != was, now != edit { conflicts.append(path) }
            merged = merged.setting(path, to: edit ?? .null)
        }
        return Result(merged: merged, conflicts: conflicts)
    }

    /// The group as it is posted: without the keys that only the answer carries.
    nonisolated static func body(_ group: JSONValue, dropping keys: [String], renaming names: [String: String] = [:]) -> JSONValue {
        guard var object = group.object else { return group }
        for key in keys { object[key] = nil }
        // A group the server reads under one name and takes back under another.
        for (from, to) in names { if let value = object.removeValue(forKey: from) { object[to] = value } }
        return .object(object)
    }
}

/// Where a settings group is read and where it is saved.
struct ServerConfigEndpoint: Hashable, Sendable {
    var get: String
    var post: String
    /// Keys of the answer that aren't settings and don't go back.
    var answerOnly: [String] = ["status"]
    /// Top-level keys the server answers under one name and takes back under another.
    var postNames: [String: String] = [:]
    /// Top-level keys sent only when edited: the server acts on their mere presence (the two-factor keys
    /// make it check the session, and refuse an API key's request).
    var onlyIfEdited: [String] = []

    nonisolated init(get: String, post: String, answerOnly: [String] = ["status"], postNames: [String: String] = [:],
                     onlyIfEdited: [String] = []) {
        self.onlyIfEdited = onlyIfEdited
        self.get = get
        self.post = post
        self.answerOnly = answerOnly
        self.postNames = postNames
    }

    /// Read and saved at one address.
    nonisolated init(_ path: String) { self.init(get: path, post: path) }
}

/// One settings group of the server, as an admin edits it: loaded whole, edited in a copy, saved whole.
@Observable
final class ServerConfigStore {
    enum Phase: Equatable { case loading, ready, failed(String) }

    let endpoint: ServerConfigEndpoint
    private(set) var phase: Phase = .loading
    /// The group as the server last gave it.
    private(set) var base: JSONValue = .null
    /// The copy being edited.
    private(set) var draft: JSONValue = .null
    private(set) var saving = false
    /// Why the last save didn't happen, in words for the person.
    var error: String?
    /// Edited places somebody else changed on the server meanwhile. Saving again replaces them.
    private(set) var conflicts: [ConfigPath] = []
    @ObservationIgnored private var touched: Set<ConfigPath> = []
    @ObservationIgnored private var acceptedConflicts: [ConfigPath]?

    init(endpoint: ServerConfigEndpoint) { self.endpoint = endpoint }

    var isDirty: Bool {
        // Both are read before the edited places are looked at: with none edited yet nothing else would be
        // read, and a view showing Save would never hear of the first edit.
        let base = base, draft = draft
        return touched.contains { base.value(at: $0) != draft.value(at: $0) }
    }

    func value(_ path: ConfigPath) -> JSONValue? { draft.value(at: path) }

    func set(_ path: ConfigPath, _ value: JSONValue) {
        guard draft.value(at: path) != value else { return }
        draft = draft.setting(path, to: value)
        touched.insert(path)
    }

    func revert() {
        draft = base
        touched = []
        conflicts = []
        acceptedConflicts = nil
        error = nil
    }

    func load(api: APIClient) async {
        do {
            let group: JSONValue = try await api.get(endpoint.get)
            // A reload keeps edits in progress.
            let edits = touched.filter { base.value(at: $0) != draft.value(at: $0) }
            var next = group
            for path in edits { next = next.setting(path, to: draft.value(at: path) ?? .null) }
            base = group
            draft = next
            touched = edits
            phase = .ready
        } catch {
            if phase != .ready { phase = .failed(Self.message(for: error, saving: false)) }
        }
    }

    /// Saves the edits. Returns whether the server took them.
    @discardableResult
    func save(api: APIClient) async -> Bool {
        guard isDirty, !saving else { return false }
        saving = true
        defer { saving = false }
        do {
            let theirs: JSONValue = try await api.get(endpoint.get)
            let result = ServerConfigMerge.merge(base: base, mine: draft, theirs: theirs, paths: touched)
            if !result.conflicts.isEmpty, result.conflicts != acceptedConflicts {
                // Say so once; the next Save replaces the server's values.
                conflicts = result.conflicts
                acceptedConflicts = result.conflicts
                error = nil
                return false
            }
            let _: JSONValue = try await api.post(endpoint.post, body: ServerConfigMerge.body(result.merged, dropping: endpoint.answerOnly + endpoint.onlyIfEdited.filter { key in !touched.contains([key]) || result.merged[key] == theirs[key] },
                                                                                     renaming: endpoint.postNames))
            // The server's own reading of what was saved (it trims and fills in defaults).
            let saved: JSONValue = (try? await api.get(endpoint.get)) ?? result.merged
            base = saved
            draft = saved
            touched = []
            conflicts = []
            acceptedConflicts = nil
            error = nil
            return true
        } catch {
            self.error = Self.message(for: error, saving: true)
            return false
        }
    }

    /// What a failed load or save says.
    nonisolated static func message(for error: Error, saving: Bool) -> String {
        let nothing = saving ? " Nothing was saved." : ""
        if let api = error as? APIError {
            switch api.status {
            case 401, 403:
                return "The server refused: this account isn't an admin there." + nothing
            case 400, 422:
                return saving ? "The server didn't accept these values: \(api.message). Nothing was saved."
                              : "The server didn't answer this request: \(api.message)."
            case 404:
                return "This server doesn't have these settings (it may run another Open WebUI version)." + nothing
            default:
                return "The server answered with an error (\(api.status)): \(api.message)." + nothing
            }
        }
        if error is URLError {
            return "Couldn't reach the server: \(error.localizedDescription)" + nothing
        }
        return (saving ? "Couldn't save: " : "Couldn't load: ") + error.localizedDescription
    }
}
