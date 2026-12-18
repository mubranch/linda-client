import Foundation
import Observation
import os

// Themes the model saved (the linda_documents tool's save_theme and delete_theme write them on the server)
// and the default theme the person picks in Settings › Slides, kept in their Open WebUI settings so every
// device, chat and the web app's tool calls see the same ones:
//
//     ui.linda_themes = {
//       "version": 1,
//       "slides": [{"id": "acme", "name": "Acme", "description": "Navy and amber for Acme decks",
//                   "tokens": {"base": "midnight", "accent": "#F59E0B", "font": "futura"},
//                   "created_by": "model", "created_at": 1765000000, "updated_at": 1765000000}],
//       "docs": [],
//       "default": {"slides": "acme"}
//     }
//
// A theme's tokens are the deck front matter's keys (`base` is the built-in theme it starts from), so a saved
// theme is exactly what `theme: base` plus those lines would draw. `docs` holds document themes in the same
// shape; keys this version doesn't know are kept as they are.

/// A saved theme: its name, a line about it, and the front matter tokens that make it.
nonisolated struct SavedTheme: Equatable, Hashable, Sendable, Identifiable {
    enum Author: String, Sendable { case model, user }

    /// The slug a deck names it by (`theme: acme`).
    var id: String
    /// How it's shown, as typed.
    var name: String
    var description: String
    /// Front matter keys and values: base, background, text, muted, accent, accent2, surface, font, body-font,
    /// corners, density, title-align.
    var tokens: [String: String]
    var createdBy: Author
    var createdAt: Date?
    var updatedAt: Date?

    /// The keys a theme's tokens may have, in the order they're written.
    static let tokenKeys = ["base", "background", "text", "muted", "accent", "accent2", "surface", "font", "body-font",
                            "corners", "density", "title-align"]

    init(id: String, name: String, description: String = "", tokens: [String: String], createdBy: Author = .user,
         createdAt: Date? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.tokens = tokens
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init?(json: JSONValue) {
        let name = json["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let id = ThemeLibrary.slug(json["id"]?.string ?? name)
        guard !id.isEmpty else { return nil }
        self.id = id
        self.name = name.isEmpty ? id : name
        description = json["description"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var tokens: [String: String] = [:]
        for (key, value) in json["tokens"]?.object ?? [:] {
            if let text = value.string?.trimmingCharacters(in: .whitespaces), !text.isEmpty { tokens[key.lowercased()] = text }
        }
        self.tokens = tokens
        createdBy = Author(rawValue: json["created_by"]?.string ?? "") ?? .user
        createdAt = json["created_at"]?.double.map { Date(timeIntervalSince1970: $0) }
        updatedAt = json["updated_at"]?.double.map { Date(timeIntervalSince1970: $0) }
    }

    var json: JSONValue {
        var object: [String: JSONValue] = [
            "id": .string(id), "name": .string(name), "description": .string(description),
            "tokens": .object(tokens.mapValues { JSONValue.string($0) }), "created_by": .string(createdBy.rawValue),
        ]
        if let createdAt { object["created_at"] = .number(createdAt.timeIntervalSince1970.rounded()) }
        if let updatedAt { object["updated_at"] = .number(updatedAt.timeIntervalSince1970.rounded()) }
        return .object(object)
    }

    /// The built-in theme it starts from.
    var base: SlideThemePreset { tokens["base"].flatMap { SlideThemePreset($0) } ?? .linda }

    /// The deck theme it stands for: its base and every token, as front matter would give them.
    var spec: SlideThemeSpec {
        var fields = tokens
        fields.removeValue(forKey: "base")
        fields["theme"] = base.rawValue
        var spec = SlideThemeSpec(fields: fields)
        spec.preset = base
        spec.name = nil
        return spec
    }
}

/// One theme to show or pick: a built-in one or a saved one.
nonisolated enum ThemeChoice: Hashable, Sendable, Identifiable {
    case builtIn(SlideThemePreset)
    case saved(SavedTheme)

    /// What a deck's `theme:` says to pick it.
    var id: String {
        switch self {
        case .builtIn(let preset): preset.rawValue
        case .saved(let theme): theme.id
        }
    }

    var displayName: String {
        switch self {
        case .builtIn(let preset): preset.rawValue.capitalized
        case .saved(let theme): theme.name
        }
    }

    var spec: SlideThemeSpec {
        switch self {
        case .builtIn(let preset):
            var spec = SlideThemeSpec()
            spec.preset = preset
            return spec
        case .saved(let theme): return theme.spec
        }
    }

}

/// The person's saved themes and default themes, as `ui.linda_themes` holds them.
nonisolated struct ThemeLibrary: Equatable, Sendable {
    /// The key in Open WebUI's `ui` settings.
    static let key = "linda_themes"
    static let version = 1

    var slides: [SavedTheme] = []
    /// Document themes, in the same shape.
    var docs: [SavedTheme] = []
    /// The default theme's name for each kind (`slides`, `docs`).
    var defaults: [String: String] = [:]
    /// Keys this version doesn't know, kept as they are.
    var other: [String: JSONValue] = [:]

    init() {}

    init(json: JSONValue?) {
        guard let object = json?.object else { return }
        slides = Self.themes(object["slides"])
        docs = Self.themes(object["docs"])
        for (kind, value) in object["default"]?.object ?? [:] {
            if let name = value.string?.trimmingCharacters(in: .whitespaces), !name.isEmpty { defaults[kind] = name }
        }
        other = object.filter { !["slides", "docs", "default", "version"].contains($0.key) }
    }

    /// Themes from a list, the first of each id kept.
    private static func themes(_ json: JSONValue?) -> [SavedTheme] {
        var seen: Set<String> = []
        return (json?.array ?? []).compactMap(SavedTheme.init(json:)).filter { seen.insert($0.id).inserted }
    }

    var json: JSONValue {
        var object = other
        object["version"] = .number(Double(Self.version))
        object["slides"] = .array(slides.map(\.json))
        object["docs"] = .array(docs.map(\.json))
        object["default"] = .object(defaults.mapValues { JSONValue.string($0) })
        return .object(object)
    }

    // MARK: The library in use

    private static let shared = OSAllocatedUnfairLock(initialState: ThemeLibrary())

    /// The signed-in person's library, read wherever a deck is drawn or exported. Empty until settings load.
    static var current: ThemeLibrary { shared.withLock { $0 } }

    static func setCurrent(_ library: ThemeLibrary) { shared.withLock { $0 = library } }

    // MARK: Looking up

    /// The saved slide theme a deck's `theme:` names: by id, or by its shown name ignoring case.
    func savedSlideTheme(named name: String) -> SavedTheme? {
        let slug = Self.slug(name)
        let lowered = name.trimmingCharacters(in: .whitespaces).lowercased()
        return slides.first { $0.id == slug } ?? slides.first { $0.name.lowercased() == lowered || Self.slug($0.name) == slug }
    }

    /// The theme a name picks: a built-in one first, then a saved one.
    func slideChoice(named name: String) -> ThemeChoice? {
        if let preset = SlideThemePreset(name) { return .builtIn(preset) }
        return savedSlideTheme(named: name).map { .saved($0) }
    }

    /// The default theme for decks without one, if it still exists.
    var defaultSlideChoice: ThemeChoice? { defaults["slides"].flatMap(slideChoice(named:)) }

    /// Every slide theme: the built-in ones, then the saved ones in the order they were saved.
    var slideChoices: [ThemeChoice] { SlideThemePreset.allCases.map { .builtIn($0) } + slides.map { .saved($0) } }

    /// What a deck's theme comes to: a built-in `theme:` as it is; a saved one, or else the default theme
    /// (for a deck naming none or an unknown one), under the deck's own tokens. The result always has a preset,
    /// so taking it again changes nothing.
    func effective(_ spec: SlideThemeSpec) -> SlideThemeSpec {
        if spec.preset != nil { return spec }
        let named = spec.name.flatMap(savedSlideTheme(named:)).map { ThemeChoice.saved($0) }
        guard let base = named ?? defaultSlideChoice else {
            var plain = spec
            plain.name = nil
            return plain
        }
        return base.spec.overridden(by: spec)
    }

    // MARK: Names

    /// A theme's id from its name: accents dropped, lowercased, runs of anything but letters and digits as
    /// one hyphen, at most 40 characters. The tool makes ids the same way.
    static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var slug = ""
        var pendingHyphen = false
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                if pendingHyphen, !slug.isEmpty { slug.append("-") }
                pendingHyphen = false
                slug.unicodeScalars.append(scalar)
            } else {
                pendingHyphen = true
            }
        }
        return String(slug.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    // MARK: Changing

    /// Makes a theme the default for decks without one; nil goes back to Linda's.
    mutating func setDefaultSlideTheme(_ id: String?) {
        if let id, id != SlideThemePreset.linda.rawValue { defaults["slides"] = id } else { defaults.removeValue(forKey: "slides") }
    }
}

extension SlideThemeSpec {
    /// This theme with every token `other` sets put over it (its preset and name kept).
    nonisolated func overridden(by other: SlideThemeSpec) -> SlideThemeSpec {
        var result = self
        if let value = other.background { result.background = value }
        if let value = other.text { result.text = value }
        if let value = other.muted { result.muted = value }
        if let value = other.accent { result.accent = value }
        if let value = other.accent2 { result.accent2 = value }
        if let value = other.surface { result.surface = value }
        if let value = other.headingFont { result.headingFont = value }
        if let value = other.bodyFont { result.bodyFont = value }
        if let value = other.corners { result.corners = value }
        if let value = other.density { result.density = value }
        if let value = other.titleAlign { result.titleAlign = value }
        return result
    }
}

/// The signed-in person's library for views, so a slide redraws when a theme is saved, renamed or made the
/// default. It also sets `ThemeLibrary.current`, which exports and other code off the main thread read.
@Observable
final class SlideThemeStore {
    static let shared = SlideThemeStore()

    private(set) var library = ThemeLibrary()

    func update(_ library: ThemeLibrary) {
        guard library != self.library else { return }
        self.library = library
        ThemeLibrary.setCurrent(library)
    }
}
