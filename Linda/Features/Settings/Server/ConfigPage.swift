import Foundation

/// One server setting on an admin page: where it sits in its group's JSON and how it's edited.
struct ConfigField: Identifiable {
    struct Choice: Hashable {
        var value: String
        var title: String
        init(_ value: String, _ title: String? = nil) {
            self.value = value
            self.title = title ?? value
        }
    }

    enum Kind {
        case toggle
        case text(placeholder: String = "")
        /// A key, token or password: always masked.
        case secret
        /// A whole number. An emptied field saves `empty`.
        case integer(placeholder: String = "")
        case decimal(placeholder: String = "")
        case choice([Choice])
        /// A long text, such as a prompt template.
        case multiline(placeholder: String = "")
        /// A JSON list of strings, edited with commas between them.
        case list(placeholder: String = "")
        /// A JSON object or list, edited as JSON text.
        case json
        /// One model's id.
        case model
        /// Model ids.
        case models(emptyLabel: String = "None")
    }

    var path: ConfigPath
    var title: String
    var detail: String?
    var kind: Kind
    /// What an emptied number or text saves (the server takes null for most, "" for some).
    var empty: JSONValue = .null
    /// An emptied field keeps the value the server has, where the server would store an empty one and
    /// then fail on it (a count it divides by, a model's name it needs).
    var emptyKeeps = false
    /// Shown only when this holds for the group being edited, e.g. only for the chosen engine.
    var when: ((JSONValue) -> Bool)?

    var id: String { path.joined(separator: ".") }

    func keepingWhenEmptied() -> ConfigField {
        var field = self
        field.emptyKeeps = true
        return field
    }

    init(_ path: String..., title: String, detail: String? = nil, kind: Kind, empty: JSONValue = .null,
         when: ((JSONValue) -> Bool)? = nil) {
        self.path = path
        self.title = title
        self.detail = detail
        self.kind = kind
        self.empty = empty
        self.when = when
    }
}

struct ConfigSection: Identifiable {
    var title: String?
    var fields: [ConfigField]
    var when: ((JSONValue) -> Bool)?
    var id: String { (title ?? "") + "/" + (fields.first?.id ?? "") }

    init(_ title: String? = nil, when: ((JSONValue) -> Bool)? = nil, _ fields: [ConfigField]) {
        self.title = title
        self.fields = fields
        self.when = when
    }
}

/// An admin page made of plain settings from one group of the server.
struct ConfigPage {
    var endpoint: ServerConfigEndpoint
    var sections: [ConfigSection]
    /// What saving this page does on the server beyond storing the values, said above its Save button.
    var note: String?

    /// The words a search in Settings matches: every setting's title.
    var keywords: String {
        sections.flatMap { [$0.title ?? ""] + $0.fields.map(\.title) }.joined(separator: " ").lowercased()
    }
}

extension ConfigField {
    /// A condition on another setting of the same group: it is one of `values`.
    static func whenValue(_ path: String..., is values: String...) -> (JSONValue) -> Bool {
        { group in values.contains(group.value(at: path)?.string ?? "") }
    }

    static func whenOn(_ path: String...) -> (JSONValue) -> Bool {
        { group in group.value(at: path)?.bool == true }
    }
}

/// How the text of a number or list field becomes the value that's saved, and back.
enum ConfigFieldText {
    nonisolated static func text(_ value: JSONValue?, list: Bool = false) -> String {
        guard let value else { return "" }
        if list {
            if let items = value.array { return items.compactMap(\.string).joined(separator: ", ") }
            return value.string ?? ""
        }
        switch value {
        case .null: return ""
        case .number(let n):
            if let i = Int(exactly: n) { return String(i) }
            return String(n)
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        default: return ""
        }
    }

    /// nil: not a whole number yet, keep what's typed and save nothing.
    nonisolated static func integer(_ text: String, empty: JSONValue) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return empty }
        return Int(trimmed).map { .number(Double($0)) }
    }

    nonisolated static func decimal(_ text: String, empty: JSONValue) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if trimmed.isEmpty { return empty }
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return .number(value)
    }

    nonisolated static func list(_ text: String) -> JSONValue {
        .array(text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { .string($0) })
    }

    nonisolated static func jsonText(_ value: JSONValue?) -> String {
        guard let value, !value.isNull,
              let data = try? JSONSerialization.data(withJSONObject: value.foundation, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// nil: not JSON yet.
    nonisolated static func json(_ text: String, empty: JSONValue) -> JSONValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return empty }
        return try? JSONValue.parse(Data(trimmed.utf8))
    }
}
