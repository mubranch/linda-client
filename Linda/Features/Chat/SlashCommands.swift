import Foundation

/// A row in the `/` and `$` pickers: a saved prompt, or a skill.
enum SlashItem: Hashable, Identifiable {
    case prompt(PromptCommand)
    case skill(SkillItem)

    var id: String {
        switch self {
        case .prompt(let prompt): "prompt:" + prompt.id
        case .skill(let skill): "skill:" + skill.id
        }
    }
}

/// Slash commands, as in Open WebUI: typing `/` at the start of a word lists the saved prompts and the
/// skills, and `$` lists the skills alone. Picking a prompt puts its content in place of the word;
/// picking a skill takes the word away and mentions the skill (see `SkillMentions`).
enum SlashCommands {
    /// What opened the picker.
    enum Trigger: Character {
        /// Prompts and skills.
        case slash = "/"
        /// Skills only.
        case dollar = "$"
    }

    /// The `/word` or `$word` being typed at the end of the text, trigger included, or nil when the last
    /// word doesn't start with one (or the text ends in a space, so no word is being typed). A `$` before
    /// a digit is a price ("$5"), not a skill.
    static func token(in text: String) -> Substring? {
        guard let last = text.last, !last.isWhitespace else { return nil }
        let start = text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
        let token = text[start...]
        switch token.first {
        case "/": return token
        case "$": return token.dropFirst().first?.isNumber == true ? nil : token
        default: return nil
        }
    }

    /// Which picker the word being typed opens, if any.
    static func trigger(in text: String) -> Trigger? {
        token(in: text).flatMap { $0.first }.flatMap(Trigger.init(rawValue:))
    }

    /// What's typed after the trigger, for filtering.
    static func query(in text: String) -> String? {
        token(in: text).map { String($0.dropFirst()) }
    }

    /// Prompts whose command or name contains the query (any case); those whose command starts
    /// with it come first, then the rest, each by command.
    static func filter(_ prompts: [PromptCommand], query: String) -> [PromptCommand] {
        items(prompts: prompts, skills: [], query: query).compactMap {
            if case .prompt(let prompt) = $0 { prompt } else { nil }
        }
    }

    /// Skills whose id, name or description contains the query (any case); those whose id or name
    /// starts with it come first, then the rest, each by name.
    static func filter(_ skills: [SkillItem], query: String) -> [SkillItem] {
        items(prompts: [], skills: skills, query: query).compactMap {
            if case .skill(let skill) = $0 { skill } else { nil }
        }
    }

    /// One list of prompts and skills matching the query, as the `/` picker shows them: prefix matches
    /// (a prompt's command; a skill's id or name) first, then the rest, each part by command or name,
    /// a prompt ahead of a skill of the same name.
    static func items(prompts: [PromptCommand], skills: [SkillItem], query: String) -> [SlashItem] {
        func has(_ field: String) -> Bool { field.range(of: query, options: .caseInsensitive) != nil }
        func starts(_ field: String) -> Bool { field.range(of: query, options: [.caseInsensitive, .anchored]) != nil }
        var rows: [(item: SlashItem, prefix: Bool, key: String)] = []
        for prompt in prompts where query.isEmpty || has(prompt.command) || has(prompt.name) {
            rows.append((.prompt(prompt), starts(prompt.command), prompt.command))
        }
        for skill in skills where query.isEmpty || has(skill.id) || has(skill.name) || has(skill.description) {
            rows.append((.skill(skill), starts(skill.id) || starts(skill.name), skill.name))
        }
        return rows.enumerated().sorted { a, b in
            if a.element.prefix != b.element.prefix { return a.element.prefix }
            let order = a.element.key.localizedCaseInsensitiveCompare(b.element.key)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element.item)
    }

    /// What the picker shows for the text being typed.
    enum Listing: Equatable {
        /// No `/word` or `$word`, or Escape closed it.
        case hidden
        /// Rows to pick from (never empty).
        case items([SlashItem])
        /// One muted row that can't be picked: loading, nothing matches, or nothing saved yet.
        case message(String)

        var items: [SlashItem] {
            if case .items(let items) = self { items } else { [] }
        }
    }

    /// The picker's contents for `text`. `ready` is whether the first load has ended; until then an empty
    /// list says it's loading. `dismissed` is the word Escape closed the picker for.
    static func listing(text: String, prompts: [PromptCommand], skills: [SkillItem], ready: Bool,
                        dismissed: String? = nil) -> Listing {
        guard let token = token(in: text), String(token) != dismissed,
              let trigger = token.first.flatMap(Trigger.init(rawValue:)) else { return .hidden }
        let query = String(token.dropFirst())
        let found = items(prompts: trigger == .slash ? prompts : [], skills: skills, query: query)
        if !found.isEmpty { return .items(found) }
        if !ready { return .message("Loading…") }
        switch trigger {
        case .slash:
            return prompts.isEmpty && skills.isEmpty
                ? .message("No prompts or skills yet. Add them in Plugins › Prompts and Skills.")
                : .message("No matching prompts or skills")
        case .dollar:
            return skills.isEmpty
                ? .message("No skills yet. Add them in Plugins › Skills.")
                : .message("No matching skills")
        }
    }

    /// The text with the `/word` (or `$word`) being typed replaced by `content`; with no such word,
    /// `content` is added at the end.
    static func replacingToken(in text: String, with content: String) -> String {
        guard let token = token(in: text) else { return text + content }
        return text.replacingCharacters(in: token.startIndex..<token.endIndex, with: content)
    }
}

// MARK: - Skill mentions

/// A skill mentioned in the composer, shown as a chip above the text; it goes out as `<$id|name>`.
struct SkillMention: Hashable, Identifiable {
    var id: String
    var name: String
}

/// Skill mentions in message text, as Open WebUI writes and reads them: `<$id|Name>` (and the older
/// `</id|Name>`). The server loads the mentioned skills for that message and shows the model only the
/// name, so the tokens stay in the saved message; Linda shows them as `$Name`.
enum SkillMentions {
    /// A mention found in text: where it is, the skill's id and the name to show.
    struct Match: Equatable {
        var range: Range<String.Index>
        var id: String
        var label: String
    }

    /// The server's pattern: `<$id>`, `<$id|label>` or `</id|label>`, where an id is lowercase letters,
    /// digits, `_` and `-`, or `terminal:` and anything up to a `|`, `>` or space.
    private static let pattern = #/<(?:\$([a-z0-9_\-]+|terminal:[^|>\s]+)(?:\|([^>]*))?|/([a-z0-9_\-]+|terminal:[^|>\s]+)\|([^>]*))>/#

    /// The token for a mention. A `>` would end it early, and a line break has no place in a chip, so
    /// both leave the name.
    static func token(for mention: SkillMention) -> String {
        let name = mention.name.filter { $0 != ">" && !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return "<$\(mention.id)|\(name.isEmpty ? mention.id : name)>"
    }

    /// The text to send: each mention's token, space-separated, ahead of what was typed. Mentions with
    /// no text are a message of their own (the server turns them into the skills' names).
    static func outgoing(_ text: String, mentions: [SkillMention]) -> String {
        guard !mentions.isEmpty else { return text }
        let tokens = mentions.map { token(for: $0) }.joined(separator: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? tokens : tokens + " " + text
    }

    /// The mentions in `text`, in order. A labelled token is always one; a bare `<$id>` only when the id
    /// is one of `skills` (shown by its name), so Perl's `<$fh>` and the like stay as written.
    static func matches(in text: String, skills: [SkillItem] = []) -> [Match] {
        guard text.contains("<") else { return [] }
        return text.matches(of: pattern).compactMap { match in
            guard let id = (match.output.1 ?? match.output.3).map(String.init) else { return nil }
            let label = (match.output.2 ?? match.output.4).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let known = skills.first { $0.id == id }?.name
            if label == nil && known == nil { return nil }
            let shown = label.flatMap { $0.isEmpty ? nil : $0 } ?? known ?? id
            return Match(range: match.range, id: id, label: shown)
        }
    }

    /// The text as a person reads it: each mention as `$Name`.
    static func readable(_ text: String, skills: [SkillItem] = []) -> String {
        var result = text
        for match in matches(in: text, skills: skills).reversed() {
            result.replaceSubrange(match.range, with: "$" + match.label)
        }
        return result
    }

    /// Splits a saved message into what was typed and its mentions (each skill once, in order), for
    /// editing it in the composer: the tokens leave the text, with the space that followed each.
    static func extract(_ text: String, skills: [SkillItem] = []) -> (text: String, mentions: [SkillMention]) {
        let found = matches(in: text, skills: skills)
        guard !found.isEmpty else { return (text, []) }
        var result = text
        for match in found.reversed() {
            var end = match.range.upperBound
            let startsWord = match.range.lowerBound == text.startIndex || text[text.index(before: match.range.lowerBound)].isWhitespace
            if startsWord, end < text.endIndex, text[end] == " " { end = text.index(after: end) }
            result.replaceSubrange(match.range.lowerBound..<end, with: "")
        }
        var seen: Set<String> = []
        let mentions = found.compactMap { seen.insert($0.id).inserted ? SkillMention(id: $0.id, name: $0.label) : nil }
        return (result.trimmingCharacters(in: .whitespacesAndNewlines), mentions)
    }
}

// MARK: - System variables

/// What a prompt's system variables (`{{CURRENT_DATE}}`, `{{USER_NAME}}`, …) are filled with.
/// Each is passed in, so tests can fix the date, time zone and clipboard.
struct PromptContext {
    var date = Date()
    var timeZone = TimeZone.current
    var clipboard: String?
    var userName: String?
    var userEmail: String?
    var userRole: String?
    var userLanguage: String?
    var userBio: String?
    var userGender: String?
    /// yyyy-MM-dd.
    var userBirthDate: String?
    var userLocation: String?

    /// The system variables Open WebUI fills in itself; they are never asked for in the input form,
    /// even when left as they are (no clipboard text, no birth date).
    static let systemNames: Set<String> = [
        "CLIPBOARD", "CURRENT_DATE", "CURRENT_TIME", "CURRENT_DATETIME", "CURRENT_WEEKDAY", "CURRENT_TIMEZONE",
        "USER_NAME", "USER_EMAIL", "USER_ROLE", "USER_LANGUAGE", "USER_BIO", "USER_GENDER", "USER_BIRTH_DATE",
        "USER_AGE", "USER_LOCATION",
    ]

    /// The text with every system variable that has a value filled in; those without one are left as typed.
    func apply(to text: String) -> String {
        guard text.contains("{{") else { return text }
        var values: [String: String?] = [
            "CLIPBOARD": clipboard,
            "CURRENT_DATE": format("yyyy-MM-dd"),
            "CURRENT_TIME": format("HH:mm:ss"),
            "CURRENT_DATETIME": format("yyyy-MM-dd HH:mm:ss"),
            "CURRENT_WEEKDAY": format("EEEE"),
            "CURRENT_TIMEZONE": timeZone.identifier,
            "USER_NAME": userName, "USER_EMAIL": userEmail, "USER_ROLE": userRole,
            "USER_LANGUAGE": userLanguage, "USER_BIO": userBio, "USER_GENDER": userGender,
            "USER_BIRTH_DATE": userBirthDate, "USER_LOCATION": userLocation,
        ]
        values["USER_AGE"] = age.map(String.init)
        var result = text
        for (name, value) in values {
            guard let value, !value.isEmpty else { continue }
            result = result.replacingOccurrences(of: "{{\(name)}}", with: value)
        }
        return result
    }

    /// Whole years from the birth date to `date`.
    var age: Int? {
        guard let userBirthDate, let birth = Self.formatter("yyyy-MM-dd", timeZone).date(from: userBirthDate) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year], from: birth, to: date).year
    }

    private func format(_ pattern: String) -> String { Self.formatter(pattern, timeZone).string(from: date) }

    static func formatter(_ pattern: String, _ timeZone: TimeZone = .current) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter
    }
}

// MARK: - Input variables

/// A custom variable in a prompt, `{{name}}` or `{{name | type:prop=value:required}}`, asked for in a
/// form before the prompt goes in. Parsed as Open WebUI parses them: the part after `|` is split on
/// colons outside quotes and brackets; the first piece is the type (`type=` optional), the rest are
/// `key=value` properties, where a quoted value loses its quotes and a `[…]` or `{…}` one is read as JSON.
/// A property without a value (`required`) is true.
struct PromptVariable: Hashable {
    var name: String
    /// text, textarea, select, number, checkbox, date, datetime-local, time, month, color, email, url, tel, range, map…
    var type = "text"
    var properties: [String: JSONValue] = [:]

    var label: String { properties["label"]?.string ?? name }
    var placeholder: String? { properties["placeholder"]?.string }
    var defaultValue: String? {
        guard let value = properties["default"] ?? properties["value"] else { return nil }
        return value.bool.map { $0 ? "true" : "false" } ?? value.string
    }
    var isRequired: Bool {
        guard let value = properties["required"] else { return false }
        return value.bool ?? (value.string?.lowercased() == "true")
    }
    var options: [String] { properties["options"]?.array?.compactMap(\.string) ?? [] }
    var min: Double? { number("min") }
    var max: Double? { number("max") }
    var step: Double? { number("step") }

    private func number(_ key: String) -> Double? {
        properties[key]?.double ?? properties[key]?.string.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// `{{ name }}` or `{{ name | definition }}`: a name has no spaces, `|` or `}`; a definition has no `}`.
    private static let pattern = #/\{\{\s*([^|}\s]+)\s*(?:\|([^}]*))?\}\}/#

    /// The distinct input variables in `text`, in the order they first appear. A name defined with a type
    /// somewhere takes that definition, wherever it first appears. System variable names are left out.
    static func parse(_ text: String, excluding excluded: Set<String> = PromptContext.systemNames) -> [PromptVariable] {
        var order: [String] = []
        var found: [String: PromptVariable] = [:]
        var typed: Set<String> = []
        for match in text.matches(of: pattern) {
            let name = String(match.output.1)
            guard !excluded.contains(name) else { continue }
            if found[name] == nil { order.append(name) }
            if let definition = match.output.2.map(String.init), !typed.contains(name) {
                typed.insert(name)
                found[name] = PromptVariable(name: name, definition: definition)
            } else if found[name] == nil {
                found[name] = PromptVariable(name: name)
            }
        }
        return order.compactMap { found[$0] }
    }

    init(name: String, type: String = "text", properties: [String: JSONValue] = [:]) {
        self.name = name
        self.type = type
        self.properties = properties
    }

    /// Reads `type:prop=value:…`, the part after the `|`.
    init(name: String, definition: String) {
        self.name = name
        var parts = Self.split(definition.trimmingCharacters(in: .whitespacesAndNewlines), on: ":")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let first = parts.first {
            if first.hasPrefix("type=") {
                type = String(first.dropFirst(5))
                parts.removeFirst()
            } else if !first.contains("=") {
                if !first.isEmpty { type = first }
                parts.removeFirst()
            }
        }
        for part in parts where !part.isEmpty {
            let pieces = Self.split(part, on: "=")
            let key = pieces[0].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            let value = pieces.dropFirst().joined(separator: "=").trimmingCharacters(in: .whitespaces)
            properties[key] = pieces.count > 1 ? Self.value(value) : .bool(true)
        }
        type = type.trimmingCharacters(in: .whitespaces).lowercased()
        if type.isEmpty { type = "text" }
    }

    /// Splits on `delimiter` outside double quotes and `[]`/`{}` brackets; a backslash escapes the next character.
    static func split(_ text: String, on delimiter: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var depth = 0
        var inString = false
        var escaped = false
        for char in text {
            if escaped { current.append(char); escaped = false; continue }
            if char == "\\" { current.append(char); escaped = true; continue }
            if char == "\"" { inString.toggle(); current.append(char); continue }
            if !inString {
                if char == "[" || char == "{" { depth += 1 } else if char == "]" || char == "}" { depth -= 1 }
                if char == delimiter && depth == 0 { result.append(current); current = ""; continue }
            }
            current.append(char)
        }
        result.append(current)
        return result
    }

    /// A property's value: a quoted string without its quotes, JSON for `[…]` and `{…}`, otherwise the text.
    static func value(_ text: String) -> JSONValue {
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") { return .string(String(text.dropFirst().dropLast())) }
        if text.hasPrefix("[") || text.hasPrefix("{"), let json = try? JSONValue.parse(Data(text.utf8)) { return json }
        return .string(text)
    }

    /// `text` with each variable named in `values`, plain or with a definition, replaced by its value.
    static func substitute(_ text: String, values: [String: String]) -> String {
        text.replacing(pattern) { match in values[String(match.output.1)] ?? String(match.output.0) }
    }

    // MARK: Form values

    /// What a field holds before it's touched: the default, `false` for a checkbox, the current date or
    /// time for date pickers, the minimum for a slider, black for a color.
    func initialValue(now: Date = Date()) -> String {
        if let defaultValue { return defaultValue }
        switch type {
        case "checkbox": return "false"
        case "range": return Self.numberText(min ?? 0)
        case "color": return "#000000"
        default:
            if let format = dateFormat { return PromptContext.formatter(format).string(from: now) }
            return ""
        }
    }

    /// How a date-like type's value is written, as an HTML input would give it.
    var dateFormat: String? {
        switch type {
        case "date": "yyyy-MM-dd"
        case "time": "HH:mm"
        case "datetime-local", "datetime": "yyyy-MM-dd'T'HH:mm"
        case "month": "yyyy-MM"
        default: nil
        }
    }

    /// Whether `value` fills the field: anything typed, and a checked box for a required checkbox.
    func isFilled(_ value: String?) -> Bool {
        guard isRequired else { return true }
        let value = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return type == "checkbox" ? value == "true" : !value.isEmpty
    }

    /// A number without a trailing `.0` for whole values.
    static func numberText(_ value: Double) -> String {
        if let whole = Int(exactly: value) { return String(whole) }
        return String(value)
    }
}
