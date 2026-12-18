import SwiftUI

// What's left of the Markdown slide renderer, now that decks are HTML (Markdown decks become HTML decks,
// HTMLDeckConvert): a slide theme's look in SwiftUI, for the charts and diagrams the conversion draws
// (SlideAssets) and for fonts elsewhere.

// MARK: - Theme

/// A slide's look for drawing: its resolved theme's colors as SwiftUI colors, and its fonts, corners and spacing.
struct SlideTheme {
    let resolved: SlideResolvedTheme
    let background: Color
    let text: Color
    let secondary: Color
    let accent: Color
    let accent2: Color
    /// Cards and code blocks.
    let codeFill: Color
    let hairline: Color

    init(_ resolved: SlideResolvedTheme) {
        self.resolved = resolved
        let palette = resolved.palette
        background = palette.background.color
        text = palette.text.color
        secondary = palette.muted.color
        accent = palette.accent.color
        accent2 = palette.accent2.color
        codeFill = palette.surface.color
        hairline = palette.hairline.color
    }

    /// The theme a slide is drawn with: the deck's theme (a saved one, or the default theme, from the person's
    /// library, which a view drawing it then follows) and the slide's directives, for `scheme`.
    static func of(_ slide: Slide, scheme: ColorScheme) -> SlideTheme {
        SlideTheme(.resolve(slide.theme, style: slide.style, dark: scheme == .dark, library: SlideThemeStore.shared.library))
    }

    func heading(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { Self.font(resolved.headingFont, size: size, weight: weight) }
    func body(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { Self.font(resolved.bodyFont, size: size, weight: weight) }

    /// Quotes: the heading font when it's a serif, else New York.
    func quote(_ size: CGFloat) -> Font {
        Self.font(resolved.headingFont.isSerif ? resolved.headingFont : .serif, size: size, weight: .regular)
    }

    static func font(_ face: SlideFont, size: CGFloat, weight: Font.Weight) -> Font {
        switch face {
        case .sans: .system(size: size, weight: weight)
        case .serif: .system(size: size, weight: weight, design: .serif)
        case .rounded: .system(size: size, weight: weight, design: .rounded)
        case .mono: .system(size: size, weight: weight, design: .monospaced)
        default: .custom(face.familyName ?? "Helvetica Neue", fixedSize: size).weight(weight)
        }
    }

    /// A soft corner's radius in this theme's corners.
    func radius(_ soft: CGFloat) -> CGFloat { CGFloat(resolved.corners.radius(Double(soft))) }
    /// Margins, relative to the comfortable ones.
    var margin: CGFloat { CGFloat(resolved.density.margin) }
    /// Space between blocks, relative to the comfortable spacing.
    var spacing: CGFloat { CGFloat(resolved.density.spacing) }

    var bodySize: CGFloat { 30 * CGFloat(resolved.density.type) }
}

extension SlideColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}
