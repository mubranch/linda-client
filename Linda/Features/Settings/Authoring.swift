import Foundation

/// Open WebUI's built-in authoring functions, switched per model with `meta.builtinTools[category]`, and the
/// built-in canvas and artifact functions, which make things Linda doesn't show (its own artifacts are the
/// documents and slide decks of Linda Artifacts). A missing key means on, so Linda writes false for every
/// model unless the person turns one on.
enum AuthoringKind: String, CaseIterable, Identifiable {
    /// manage_tool: creating or revising a tool runs its Python on the server.
    case tools
    /// create_skill, update_skill_files.
    case skills
    /// manage_model: edits any model, including these switches.
    case models
    /// search_notes, manage_note: models reading and writing Notes on their own.
    case notes
    /// search_canvases, manage_canvas: Open WebUI's canvases, which Linda doesn't open.
    case canvas
    /// search_artifacts, manage_artifact: Open WebUI's saved pages and apps, which Linda doesn't open.
    case artifacts
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tools: "Tool authoring"
        case .skills: "Skill authoring"
        case .models: "Model editing"
        case .notes: "Notes"
        case .canvas: "Canvases"
        case .artifacts: "Web artifacts"
        }
    }
    var detail: String {
        switch self {
        case .tools: "manage_tool. Creating or revising a tool runs its Python on the server."
        case .skills: "create_skill and update_skill_files."
        case .models: "manage_model. Can change any model's tools, prompts and these switches."
        case .notes: "search_notes and manage_note. Lets the model read and write your notes."
        case .canvas: "search_canvases and manage_canvas. Canvases only open in Open WebUI on the web, not in Linda."
        case .artifacts: "search_artifacts and manage_artifact: Open WebUI's saved pages and apps, which only open on the web. Linda's documents and slides don't need it."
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
            try await api.updateModelRow(updatedRow(row, meta: meta, commit: "Linda: built-in authoring switches"))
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

    /// Renames a model for everyone on the server, as Open WebUI's model editor does: the saved row keeps
    /// everything else; a connection model without one gets an override carrying the name, with every
    /// authoring switch off.
    static func rename(_ model: AIModel, to name: String, api: APIClient) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let rows = try await api.modelRows()
        backup(rows)
        if let row = rows.first(where: { $0["id"]?.string == model.id }) {
            guard let meta = (row["meta"] ?? .object([:])).object else { return }
            try await api.updateModelRow(updatedRow(row, name: name, meta: meta, commit: "Linda: renamed"))
            return
        }
        let off = Dictionary(uniqueKeysWithValues: AuthoringKind.allCases.map { ($0.rawValue, JSONValue.bool(false)) })
        try await api.createModelRow(.object([
            "id": .string(model.id),
            "base_model_id": .string(model.id),
            "name": .string(name),
            "meta": .object(["builtinTools": .object(off)]),
            "params": .object([:]),
            "commit_message": .string("Linda: renamed"),
        ]))
    }

    /// Sets one of Open WebUI's model capabilities (model editor › Capabilities, such as `image_generation`)
    /// for everyone on the server, as Open WebUI's model editor does: the saved row keeps everything else;
    /// a connection model without one gets an override carrying the capability, with every authoring switch off.
    static func setCapability(_ key: String, on: Bool, model: AIModel, api: APIClient) async throws {
        let rows = try await api.modelRows()
        backup(rows)
        let commit = "Linda: \(key) \(on ? "on" : "off")"
        if let row = rows.first(where: { $0["id"]?.string == model.id }) {
            guard let meta = (row["meta"] ?? .object([:])).object else { return }
            try await api.updateModelRow(updatedRow(row, meta: withCapability(meta, key, on: on), commit: commit))
            return
        }
        let off = Dictionary(uniqueKeysWithValues: AuthoringKind.allCases.map { ($0.rawValue, JSONValue.bool(false)) })
        try await api.createModelRow(.object([
            "id": .string(model.id),
            "base_model_id": .string(model.id),
            "name": .string(model.name),
            "meta": .object(withCapability(["builtinTools": .object(off)], key, on: on)),
            "params": .object([:]),
            "commit_message": .string(commit),
        ]))
    }

    /// The meta with one capability set, keeping the model's other capabilities.
    static func withCapability(_ meta: [String: JSONValue], _ key: String, on: Bool) -> [String: JSONValue] {
        var meta = meta
        var capabilities = meta["capabilities"]?.object ?? [:]
        capabilities[key] = .bool(on)
        meta["capabilities"] = .object(capabilities)
        return meta
    }

    /// The update body for a saved row: the whole row as the server has it (`is_active`, `access_grants`,
    /// the other `meta` keys), with only the name, meta and commit message changed, so servers that replace
    /// the row on update keep the rest. The fields in `keptByServer` are left out: the server keeps those.
    static func updatedRow(_ row: JSONValue, name: String? = nil, meta: [String: JSONValue], commit: String) -> JSONValue {
        var body = row.object ?? [:]
        if let name { body["name"] = .string(name) }
        var meta = meta
        for key in keptByServer { meta[key] = nil }
        body["meta"] = .object(meta)
        var params = row["params"]?.object ?? [:]
        params["model_controls"] = nil  // left out, the server keeps the saved ones
        body["params"] = .object(params)
        body["base_model_id"] = row["base_model_id"] ?? .null
        body["commit_message"] = .string(commit)
        return .object(body)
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
        var failures: [(id: String, error: Error)] = []
        for model in models {
            // One model the server rejects mustn't stop the pass for the ones after it.
            do {
                if try await set(off, model: model, rows: byId, onlyMissing: true, api: api) { changed += 1 }
            } catch {
                failures.append((model.id, error))
                print("Linda: authoring switches failed for \(model.id):", error.localizedDescription)
            }
        }
        // Only a pass where every model failed is an error (so the caller retries it later).
        if let first = failures.first, failures.count == models.count { throw first.error }
        return changed
    }
}
