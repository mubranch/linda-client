import Foundation

/// Open WebUI's built-in authoring functions, switched per model with `meta.builtinTools[category]`.
/// A missing key means on, so Linda writes false for every model unless the person turns one on.
enum AuthoringKind: String, CaseIterable, Identifiable {
    /// create_tool: saving a tool runs its Python on the server.
    case tools
    /// create_skill, update_skill_files.
    case skills
    /// manage_model: edits any model, including these switches.
    case models
    /// search_notes, view_note, manage_note: models writing into Notes on their own.
    case notes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tools: "Tool authoring"
        case .skills: "Skill authoring"
        case .models: "Model editing"
        case .notes: "Notes"
        }
    }
    var detail: String {
        switch self {
        case .tools: "create_tool. Saving a tool runs its Python on the server."
        case .skills: "create_skill and update_skill_files."
        case .models: "manage_model. Can change any model's tools, prompts and these switches."
        case .notes: "search_notes, view_note and manage_note. Lets the model read and write your notes."
        }
    }
}

/// Each model's switches as Open WebUI has them saved.
struct AuthoringState: Identifiable, Hashable {
    var id: String
    var name: String
    /// nil when the model has no saved row (so Open WebUI treats every switch as on).
    var flags: [String: Bool]?
    func isOn(_ kind: AuthoringKind) -> Bool { flags?[kind.rawValue] ?? true }
    var allOff: Bool { AuthoringKind.allCases.allSatisfy { !isOn($0) } }
}

@MainActor
enum Authoring {
    /// Meta fields the server keeps by itself when they are left out (and checks when sent).
    private static let keptByServer = ["profile_image_url", "background_image_url", "voice_avatar", "chat_variables_schema"]

    /// Reads every model's switches back from the server.
    static func states(api: APIClient, models: [AIModel]) async throws -> [AuthoringState] {
        let rows = try await api.modelRows()
        let byId = Dictionary(rows.compactMap { row in row["id"]?.string.map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
        return models.map { model in
            let flags = byId[model.id].map { row -> [String: Bool] in
                var flags: [String: Bool] = [:]
                for (key, value) in row["meta"]?["builtinTools"]?.object ?? [:] { flags[key] = value.bool }
                return flags
            }
            return AuthoringState(id: model.id, name: model.name, flags: flags)
        }
    }

    /// Sets switches on one model, keeping everything else in its row. A model without a row gets one
    /// that only carries the switches. `onlyMissing` leaves switches the model already has alone.
    static func set(_ values: [AuthoringKind: Bool], model: AIModel, rows: [String: JSONValue],
                    onlyMissing: Bool, api: APIClient) async throws -> Bool {
        if let row = rows[model.id] {
            guard case .object(var meta) = row["meta"] ?? .object([:]) else { return false }
            var builtin = meta["builtinTools"]?.object ?? [:]
            var changed = false
            for (kind, on) in values where !(onlyMissing && builtin[kind.rawValue] != nil) {
                if builtin[kind.rawValue]?.bool != on { builtin[kind.rawValue] = .bool(on); changed = true }
            }
            guard changed else { return false }
            meta["builtinTools"] = .object(builtin)
            for key in keptByServer { meta[key] = nil }
            var params = row["params"]?.object ?? [:]
            params["model_controls"] = nil  // left out, the server keeps the saved ones
            var body: [String: JSONValue] = [
                "id": .string(model.id),
                "name": row["name"] ?? .string(model.name),
                "meta": .object(meta),
                "params": .object(params),
                "commit_message": .string("Linda: built-in authoring switches"),
            ]
            body["base_model_id"] = row["base_model_id"] ?? .null
            try await api.updateModelRow(.object(body))
            return true
        }
        // A connection model with no row: an override with the same id and name, carrying only the switches.
        var builtin: [String: JSONValue] = [:]
        for kind in AuthoringKind.allCases { builtin[kind.rawValue] = .bool(values[kind] ?? false) }
        try await api.createModelRow(.object([
            "id": .string(model.id),
            "base_model_id": .string(model.id),  // the server stores an override of itself as no base
            "name": .string(model.name),
            "meta": .object(["builtinTools": .object(builtin)]),
            "params": .object([:]),
            "commit_message": .string("Linda: built-in authoring switches"),
        ]))
        return true
    }

    /// A copy of the model rows as they were, before the first change, so nothing is lost if a write goes wrong.
    private static func backup(_ rows: [JSONValue]) {
        #if os(macOS)
        let url = AppPaths.support.appending(path: "model-rows-before-authoring.json")
        guard !FileManager.default.fileExists(atPath: url.path),
              let data = try? JSONEncoder().encode(JSONValue.array(rows)) else { return }
        try? data.write(to: url)
        #endif
    }

    /// Turns them all off on every model that doesn't have them set yet. Never turns one on.
    @discardableResult
    static func enforceDefaults(api: APIClient, models: [AIModel]) async throws -> Int {
        let rows = try await api.modelRows()
        backup(rows)
        let byId = Dictionary(rows.compactMap { row in row["id"]?.string.map { ($0, row) } }, uniquingKeysWith: { a, _ in a })
        let off = Dictionary(uniqueKeysWithValues: AuthoringKind.allCases.map { ($0, false) })
        var changed = 0
        for model in models {
            if try await set(off, model: model, rows: byId, onlyMissing: true, api: api) { changed += 1 }
        }
        return changed
    }
}
