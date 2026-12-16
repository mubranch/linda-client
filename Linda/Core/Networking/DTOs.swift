import Foundation

struct SessionUser: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var email: String
    var role: String
    var token: String?
}

struct ServerConfig: Decodable, Sendable {
    var name: String?
    var version: String?
    var features: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case name, version, features
    }

    func feature(_ key: String) -> Bool { features?[key]?.bool ?? false }
}

/// A plugin: a workspace tool, OpenAPI tool server or MCP server (GET /api/v1/tools/).
struct ToolItem: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var meta: JSONValue?
    var description: String { meta?["description"]?.string ?? "" }
}

/// An Open Terminal machine the user can reach (GET /api/v1/machines/).
struct Machine: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
}

struct AIModel: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var ownedBy: String?
    var description: String?
    /// Filters this model offers as per-chat switches (functions with `toggle`).
    var filters: [ModelFilter] = []
    /// Filters attached to this model in its settings (they run on every chat with it).
    var filterIds: [String] = []
    /// Switchable filters that start switched on in a new chat (model editor › Default filters).
    var defaultFilterIds: [String] = []
    /// Action buttons the model offers under its replies (functions of type action).
    var actions: [ModelAction] = []
    /// A Pipe function's model (or one model of a manifold), served by a function on the server.
    var isPipe = false
    /// Tools attached to this model in its settings; Open WebUI's web app turns them on for every chat with it.
    var toolIds: [String] = []
    /// Open WebUI's Vision capability (model editor › Capabilities); unset means on, as in Open WebUI.
    var vision = true
    /// Whether the model's info has any capabilities set at all (an unset Vision may still be a text-only model).
    var visionExplicit = false
    /// Reasoning efforts the model server says it accepts (`reasoning.supported_efforts`), lowest first.
    var efforts: [String] = []
    /// The model's context window in tokens, when the server or its Open WebUI settings say.
    var contextWindow: Int?

    /// Models served through a cloud bridge carry a provider prefix.
    var isCloudBridge: Bool {
        ["claude/", "copilot/", "gemini/"].contains { id.hasPrefix($0) }
    }

    /// The provider this model comes through, for grouping in the model picker.
    var provider: String {
        if id.hasPrefix("claude/") { return "Claude" }
        if id.hasPrefix("copilot/") { return "Copilot" }
        if id.hasPrefix("gemini/") { return "Antigravity" }
        if let slash = id.firstIndex(of: "/") { return String(id[..<slash]).capitalized }
        return "Local"
    }

    static let providerIcons = ["Local": "desktopcomputer", "Claude": "sparkle", "Copilot": "chevron.left.forwardslash.chevron.right",
                                "Antigravity": "atom"]

    /// The name without the provider prefix and the "(cloud)"/"(local)" tag, for rows inside a provider group.
    var shortName: String {
        var n = name
        for tag in [" (cloud)", " (local)"] where n.hasSuffix(tag) { n.removeLast(tag.count) }
        for prefix in [provider + " ", "Antigravity "] where n.hasPrefix(prefix) && n.count > prefix.count {
            n.removeFirst(prefix.count)
        }
        return n
    }
}

struct ModelFilter: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    /// The filter's `icon` / `icon_url`: a web or data: URL.
    var icon: URL? = nil
    /// Whether the filter has settings each person can change (UserValves).
    var hasUserValves = false
}

/// A button under a reply that runs an Action function (`<function id>` or `<function id>.<sub id>`).
struct ModelAction: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var icon: URL?

    /// The function that owns it, for its settings.
    var functionId: String { id.split(separator: ".", maxSplits: 1).first.map(String.init) ?? id }
}

struct ChatSummary: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var updatedAt: Int
    var createdAt: Int
    var archived: Bool?

    enum CodingKeys: String, CodingKey {
        case id, title, archived
        case updatedAt = "updated_at"
        case createdAt = "created_at"
    }

    var updatedDate: Date { Date(timeIntervalSince1970: TimeInterval(updatedAt > 10_000_000_000 ? updatedAt / 1_000_000_000 : updatedAt)) }
}

struct ChatRecord: Decodable, Sendable {
    var id: String
    var title: String
    var chat: JSONValue
    var pinned: Bool?
    var archived: Bool
    var runIds: [String]?

    enum CodingKeys: String, CodingKey {
        case id, title, chat, pinned, archived
        case runIds = "run_ids"
    }
}

struct KnowledgeBase: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var updatedAt: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, description
        case updatedAt = "updated_at"
    }
}

struct UploadedFile: Decodable, Identifiable, Hashable, Sendable {
    var id: String
    var filename: String
    var meta: JSONValue?
    var data: JSONValue?
    var updatedAt: Int?

    enum CodingKeys: String, CodingKey {
        case id, filename, meta, data
        case updatedAt = "updated_at"
    }

    var name: String { meta?["name"]?.string ?? filename }

    var size: Int? { meta?["size"]?.int }
    var contentType: String? { meta?["content_type"]?.string }
    var status: String? { data?["status"]?.string }
}

/// Either a page-style `{items: [...]}` response or a bare array.
struct ItemsOrArray<T: Decodable>: Decodable {
    var items: [T]

    init(from decoder: Decoder) throws {
        if let array = try? [T](from: decoder) {
            items = array
        } else {
            items = try ItemsWrapper<T>(from: decoder).items
        }
    }
}

struct ItemsWrapper<T: Decodable>: Decodable {
    var items: [T]
}
