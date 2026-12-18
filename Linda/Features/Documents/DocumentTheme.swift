import Foundation

// A document's look, kept in its Markdown's front matter as a deck's is, so versions, the model's view of the
// document and edits keep working. The model picks it; the person only picks the default in Settings › Docs.
//
//     ---
//     theme: editorial
//     accent: "#9E2B25"
//     heading-style: rule
//     cover: true
//     title: The Long Game
//     subtitle: Notes on patient strategy
//     author: Ada Park
//     date: March 2026
//     ---
//
// Colors, fonts and the contrast guard are the slides' own (SlideColor, SlideFont, SlideResolvedTheme), so a
// color or font the model knows from decks means the same here. Parsing is forgiving, since it runs on every
// streamed chunk: an unknown key, theme, color or font is ignored.

/// How wide the text runs.
nonisolated enum DocMeasure: String, CaseIterable, Sendable {
    case narrow, normal, wide

    init?(_ text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "narrow", "compact", "small", "short": self = .narrow
        case "normal", "medium", "default", "regular": self = .normal
        case "wide", "large", "full", "long": self = .wide
        default: return nil
        }
    }

    /// The text column's width in the panel, in points.
    var points: Double {
        switch self {
        case .narrow: 600
        case .normal: 720
        case .wide: 880
        }
    }

    /// The text column's width on a Letter page, in inches (the side margins make up the rest of 8.5).
    var pageInches: Double {
        switch self {
        case .narrow: 6
        case .normal: 7
        case .wide: 7.5
        }
    }
}

/// How headings are set apart.
nonisolated enum DocHeadingStyle: String, CaseIterable, Sendable {
    /// Weight and size only.
    case plain
    /// A hairline under top-level headings.
    case rule
    /// An accent bar beside top-level headings.
    case accentBar = "accent-bar"
    /// Small capitals with wide tracking.
    case caps

    init?(_ text: String) {
        let key = text.lowercased().filter { $0.isLetter }
        switch key {
        case "plain", "none", "simple", "default": self = .plain
        case "rule", "underline", "line", "ruled", "border": self = .rule
        case "accentbar", "bar", "accent", "sidebar", "leftbar": self = .accentBar
        case "caps", "smallcaps", "uppercase", "allcaps": self = .caps
        default: return nil
        }
    }
}

/// The named document themes.
nonisolated enum DocThemePreset: String, CaseIterable, Sendable {
    /// Linda's own page: white or near-black following the system appearance, in the reading type.
    case linda
    /// Crisp white, navy text, a blue accent, Avenir headings over a rule.
    case report
    /// Warm ivory, Baskerville headings, Charter text, a deep red accent, a narrow column.
    case editorial
    /// Plain black on white in Helvetica, headings in small capitals.
    case memo
    /// Cool white, slate text, a teal accent bar, a wide column for code and tables.
    case technical
    /// White, Palatino throughout, a scholarly blue, a narrow column.
    case academic
    /// Soft cream, brown text, burnt orange, Futura headings over Avenir.
    case warm
    /// Near-black with light text and a sky-blue accent.
    case dark

    init?(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
        guard let preset = DocThemePreset(rawValue: key) ?? Self.aliases[key] else { return nil }
        self = preset
    }

    /// Other names the built-in themes answer to; no saved document theme may take one.
    static let aliases: [String: DocThemePreset] = [
        "default": .linda, "light": .linda, "auto": .linda, "system": .linda, "plain": .linda,
        "business": .report, "corporate": .report, "professional": .report,
        "serif": .editorial, "magazine": .editorial, "essay": .editorial, "literary": .editorial,
        "minimal": .memo, "letter": .memo, "monochrome": .memo,
        "docs": .technical, "engineering": .technical, "code": .technical, "spec": .technical,
        "paper": .academic, "scholarly": .academic, "thesis": .academic, "research": .academic,
        "cozy": .warm, "cream": .warm, "friendly": .warm,
        "night": .dark, "midnight": .dark, "black": .dark,
    ]

    /// Whether the theme follows the system appearance; every other theme has fixed colors.
    var followsAppearance: Bool { self == .linda }

    func palette(dark: Bool) -> SlidePalette {
        func p(_ bg: UInt32, _ text: UInt32, _ muted: UInt32, _ accent: UInt32, _ accent2: UInt32, _ surface: UInt32) -> SlidePalette {
            let background = SlideColor(hex: bg), textColor = SlideColor(hex: text)
            return SlidePalette(background: background, text: textColor, muted: SlideColor(hex: muted), accent: SlideColor(hex: accent),
                                accent2: SlideColor(hex: accent2), surface: SlideColor(hex: surface),
                                hairline: textColor.withAlpha(background.isDark ? 0.16 : 0.13))
        }
        switch self {
        case .linda:
            if dark {
                return SlidePalette(background: SlideColor(hex: 0x1A1A1A), text: SlideColor(hex: 0xECECEC), muted: SlideColor(hex: 0x9A9A9A),
                                    accent: SlideColor(hex: 0x8FB4D6), accent2: SlideColor(hex: 0xE39A78),
                                    surface: SlideColor.white.withAlpha(0.06), hairline: SlideColor.white.withAlpha(0.12))
            }
            return SlidePalette(background: .white, text: SlideColor(hex: 0x191919), muted: SlideColor(hex: 0x6B6B6B),
                                accent: SlideColor(hex: 0x2F4B6E), accent2: SlideColor(hex: 0xC2643F),
                                surface: SlideColor(hex: 0xF4F4F2), hairline: SlideColor.black.withAlpha(0.1))
        case .report: return p(0xFFFFFF, 0x1B2430, 0x5B6575, 0x1F5AA6, 0x0E8A7E, 0xF2F5F9)
        case .editorial: return p(0xFBF8F2, 0x22201C, 0x6F675C, 0x9E2B25, 0x2F5D62, 0xF1ECE2)
        case .memo: return p(0xFFFFFF, 0x111111, 0x666666, 0x111111, 0x8A8A8A, 0xF3F3F3)
        case .technical: return p(0xFCFCFD, 0x0F172A, 0x556070, 0x0E7490, 0x7C3AED, 0xF1F4F8)
        case .academic: return p(0xFFFFFF, 0x1A1A1A, 0x5E5E5E, 0x1D3A6E, 0x8B2E2E, 0xF4F4F4)
        case .warm: return p(0xFFF8F0, 0x3A2A20, 0x85705F, 0xC2410C, 0x0F766E, 0xF8EADB)
        case .dark: return p(0x16181D, 0xE6E8EC, 0x9AA1AD, 0x7DD3FC, 0xF9A8D4, 0x20242C)
        }
    }

    var headingFont: SlideFont {
        switch self {
        case .linda, .technical, .dark: .sans
        case .report: .avenir
        case .editorial: .baskerville
        case .memo: .helvetica
        case .academic: .palatino
        case .warm: .futura
        }
    }

    var bodyFont: SlideFont {
        switch self {
        case .linda, .technical, .dark: .sans
        case .report: .sans
        case .editorial: .charter
        case .memo: .helvetica
        case .academic: .palatino
        case .warm: .avenir
        }
    }

    var measure: DocMeasure {
        switch self {
        case .editorial, .memo, .academic: .narrow
        case .technical: .wide
        default: .normal
        }
    }

    var headingStyle: DocHeadingStyle {
        switch self {
        case .report: .rule
        case .memo: .caps
        case .technical: .accentBar
        default: .plain
        }
    }

    /// A line about the theme, for Settings and the model.
    var blurb: String {
        switch self {
        case .linda: "Linda's own page: plain white or near-black, following light and dark mode."
        case .report: "Crisp white with navy text, a blue accent and Avenir headings over a rule."
        case .editorial: "Warm ivory, Baskerville headings and Charter text in a narrow column."
        case .memo: "Black on white in Helvetica, with headings in small capitals."
        case .technical: "Cool white, slate text and a teal accent bar, in a wide column."
        case .academic: "White with Palatino throughout and a scholarly blue, in a narrow column."
        case .warm: "Soft cream and brown with burnt orange, Futura headings over Avenir."
        case .dark: "Near-black with light text and a sky-blue accent."
        }
    }
}

/// The document's theme, from its front matter: a named preset and overrides of any of its tokens.
nonisolated struct DocThemeSpec: Equatable, Sendable {
    var preset: DocThemePreset?
    /// The `theme:` as written when it isn't a built-in one: a saved document theme's name, looked up when the
    /// document is drawn, so a theme saved later still applies.
    var name: String?
    var background: SlideColor?
    var text: SlideColor?
    var muted: SlideColor?
    var accent: SlideColor?
    var surface: SlideColor?
    var headingFont: SlideFont?
    var bodyFont: SlideFont?
    var measure: DocMeasure?
    var headingStyle: DocHeadingStyle?

    init() {}

    /// The theme from front matter fields; unknown keys and values are ignored.
    init(fields: [String: String]) {
        for (rawKey, value) in fields {
            let key = rawKey.lowercased().replacingOccurrences(of: "_", with: "-")
            switch key {
            case "theme", "preset", "style":
                preset = DocThemePreset(value)
                let written = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    .trimmingCharacters(in: .whitespaces)
                name = preset == nil && !written.isEmpty ? written : nil
            case "background", "bg", "background-color", "page", "page-color", "paper": background = SlideColor(value) ?? background
            case "text", "color", "foreground", "text-color", "ink": text = SlideColor(value) ?? text
            case "muted", "secondary", "subtle": muted = SlideColor(value) ?? muted
            case "accent", "primary", "accent-color", "link", "links": accent = SlideColor(value) ?? accent
            case "surface", "code", "card", "panel", "code-background": surface = SlideColor(value) ?? surface
            case "font", "heading-font", "headingfont", "headings-font", "title-font", "fonts": headingFont = SlideFont(value) ?? headingFont
            case "body-font", "bodyfont", "text-font": bodyFont = SlideFont(value) ?? bodyFont
            case "measure", "width", "column", "line-length": measure = DocMeasure(value) ?? measure
            case "heading-style", "headingstyle", "headings", "heading": headingStyle = DocHeadingStyle(value) ?? headingStyle
            default: continue
            }
        }
    }

    /// This theme with every token `other` sets put over it (its preset and name kept).
    func overridden(by other: DocThemeSpec) -> DocThemeSpec {
        var result = self
        if let value = other.background { result.background = value }
        if let value = other.text { result.text = value }
        if let value = other.muted { result.muted = value }
        if let value = other.accent { result.accent = value }
        if let value = other.surface { result.surface = value }
        if let value = other.headingFont { result.headingFont = value }
        if let value = other.bodyFont { result.bodyFont = value }
        if let value = other.measure { result.measure = value }
        if let value = other.headingStyle { result.headingStyle = value }
        return result
    }
}

/// A GitHub-style callout, `> [!NOTE]`.
nonisolated enum DocCalloutKind: String, CaseIterable, Sendable {
    case note, tip, important, warning, caution

    init?(_ text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "note", "info": self = .note
        case "tip", "hint", "success": self = .tip
        case "important": self = .important
        case "warning", "warn", "attention": self = .warning
        case "caution", "danger", "error": self = .caution
        default: return nil
        }
    }

    var label: String { rawValue.capitalized }

    /// `[!NOTE]` at the start of a quote's first line: its kind and what follows it.
    static func marker(_ line: Substring) -> (kind: DocCalloutKind, rest: Substring)? {
        let trimmed = line.drop { $0 == " " }
        guard trimmed.hasPrefix("[!"), let close = trimmed.firstIndex(of: "]") else { return nil }
        let name = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close]
        guard let kind = DocCalloutKind(String(name)) else { return nil }
        var rest = trimmed[trimmed.index(after: close)...]
        // Obsidian's fold markers.
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        return (kind, rest)
    }

    /// An SF Symbol for the panel.
    var symbol: String {
        switch self {
        case .note: "info.circle"
        case .tip: "lightbulb"
        case .important: "exclamationmark.bubble"
        case .warning: "exclamationmark.triangle"
        case .caution: "exclamationmark.octagon"
        }
    }

    /// The callout's own hue before it's made readable; a note takes the theme's accent.
    func baseColor(accent: SlideColor) -> SlideColor {
        switch self {
        case .note: accent
        case .tip: SlideColor(hex: 0x1F9D55)
        case .important: SlideColor(hex: 0x7C3AED)
        case .warning: SlideColor(hex: 0xB7791F)
        case .caution: SlideColor(hex: 0xD64545)
        }
    }
}

/// A document's final look: the preset with its overrides, for the system appearance, with text, muted and
/// accent colors made readable on the page.
nonisolated struct DocResolvedTheme: Equatable, Sendable {
    var preset: DocThemePreset
    var palette: SlidePalette
    var headingFont: SlideFont
    var bodyFont: SlideFont
    var measure: DocMeasure
    var headingStyle: DocHeadingStyle
    /// Linda's own page with no color of its own: the panel draws it on the app's canvas.
    var followsAppearance: Bool

    /// `library` supplies saved themes and the person's default theme for a document that names a saved theme
    /// or none.
    static func resolve(_ spec: DocThemeSpec, dark: Bool, library: ThemeLibrary = ThemeLibrary.current) -> DocResolvedTheme {
        let spec = library.effectiveDoc(spec)
        let preset = spec.preset ?? .linda
        var palette = preset.palette(dark: dark)
        let customBackground = spec.background != nil
        if let background = spec.background {
            palette.background = background.over(palette.background)
            // The preset's surface and rules were made for its own page: tint the new one instead.
            palette.surface = palette.text.withAlpha(0.06)
            palette.hairline = palette.text.withAlpha(0.14)
        }
        if let text = spec.text { palette.text = text }
        if let muted = spec.muted { palette.muted = muted }
        if let accent = spec.accent { palette.accent = accent }
        let behind = [palette.background]
        palette.text = SlideResolvedTheme.readableText(palette.text, on: behind)
        palette.muted = SlideResolvedTheme.readableMuted(palette.muted, text: palette.text, on: behind)
        palette.accent = SlideResolvedTheme.readableAccent(palette.accent, alternative: palette.accent2, text: palette.text, on: behind)
        if let surface = spec.surface { palette.surface = surface }
        if customBackground || spec.text != nil { palette.hairline = palette.text.withAlpha(palette.background.isDark ? 0.16 : 0.13) }
        return DocResolvedTheme(preset: preset, palette: palette,
                                headingFont: spec.headingFont ?? preset.headingFont,
                                bodyFont: spec.bodyFont ?? preset.bodyFont,
                                measure: spec.measure ?? preset.measure,
                                headingStyle: spec.headingStyle ?? preset.headingStyle,
                                followsAppearance: preset.followsAppearance && !customBackground)
    }

    /// A callout's color: its hue made readable on the page (3:1, as accents are).
    func calloutColor(_ kind: DocCalloutKind) -> SlideColor {
        let base = kind.baseColor(accent: palette.accent)
        return SlideResolvedTheme.readableAccent(base, alternative: base, text: palette.text, on: [palette.background])
    }

    /// A callout's background: its color faintly over the page.
    func calloutFill(_ kind: DocCalloutKind) -> SlideColor {
        calloutColor(kind).withAlpha(palette.background.isDark ? 0.16 : 0.08).over(palette.background)
    }

    /// The surface (code, table headers) as an opaque color over the page.
    var opaqueSurface: SlideColor { palette.surface.over(palette.background) }
    /// Rules and table borders as an opaque color over the page.
    var opaqueHairline: SlideColor { palette.hairline.over(palette.background) }
}

// MARK: - Saved document themes

/// One document theme to show or pick: a built-in one or a saved one.
nonisolated enum DocThemeChoice: Hashable, Sendable, Identifiable {
    case builtIn(DocThemePreset)
    case saved(SavedTheme)

    /// What a document's `theme:` says to pick it.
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

    var spec: DocThemeSpec {
        switch self {
        case .builtIn(let preset):
            var spec = DocThemeSpec()
            spec.preset = preset
            return spec
        case .saved(let theme): return theme.docSpec
        }
    }
}

extension SavedTheme {
    /// The keys a document theme's tokens may have, in the order they're written.
    nonisolated static let docTokenKeys = ["base", "background", "text", "muted", "accent", "surface", "font", "body-font",
                                           "measure", "heading-style"]

    /// The built-in document theme a saved document theme starts from.
    nonisolated var docBase: DocThemePreset { tokens["base"].flatMap { DocThemePreset($0) } ?? .linda }

    /// The document theme it stands for: its base and every token, as front matter would give them.
    nonisolated var docSpec: DocThemeSpec {
        var fields = tokens
        fields.removeValue(forKey: "base")
        fields.removeValue(forKey: "theme")
        var spec = DocThemeSpec(fields: fields)
        spec.preset = docBase
        spec.name = nil
        return spec
    }
}

extension ThemeLibrary {
    /// The saved document theme a document's `theme:` names: by id, or by its shown name ignoring case.
    nonisolated func savedDocTheme(named name: String) -> SavedTheme? {
        let slug = Self.slug(name)
        let lowered = name.trimmingCharacters(in: .whitespaces).lowercased()
        return docs.first { $0.id == slug } ?? docs.first { $0.name.lowercased() == lowered || Self.slug($0.name) == slug }
    }

    /// The document theme a name picks: a built-in one first, then a saved one.
    nonisolated func docChoice(named name: String) -> DocThemeChoice? {
        if let preset = DocThemePreset(name) { return .builtIn(preset) }
        return savedDocTheme(named: name).map { .saved($0) }
    }

    /// The default theme for documents without one, if it still exists.
    nonisolated var defaultDocChoice: DocThemeChoice? { defaults["docs"].flatMap(docChoice(named:)) }

    /// Every document theme: the built-in ones, then the saved ones in the order they were saved.
    nonisolated var docChoices: [DocThemeChoice] { DocThemePreset.allCases.map { .builtIn($0) } + docs.map { .saved($0) } }

    /// What a document's theme comes to: a built-in `theme:` as it is; a saved one, or else the default theme
    /// (for a document naming none or an unknown one), under the document's own tokens. The result always has
    /// a preset when it took a theme, so taking it again changes nothing.
    nonisolated func effectiveDoc(_ spec: DocThemeSpec) -> DocThemeSpec {
        if spec.preset != nil { return spec }
        let named = spec.name.flatMap(savedDocTheme(named:)).map { DocThemeChoice.saved($0) }
        guard let base = named ?? defaultDocChoice else {
            var plain = spec
            plain.name = nil
            return plain
        }
        return base.spec.overridden(by: spec)
    }

    /// Makes a theme the default for documents without one; nil goes back to Linda's.
    nonisolated mutating func setDefaultDocTheme(_ id: String?) {
        if let id, id != DocThemePreset.linda.rawValue { defaults["docs"] = id } else { defaults.removeValue(forKey: "docs") }
    }
}
