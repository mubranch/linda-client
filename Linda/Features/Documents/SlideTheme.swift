import Foundation

// A deck's look, kept in its Markdown so versions, the model's view of the deck and edits keep working.
// The front matter picks a named theme and overrides any of its tokens (colors, fonts, corners, density,
// title alignment); a slide's HTML comments change its own background, accent and alignment, or invert it.
// Content and design stay apart, as in Gamma or Beautiful.ai: the same text looks right in any theme.
//
//     ---
//     theme: midnight
//     accent: "#F59E0B"
//     font: serif
//     ---
//
//     <!-- layout: big-number; background: linear-gradient(#0B1020, #312E81, 135) -->
//
// Everything is parsed forgivingly, since it runs on every streamed chunk: an unknown key, theme, color or
// font is ignored, and colors that would be hard to read are replaced by readable ones when the theme is
// resolved.

// MARK: - Colors

/// An sRGB color with components from 0 to 1.
nonisolated struct SlideColor: Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// A color from `0xRRGGBB`.
    init(hex: UInt32, alpha: Double = 1) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Parses `#RGB`, `#RRGGBB` and `#RRGGBBAA` (the `#` optional), `rgb(r, g, b)`, `rgba(r, g, b, a)` and a
    /// few color names. Nil for anything else.
    init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .trimmingCharacters(in: .whitespaces).lowercased()
        if let named = Self.names[value] {
            self = named
            return
        }
        if value.hasPrefix("rgb") {
            guard let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close else { return nil }
            let parts = value[value.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")) }
            guard parts.count >= 3 else { return nil }
            let alpha = parts.count > 3 ? (parts[3] > 1 ? parts[3] / 100 : parts[3]) : 1
            self.init(red: min(max(parts[0] / 255, 0), 1), green: min(max(parts[1] / 255, 0), 1),
                      blue: min(max(parts[2] / 255, 0), 1), alpha: min(max(alpha, 0), 1))
            return
        }
        if value.hasPrefix("#") { value.removeFirst() }
        guard [3, 6, 8].contains(value.count), value.allSatisfy(\.isHexDigit) else { return nil }
        if value.count == 3 { value = value.map { "\($0)\($0)" }.joined() }
        guard let number = UInt64(value, radix: 16) else { return nil }
        if value.count == 8 {
            self.init(hex: UInt32(number >> 8), alpha: Double(number & 0xFF) / 255)
        } else {
            self.init(hex: UInt32(number))
        }
    }

    private static let names: [String: SlideColor] = [
        "white": SlideColor(hex: 0xFFFFFF), "black": SlideColor(hex: 0x000000),
        "gray": SlideColor(hex: 0x808080), "grey": SlideColor(hex: 0x808080),
        "red": SlideColor(hex: 0xE5484D), "orange": SlideColor(hex: 0xF76B15), "yellow": SlideColor(hex: 0xFFC53D),
        "green": SlideColor(hex: 0x30A46C), "teal": SlideColor(hex: 0x12A594), "blue": SlideColor(hex: 0x0090FF),
        "navy": SlideColor(hex: 0x1B2A4A), "indigo": SlideColor(hex: 0x3E63DD), "purple": SlideColor(hex: 0x8E4EC6),
        "pink": SlideColor(hex: 0xD6409F), "brown": SlideColor(hex: 0x8D6B4F),
    ]

    static let white = SlideColor(hex: 0xFFFFFF)
    static let black = SlideColor(hex: 0x000000)

    /// `RRGGBB`, uppercase, ignoring alpha.
    var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    func withAlpha(_ alpha: Double) -> SlideColor {
        SlideColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// This color drawn over an opaque `background`.
    func over(_ background: SlideColor) -> SlideColor {
        SlideColor(red: red * alpha + background.red * (1 - alpha), green: green * alpha + background.green * (1 - alpha),
                   blue: blue * alpha + background.blue * (1 - alpha))
    }

    /// `amount` of the way from this color to `other` (0 is this color, 1 is `other`).
    func mixed(with other: SlideColor, _ amount: Double) -> SlideColor {
        SlideColor(red: red + (other.red - red) * amount, green: green + (other.green - green) * amount,
                   blue: blue + (other.blue - blue) * amount, alpha: alpha + (other.alpha - alpha) * amount)
    }

    /// WCAG relative luminance, from 0 (black) to 1 (white).
    var luminance: Double {
        func channel(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// The WCAG contrast ratio between two opaque colors, from 1 to 21.
    func contrast(with other: SlideColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var isDark: Bool { luminance < 0.2 }

    /// Hue (0 to 1), saturation and lightness.
    var hsl: (hue: Double, saturation: Double, lightness: Double) {
        let high = max(red, green, blue), low = min(red, green, blue)
        let lightness = (high + low) / 2
        guard high > low else { return (0, 0, lightness) }
        let delta = high - low
        let saturation = lightness > 0.5 ? delta / (2 - high - low) : delta / (high + low)
        var hue: Double
        switch high {
        case red: hue = (green - blue) / delta + (green < blue ? 6 : 0)
        case green: hue = (blue - red) / delta + 2
        default: hue = (red - green) / delta + 4
        }
        hue /= 6
        return (hue, saturation, lightness)
    }

    /// A color from hue (0 to 1), saturation and lightness.
    init(hue: Double, saturation: Double, lightness: Double, alpha: Double = 1) {
        let l = min(max(lightness, 0), 1), s = min(max(saturation, 0), 1)
        guard s > 0 else { self.init(red: l, green: l, blue: l, alpha: alpha); return }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        self.init(red: channel(hue + 1 / 3), green: channel(hue), blue: channel(hue - 1 / 3), alpha: alpha)
    }

    /// The average of several colors.
    static func average(_ colors: [SlideColor]) -> SlideColor? {
        guard !colors.isEmpty else { return nil }
        let n = Double(colors.count)
        return SlideColor(red: colors.map(\.red).reduce(0, +) / n, green: colors.map(\.green).reduce(0, +) / n,
                          blue: colors.map(\.blue).reduce(0, +) / n, alpha: colors.map(\.alpha).reduce(0, +) / n)
    }
}

// MARK: - Backgrounds

/// What's drawn behind a slide.
nonisolated enum SlideBackground: Equatable, Sendable {
    case color(SlideColor)
    /// A linear gradient through `colors`; `angle` in degrees as in CSS (180 runs top to bottom, 90 left to right).
    case gradient([SlideColor], angle: Double)
    /// A photo filling the slide, under a dark scrim so text stays readable.
    case image(URL)

    /// Parses a color, `linear-gradient(#a, #b[, angle])` (also with the angle first, `135deg` or `to right`),
    /// `image: URL`, `url(URL)` or a bare `https` URL. Nil for anything else.
    init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .trimmingCharacters(in: .whitespaces)
        let lower = value.lowercased()
        if lower.hasPrefix("image:") || lower.hasPrefix("image ") {
            guard let url = Self.url(String(value.dropFirst(6))) else { return nil }
            self = .image(url)
            return
        }
        if lower.hasPrefix("url(") || lower.hasPrefix("image(") {
            guard let open = value.firstIndex(of: "("), let close = value.lastIndex(of: ")"), open < close,
                  let url = Self.url(String(value[value.index(after: open)..<close])) else { return nil }
            self = .image(url)
            return
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = Self.url(value) else { return nil }
            self = .image(url)
            return
        }
        if lower.contains("gradient") {
            guard let open = value.firstIndex(of: "(") else { return nil }
            let close = value.lastIndex(of: ")") ?? value.endIndex
            guard open < close else { return nil }
            let arguments = Self.splitArguments(String(value[value.index(after: open)..<close]))
            var colors: [SlideColor] = []
            var angle = 180.0
            for argument in arguments {
                let a = argument.trimmingCharacters(in: .whitespaces).lowercased()
                if let degrees = Self.angle(a) {
                    angle = degrees
                } else if let color = SlideColor(a) ?? SlideColor(String(a.split(separator: " ").first ?? "")) {
                    // A stop may carry a position (`#fff 40%`); it's ignored.
                    colors.append(color)
                }
            }
            if colors.count == 1 { self = .color(colors[0]); return }
            guard colors.count >= 2 else { return nil }
            self = .gradient(colors, angle: angle)
            return
        }
        guard let color = SlideColor(value) else { return nil }
        self = .color(color)
    }

    private static func url(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'<>"))
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }

    /// Commas outside parentheses, so `rgb(1, 2, 3)` stays one argument.
    private static func splitArguments(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for ch in text {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1 }
            if ch == "," && depth <= 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        parts.append(current)
        return parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// `135`, `135deg`, `0.25turn` or `to right`, in CSS degrees.
    private static func angle(_ text: String) -> Double? {
        if text.hasPrefix("to ") {
            let words = Set(text.dropFirst(3).split(separator: " ").map(String.init))
            let x: Double = words.contains("right") ? 1 : words.contains("left") ? -1 : 0
            let y: Double = words.contains("bottom") ? 1 : words.contains("top") ? -1 : 0
            guard x != 0 || y != 0 else { return nil }
            // CSS angles run clockwise from "to top".
            let degrees = atan2(x, -y) * 180 / .pi
            return degrees < 0 ? degrees + 360 : degrees
        }
        if text.hasSuffix("turn"), let turns = Double(text.dropLast(4)) { return turns * 360 }
        let number = text.hasSuffix("deg") ? String(text.dropLast(3)) : text
        return Double(number.trimmingCharacters(in: .whitespaces))
    }

    /// The colors text is read against: the color, every stop of a gradient, or a photo under its scrim.
    var contrastColors: [SlideColor] {
        switch self {
        case .color(let color): [color]
        case .gradient(let colors, _): colors
        case .image: [SlideResolvedTheme.imageBackdrop]
        }
    }
}

// MARK: - Fonts and tokens

/// A typeface from a set that exists on both the Mac and iPhone.
nonisolated enum SlideFont: String, CaseIterable, Sendable {
    /// The system font (San Francisco).
    case sans
    /// New York, the system serif.
    case serif
    /// SF Rounded.
    case rounded
    /// SF Mono.
    case mono
    case avenir
    case helvetica
    case futura
    case gillSans = "gill-sans"
    case optima
    case georgia
    case palatino
    case baskerville
    case charter
    case didot

    /// Parses a font's name, forgiving case, spaces and a few aliases.
    init?(_ text: String) {
        let key = text.lowercased().filter { $0.isLetter }
        let aliases: [String: SlideFont] = [
            "sans": .sans, "sansserif": .sans, "system": .sans, "sf": .sans, "sfpro": .sans, "default": .sans,
            "serif": .serif, "newyork": .serif, "rounded": .rounded, "sfrounded": .rounded,
            "mono": .mono, "monospace": .mono, "monospaced": .mono, "code": .mono, "sfmono": .mono, "menlo": .mono,
            "avenir": .avenir, "avenirnext": .avenir, "helvetica": .helvetica, "helveticaneue": .helvetica,
            "futura": .futura, "gillsans": .gillSans, "gill": .gillSans, "optima": .optima, "georgia": .georgia,
            "palatino": .palatino, "baskerville": .baskerville, "charter": .charter, "didot": .didot,
        ]
        guard let font = aliases[key] else { return nil }
        self = font
    }

    /// The family name for a named font; nil for the system's own designs.
    var familyName: String? {
        switch self {
        case .sans, .serif, .rounded, .mono: nil
        case .avenir: "Avenir Next"
        case .helvetica: "Helvetica Neue"
        case .futura: "Futura"
        case .gillSans: "Gill Sans"
        case .optima: "Optima"
        case .georgia: "Georgia"
        case .palatino: "Palatino"
        case .baskerville: "Baskerville"
        case .charter: "Charter"
        case .didot: "Didot"
        }
    }

    var isSerif: Bool { [.serif, .georgia, .palatino, .baskerville, .charter, .didot].contains(self) }

    /// The typeface written into a PowerPoint file: the family name, or a common font close to a system design.
    var powerPointName: String {
        switch self {
        case .sans, .rounded: "Helvetica Neue"
        case .serif: "Georgia"
        case .mono: "Menlo"
        default: familyName ?? "Helvetica Neue"
        }
    }
}

/// How round cards, code blocks and images are.
nonisolated enum SlideCorners: String, CaseIterable, Sendable {
    case sharp, soft, round

    /// A soft corner's radius made sharp or round.
    func radius(_ soft: Double) -> Double {
        switch self {
        case .sharp: 0
        case .soft: soft
        case .round: soft * 1.8
        }
    }
}

/// How much room there is around and between things.
nonisolated enum SlideDensity: String, CaseIterable, Sendable {
    case compact, comfortable, airy

    /// Margins, relative to the comfortable ones.
    var margin: Double { self == .compact ? 0.82 : self == .airy ? 1.25 : 1 }
    /// Space between blocks.
    var spacing: Double { self == .compact ? 0.78 : self == .airy ? 1.3 : 1 }
    /// Body type size.
    var type: Double { self == .compact ? 0.92 : 1 }
}

nonisolated enum SlideAlign: String, Sendable {
    case left, center

    init?(_ text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "left", "leading", "start": self = .left
        case "center", "centre", "middle": self = .center
        default: return nil
        }
    }
}

// MARK: - Deck theme and slide style

/// The deck's theme, from its front matter: a named preset and overrides of any of its tokens.
nonisolated struct SlideThemeSpec: Equatable, Sendable {
    var preset: SlideThemePreset?
    /// The `theme:` as written when it isn't a built-in one: a saved theme's name, looked up when the deck is
    /// drawn (see ThemeLibrary), so a theme saved later still applies.
    var name: String?
    var background: SlideBackground?
    var text: SlideColor?
    var muted: SlideColor?
    var accent: SlideColor?
    var accent2: SlideColor?
    var surface: SlideColor?
    var headingFont: SlideFont?
    var bodyFont: SlideFont?
    var corners: SlideCorners?
    var density: SlideDensity?
    var titleAlign: SlideAlign?

    init() {}

    /// The theme from front matter fields (keys lowercased); unknown keys and values are ignored.
    init(fields: [String: String]) {
        for (rawKey, value) in fields {
            let key = rawKey.lowercased().replacingOccurrences(of: "_", with: "-")
            switch key {
            case "theme", "preset", "style":
                preset = SlideThemePreset(value)
                let written = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    .trimmingCharacters(in: .whitespaces)
                name = preset == nil && !written.isEmpty ? written : nil
            case "background", "bg", "background-color", "backgroundcolor": background = SlideBackground(value) ?? background
            case "background-image", "backgroundimage": background = SlideBackground("image: " + value) ?? background
            case "text", "color", "foreground", "text-color": text = SlideColor(value) ?? text
            case "muted", "secondary", "subtle": muted = SlideColor(value) ?? muted
            case "accent", "primary", "accent-color": accent = SlideColor(value) ?? accent
            case "accent2", "accent-2", "secondary-accent", "highlight": accent2 = SlideColor(value) ?? accent2
            case "surface", "card", "cards", "panel": surface = SlideColor(value) ?? surface
            case "font", "heading-font", "headingfont", "title-font", "fonts": headingFont = SlideFont(value) ?? headingFont
            case "body-font", "bodyfont", "text-font": bodyFont = SlideFont(value) ?? bodyFont
            case "corners", "corner", "radius", "shape": corners = SlideCorners(rawValue: value.lowercased()) ?? corners
            case "density", "spacing": density = SlideDensity(rawValue: value.lowercased()) ?? density
            case "title-align", "titlealign", "align", "title-alignment": titleAlign = SlideAlign(value) ?? titleAlign
            default: continue
            }
        }
    }
}

/// One slide's own look, from its HTML comment directives.
nonisolated struct SlideStyle: Equatable, Sendable {
    var background: SlideBackground?
    /// The theme's inverted look: its text color as the background.
    var invert = false
    var accent: SlideColor?
    var text: SlideColor?
    var align: SlideAlign?

    init(background: SlideBackground? = nil, invert: Bool = false, accent: SlideColor? = nil, text: SlideColor? = nil,
         align: SlideAlign? = nil) {
        self.background = background
        self.invert = invert
        self.accent = accent
        self.text = text
        self.align = align
    }
}

// MARK: - Presets

/// A theme's colors.
nonisolated struct SlidePalette: Equatable, Sendable {
    var background: SlideColor
    var text: SlideColor
    var muted: SlideColor
    var accent: SlideColor
    var accent2: SlideColor
    /// Cards and code blocks.
    var surface: SlideColor
    /// Table rules.
    var hairline: SlideColor

    /// The same colors swapped: the text color as the background.
    var inverted: SlidePalette {
        let background = text.over(self.background)
        let text = self.background
        let accent = [accent, accent2].max { $0.over(background).contrast(with: background) < $1.over(background).contrast(with: background) } ?? accent
        return SlidePalette(background: background, text: text, muted: text.mixed(with: background, 0.32), accent: accent,
                            accent2: accent2, surface: text.withAlpha(0.08), hairline: text.withAlpha(0.14))
    }
}

/// The named themes.
nonisolated enum SlideThemePreset: String, CaseIterable, Sendable {
    /// Linda's own: white or near-black following the system appearance, slate accent.
    case linda
    /// Deep navy, periwinkle and amber.
    case midnight
    /// Warm off-white paper, terracotta, serif type.
    case paper
    /// Deep green, sage and gold.
    case forest
    /// Pale blue-white, ocean blue and cyan.
    case ocean
    /// Warm cream, burnt orange and raspberry, Futura headings.
    case sunset
    /// Black on white, Helvetica, square corners.
    case mono
    /// Charcoal brown, ember orange and gold.
    case ember
    /// Soft lilac, violet and orchid, rounded type and corners.
    case lavender
    /// Blue-gray slate, teal and apricot.
    case slate

    init?(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
        guard let preset = SlideThemePreset(rawValue: key) ?? Self.aliases[key] else { return nil }
        self = preset
    }

    /// Other names the built-in themes answer to; no saved theme may take one.
    static let aliases: [String: SlideThemePreset] = ["default": .linda, "light": .linda, "auto": .linda, "system": .linda,
                                                      "dark": .slate, "night": .midnight, "navy": .midnight,
                                                      "minimal": .mono, "monochrome": .mono, "bw": .mono, "editorial": .paper,
                                                      "sepia": .paper, "green": .forest, "blue": .ocean, "warm": .sunset,
                                                      "purple": .lavender, "violet": .lavender, "fire": .ember]

    /// Whether the theme follows the system appearance; every other theme has fixed colors.
    var followsAppearance: Bool { self == .linda }

    func palette(dark: Bool) -> SlidePalette {
        func p(_ bg: UInt32, _ text: UInt32, _ muted: UInt32, _ accent: UInt32, _ accent2: UInt32, _ surface: UInt32) -> SlidePalette {
            let background = SlideColor(hex: bg), textColor = SlideColor(hex: text)
            return SlidePalette(background: background, text: textColor, muted: SlideColor(hex: muted), accent: SlideColor(hex: accent),
                                accent2: SlideColor(hex: accent2), surface: SlideColor(hex: surface),
                                hairline: textColor.withAlpha(background.isDark ? 0.14 : 0.11))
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
        case .midnight: return p(0x0B1020, 0xE8ECF7, 0x8D97B5, 0x7AA2FF, 0xF5B544, 0x161D36)
        case .paper: return p(0xF6F1E7, 0x2B2620, 0x766C60, 0xB5502D, 0x3F6B5B, 0xECE4D3)
        case .forest: return p(0x12291F, 0xEAF1EA, 0x9BB5A5, 0x8BD49A, 0xE8C468, 0x1B3A2C)
        case .ocean: return p(0xF3F8FC, 0x0D2436, 0x587088, 0x0A6FB8, 0x13A3C1, 0xE2EEF7)
        case .sunset: return p(0xFFF5EE, 0x2D1B16, 0x87675B, 0xD24A12, 0xB8325E, 0xFBE5D6)
        case .mono: return p(0xFFFFFF, 0x111111, 0x6E6E6E, 0x111111, 0x8A8A8A, 0xF1F1F1)
        case .ember: return p(0x1B1311, 0xF6EEE9, 0xB49F95, 0xFF7A45, 0xFFC15E, 0x2A1D1A)
        case .lavender: return p(0xF7F5FC, 0x241E36, 0x6F6889, 0x6A55D0, 0xD0609E, 0xECE8F8)
        case .slate: return p(0x1E252F, 0xE6EAF0, 0x98A3B4, 0x5CC8B8, 0xF2A65A, 0x29323F)
        }
    }

    var headingFont: SlideFont {
        switch self {
        case .paper: .serif
        case .forest: .avenir
        case .sunset: .futura
        case .mono: .helvetica
        case .lavender: .rounded
        default: .sans
        }
    }

    var bodyFont: SlideFont {
        switch self {
        case .paper: .serif
        case .forest: .avenir
        case .mono: .helvetica
        case .lavender: .rounded
        default: .sans
        }
    }

    var corners: SlideCorners {
        switch self {
        case .mono: .sharp
        case .lavender: .round
        default: .soft
        }
    }
}

// MARK: - Resolved

/// A slide's final look: the deck's preset with its overrides, then the slide's own directives, for the
/// system appearance, with text, muted and accent colors made readable on the background.
nonisolated struct SlideResolvedTheme: Equatable, Sendable {
    var palette: SlidePalette
    /// What's drawn behind the slide.
    var fill: SlideBackground
    /// Drawn over a background photo.
    var scrim: SlideColor?
    var headingFont: SlideFont
    var bodyFont: SlideFont
    var corners: SlideCorners
    var density: SlideDensity
    /// For slide titles (and section slides).
    var titleAlign: SlideAlign
    /// The slide's own `align`, nil for the layout's default.
    var align: SlideAlign?

    /// Text needs at least this contrast with the background (WCAG AA for body text).
    static let textContrast = 4.5
    /// Secondary text, accent bars and big numbers need at least this (WCAG AA for large text and graphics).
    static let accentContrast = 3.0
    /// The scrim over a background photo, and what text is read against there.
    static let scrimColor = SlideColor.black.withAlpha(0.55)
    static let imageBackdrop = scrimColor.over(SlideColor(hex: 0x808080))

    /// `library` supplies saved themes and the person's default theme for a deck that names a saved theme or none.
    static func resolve(_ spec: SlideThemeSpec, style: SlideStyle = SlideStyle(), dark: Bool,
                        library: ThemeLibrary = ThemeLibrary.current) -> SlideResolvedTheme {
        let spec = library.effective(spec)
        let preset = spec.preset ?? .linda
        var palette = preset.palette(dark: dark)
        var backgroundChanged = false
        var fill = SlideBackground.color(palette.background)

        func apply(_ background: SlideBackground) {
            fill = background
            backgroundChanged = true
            switch background {
            case .color(let color): palette.background = color.over(palette.background)
            case .gradient(let colors, _):
                palette.background = (SlideColor.average(colors) ?? palette.background).over(palette.background)
            case .image: palette.background = imageBackdrop
            }
        }

        if let background = spec.background { apply(background) }
        if let text = spec.text { palette.text = text }
        if let muted = spec.muted { palette.muted = muted }
        if let accent = spec.accent { palette.accent = accent }
        if let accent2 = spec.accent2 { palette.accent2 = accent2 }
        if style.invert {
            // The theme's text color as a solid background, whatever the deck's background is.
            palette = palette.inverted
            fill = .color(palette.background)
            backgroundChanged = true
        }
        if let background = style.background { apply(background) }
        if let accent = style.accent { palette.accent = accent }
        if let text = style.text { palette.text = text }

        // Readability: text, muted text and the accent against every color behind them.
        let behind = fill.contrastColors.map { $0.over(palette.background) }
        palette.text = readableText(palette.text, on: behind)
        palette.muted = readableMuted(palette.muted, text: palette.text, on: behind)
        palette.accent = readableAccent(palette.accent, alternative: palette.accent2, text: palette.text, on: behind)

        if let surface = spec.surface, !style.invert, style.background == nil {
            palette.surface = surface
        } else if backgroundChanged {
            // The preset's cards were made for its own background: tint whatever is behind instead.
            palette.surface = palette.text.withAlpha(0.08)
            palette.hairline = palette.text.withAlpha(0.14)
        }

        var scrim: SlideColor?
        if case .image = fill { scrim = scrimColor }

        return SlideResolvedTheme(palette: palette, fill: fill, scrim: scrim,
                                  headingFont: spec.headingFont ?? preset.headingFont,
                                  bodyFont: spec.bodyFont ?? preset.bodyFont,
                                  corners: spec.corners ?? preset.corners,
                                  density: spec.density ?? .comfortable,
                                  titleAlign: style.align ?? spec.titleAlign ?? .left,
                                  align: style.align)
    }

    /// The lowest contrast `color` has against any of `backgrounds`.
    static func minimumContrast(_ color: SlideColor, on backgrounds: [SlideColor]) -> Double {
        backgrounds.map { color.over($0).contrast(with: $0) }.min() ?? 21
    }

    /// `color` if it's readable on every background, else near-white or near-black, whichever reads better.
    static func readableText(_ color: SlideColor, on backgrounds: [SlideColor]) -> SlideColor {
        if minimumContrast(color, on: backgrounds) >= textContrast { return color }
        let light = SlideColor(hex: 0xF8F8F6), darkText = SlideColor(hex: 0x151515)
        return minimumContrast(light, on: backgrounds) >= minimumContrast(darkText, on: backgrounds) ? light : darkText
    }

    /// `muted` if it's readable, else the text color faded toward the background as far as it stays readable.
    static func readableMuted(_ muted: SlideColor, text: SlideColor, on backgrounds: [SlideColor]) -> SlideColor {
        if minimumContrast(muted, on: backgrounds) >= accentContrast + 0.5 { return muted }
        let average = SlideColor.average(backgrounds) ?? .white
        for amount in [0.4, 0.32, 0.24, 0.16, 0.08] {
            let candidate = text.mixed(with: average, amount).withAlpha(1)
            if minimumContrast(candidate, on: backgrounds) >= accentContrast + 0.5 { return candidate }
        }
        return text
    }

    /// `accent` if it stands out from the background, else `alternative`, else the accent made lighter or
    /// darker (away from the background) until it does, keeping its hue, so an amber stays amber rather than
    /// turning muddy as it would mixed with the text color.
    static func readableAccent(_ accent: SlideColor, alternative: SlideColor, text: SlideColor, on backgrounds: [SlideColor]) -> SlideColor {
        if minimumContrast(accent, on: backgrounds) >= accentContrast { return accent }
        if minimumContrast(alternative, on: backgrounds) >= accentContrast { return alternative }
        let darkBehind = (SlideColor.average(backgrounds) ?? .white).luminance < 0.4
        for candidate in [accent, alternative] {
            let (hue, saturation, lightness) = candidate.withAlpha(1).hsl
            for step in 1...12 {
                let l = darkBehind ? lightness + (1 - lightness) * Double(step) / 12 : lightness * (1 - Double(step) / 12)
                // Very light or dark colors lose their saturation; keep a little more so the hue still shows.
                let adjusted = SlideColor(hue: hue, saturation: min(1, saturation * 1.1), lightness: l)
                if minimumContrast(adjusted, on: backgrounds) >= accentContrast { return adjusted }
            }
        }
        return text
    }
}
