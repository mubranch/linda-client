import Foundation

/// A skill as Workspace › Skills manages it (GET /api/v1/skills/, GET /api/v1/skills/id/{id}): unlike
/// `SkillItem`, switched-off skills are kept, and the detail carries the SKILL.md instructions.
struct WorkspaceSkill: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var isActive: Bool
    /// Who made it, when the server says (`user.name`, else `user.email`).
    var author: String?
    /// The SKILL.md instructions; only the detail carries them, so nil in the list.
    var content: String?
    /// False when the person can read it but not change it (the detail's `write_access`); nil if not said.
    var writeAccess: Bool?

    nonisolated init?(json: JSONValue) {
        guard let id = json["id"]?.string?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        self.id = id
        let name = json["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name.isEmpty ? id : name
        description = (json["description"]?.string ?? json["meta"]?["description"]?.string ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isActive = json["is_active"]?.bool ?? true
        let user = json["user"]
        author = [user?["name"]?.string, user?["email"]?.string]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        content = json["content"]?.string
        writeAccess = json["write_access"]?.bool
    }

    nonisolated init(id: String, name: String, description: String = "", isActive: Bool = true,
                     author: String? = nil, content: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.isActive = isActive
        self.author = author
        self.content = content
    }

    /// Skills from the list response: a bare array, or a page with `items`.
    nonisolated static func list(from json: JSONValue) -> [WorkspaceSkill] {
        (json.array ?? json["items"]?.array ?? []).compactMap(WorkspaceSkill.init(json:))
    }

    /// What Open WebUI makes of a typed id: lowercased, spaces as hyphens (as its create route does).
    nonisolated static func normalizedID(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
    }

    /// Whether the server accepts the id: it goes into /id/{id}/… paths, so only `[a-z0-9_-]+`.
    nonisolated static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
    }

    /// The id a new skill gets from its name, as Open WebUI's slugify does: accents dropped, whitespace
    /// runs as one hyphen, anything but letters, digits, `-` and `_` left out, lowercased.
    nonisolated static func id(fromName name: String) -> String {
        let folded = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var id = ""
        var pendingHyphen = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { pendingHyphen = true; continue }
            if pendingHyphen { id.append("-"); pendingHyphen = false }
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                id.unicodeScalars.append(scalar)
            }
        }
        return id.lowercased()
    }

    /// The body of POST /skills/create. `meta` is sent empty, as Open WebUI's own editor does.
    nonisolated static func createBody(id: String, name: String, description: String, content: String) -> JSONValue {
        [
            "id": .string(normalizedID(id)),
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "description": .string(description.trimmingCharacters(in: .whitespacesAndNewlines)),
            "content": .string(content),
            "meta": [:],
            "is_active": true,
        ]
    }

    /// The body of POST /skills/id/{id}/update: the same form, keeping the skill's on/off state. `meta`
    /// is left out so the server keeps the skill's tags.
    nonisolated static func updateBody(id: String, name: String, description: String, content: String, isActive: Bool) -> JSONValue {
        [
            "id": .string(id),
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "description": .string(description.trimmingCharacters(in: .whitespacesAndNewlines)),
            "content": .string(content),
            "is_active": .bool(isActive),
        ]
    }
}

/// A SKILL.md file read for import: the YAML frontmatter's `name` and `description`, and the rest as the instructions.
struct SkillFile: Hashable, Sendable {
    var name: String?
    var description: String?
    var content: String

    /// A file without frontmatter is all content. Only plain `key: value` lines are read (quotes taken off);
    /// a file that starts with `---` but never closes it is taken as all content too.
    nonisolated init(_ text: String) {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if lines.first?.hasPrefix("\u{FEFF}") == true { lines[0].removeFirst() }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            content = normalized
            return
        }
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" ") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            guard !value.isEmpty else { continue }
            switch key {
            case "name": name = value
            case "description": description = value
            default: break
            }
        }
        content = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
}

/// A prompt as Workspace › Prompts manages it (GET /api/v1/prompts/): kept even without content, with
/// the server's id when it has one (Open WebUI 0.7 and later address prompts by id).
struct WorkspacePrompt: Identifiable, Hashable, Sendable {
    /// The server's id, or the command as stored for servers that address prompts by command.
    var id: String
    /// Whether `id` is the server's own (id routes) rather than the command (older command routes).
    var hasServerID: Bool
    /// The command without its slash.
    var command: String
    /// The command exactly as the server stores it (older servers keep the slash).
    var storedCommand: String
    var name: String
    var content: String
    var author: String?

    nonisolated init?(json: JSONValue) {
        guard let stored = json["command"]?.string?.trimmingCharacters(in: .whitespaces) else { return nil }
        let command = stored.hasPrefix("/") ? String(stored.dropFirst()) : stored
        guard !command.isEmpty else { return nil }
        self.command = command
        storedCommand = stored
        let serverID = json["id"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        id = serverID ?? stored
        hasServerID = serverID != nil
        name = json["name"]?.string ?? json["title"]?.string ?? command
        content = json["content"]?.string ?? ""
        let user = json["user"]
        author = [user?["name"]?.string, user?["email"]?.string]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }

    nonisolated static func list(from json: JSONValue) -> [WorkspacePrompt] {
        (json.array ?? json["items"]?.array ?? []).compactMap(WorkspacePrompt.init(json:))
    }

    /// A typed command as saved: the slash taken off, whitespace runs as hyphens.
    nonisolated static func normalizedCommand(_ command: String) -> String {
        var command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if command.hasPrefix("/") { command.removeFirst() }
        return command.split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }

    /// What Open WebUI's editor accepts: letters, digits, `-` and `_`.
    nonisolated static func isValidCommand(_ command: String) -> Bool {
        !command.isEmpty && command.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
    }

    /// The body of POST /prompts/create and /prompts/id/{id}/update (Open WebUI's PromptForm). Tags,
    /// data and meta are left out so an update keeps what the server has.
    nonisolated static func body(command: String, name: String, content: String) -> JSONValue {
        [
            "command": .string(normalizedCommand(command)),
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "content": .string(content),
        ]
    }
}
