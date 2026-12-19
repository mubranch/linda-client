import SwiftUI

/// User-adjustable look of the app. Saved in UserDefaults; read through `@Environment(Look.self)`.
@Observable
final class Look {
    enum FontStyle: String, CaseIterable, Identifiable {
        case serif, sans, rounded, mono
        var id: String { rawValue }
        var title: String {
            switch self {
            case .serif: "Serif"
            case .sans: "Sans Serif"
            case .rounded: "Rounded"
            case .mono: "Monospaced"
            }
        }
        var design: Font.Design {
            switch self {
            case .serif: .serif
            case .sans: .default
            case .rounded: .rounded
            case .mono: .monospaced
            }
        }
    }

    enum Width: String, CaseIterable, Identifiable {
        case narrow, standard, wide, full
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var points: CGFloat {
            switch self {
            case .narrow: 640
            case .standard: 792
            case .wide: 980
            case .full: .infinity
            }
        }
    }

    enum Density: String, CaseIterable, Identifiable {
        case compact, comfortable, spacious
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var messageSpacing: CGFloat {
            switch self {
            case .compact: 20
            case .comfortable: 30
            case .spacious: 42
            }
        }
        var lineSpacing: CGFloat {
            switch self {
            case .compact: 0
            case .comfortable: 1
            case .spacious: 4
            }
        }
        var blockSpacing: CGFloat {
            switch self {
            case .compact: 8
            case .comfortable: 12
            case .spacious: 16
            }
        }
    }

    struct Swatch: Identifiable {
        let id: String
        let name: String
        let hex: String
    }

    /// "" means the built-in accent.
    static let swatches: [Swatch] = [
        Swatch(id: "", name: "Slate", hex: ""),
        Swatch(id: "clay", name: "Clay", hex: "#C2643F"),
        Swatch(id: "sage", name: "Sage", hex: "#5E8A6B"),
        Swatch(id: "ocean", name: "Ocean", hex: "#2F7FB8"),
        Swatch(id: "plum", name: "Plum", hex: "#8A4F86"),
        Swatch(id: "rose", name: "Rose", hex: "#C24D6A"),
        Swatch(id: "amber", name: "Amber", hex: "#C08A1E"),
        Swatch(id: "graphite", name: "Graphite", hex: "#5C5C60"),
    ]

    var accentHex: String { didSet { save(accentHex, "look.accent") } }
    /// The color theme's id (`AppTheme.all`); "" is the system look. A theme sets the accent and light or dark itself.
    var themeID: String {
        didSet {
            save(themeID, "look.theme")
            if persists { ThemeStore.shared.set(AppTheme.named(themeID)) }
        }
    }
    var replyFont: FontStyle { didSet { save(replyFont.rawValue, "look.replyFont") } }
    var headingFont: FontStyle { didSet { save(headingFont.rawValue, "look.headingFont") } }
    var textScale: Double { didSet { save(textScale, "look.textScale") } }
    var width: Width { didSet { save(width.rawValue, "look.width") } }
    var density: Density { didSet { save(density.rawValue, "look.density") } }
    var userBubbles: Bool { didSet { save(userBubbles, "look.userBubbles") } }
    var showGreetingIcon: Bool { didSet { save(showGreetingIcon, "look.greetingIcon") } }
    /// Open WebUI's "Collapse intermediate steps": thinking and tool calls fold into one line.
    var collapseSteps: Bool { didSet { save(collapseSteps, "look.collapseSteps") } }
    /// Open WebUI's "Always expand details": thinking and tool details start open.
    var expandDetails: Bool { didSet { save(expandDetails, "look.expandDetails") } }

    init() {
        let d = UserDefaults.standard
        // v2 defaults match the reference look; drop settings saved under the old defaults.
        if d.integer(forKey: "look.version") < 3 {
            for key in ["accent", "replyFont", "headingFont", "textScale", "width", "density", "userBubbles", "greetingIcon"] {
                d.removeObject(forKey: "look." + key)
            }
            d.set(3, forKey: "look.version")
        }
        // v4: headings and titles default to sans; serif only when chosen.
        if d.integer(forKey: "look.version") < 4 {
            d.removeObject(forKey: "look.headingFont")
            d.set(4, forKey: "look.version")
        }
        accentHex = d.string(forKey: "look.accent") ?? ""
        let savedTheme = d.string(forKey: "look.theme") ?? ""
        themeID = savedTheme
        // The saved theme, which is the one already in use unless this is the app's first look.
        ThemeStore.shared.set(AppTheme.named(savedTheme))
        replyFont = FontStyle(rawValue: d.string(forKey: "look.replyFont") ?? "") ?? .sans
        headingFont = FontStyle(rawValue: d.string(forKey: "look.headingFont") ?? "") ?? .sans
        textScale = d.object(forKey: "look.textScale") as? Double ?? 1
        width = Width(rawValue: d.string(forKey: "look.width") ?? "") ?? .standard
        density = Density(rawValue: d.string(forKey: "look.density") ?? "") ?? .comfortable
        userBubbles = d.object(forKey: "look.userBubbles") as? Bool ?? true
        showGreetingIcon = d.object(forKey: "look.greetingIcon") as? Bool ?? true
        collapseSteps = d.object(forKey: "look.collapseSteps") as? Bool ?? true
        expandDetails = d.object(forKey: "look.expandDetails") as? Bool ?? false
    }

    func reset() {
        accentHex = ""
        themeID = ""
        replyFont = .sans
        headingFont = .sans
        textScale = 1
        width = .standard
        density = .comfortable
        userBubbles = true
        showGreetingIcon = true
        collapseSteps = true
        expandDetails = false
    }

    /// A named typeface (such as "Charter") in place of the reply font, for a transient look like the reader's.
    var family: String?

    /// False for a look made for one view, such as the reader's larger type, so changing it saves nothing.
    private var persists = true

    /// Headings in chat are the body size and differ only by weight; the reader sets this for article-style larger headings.
    var sizedHeadings = false

    /// A copy of this look whose changes stay in memory.
    func transient() -> Look {
        let copy = Look()
        copy.persists = false
        copy.accentHex = accentHex
        copy.themeID = themeID
        copy.replyFont = replyFont
        copy.headingFont = headingFont
        copy.textScale = textScale
        copy.width = width
        copy.density = density
        copy.family = family
        return copy
    }

    private func save(_ value: Any, _ key: String) {
        guard persists else { return }
        UserDefaults.standard.set(value, forKey: key)
    }

    // MARK: Derived styles

    /// The theme this look draws with; nil is the system look.
    var theme: AppTheme? { AppTheme.named(themeID) }
    /// A theme's own accent; otherwise the chosen swatch, or the built-in accent.
    var accent: Color { theme?.accent ?? Color(hex: accentHex) ?? Color("AccentColor") }
    /// Background for your messages and code: the theme's or the default bubble color, or a wash of a custom accent.
    var tint: Color {
        if let theme { return theme.userBubble }
        return Color(hex: accentHex).map { $0.opacity(0.14) } ?? Palette.userBubble
    }

    #if os(macOS)
    private static let baseSize: CGFloat = 14.5
    #else
    private static let baseSize: CGFloat = 16
    #endif

    /// Text column width (reference: ~792 pt), and the composer, which is 21.5 pt wider on each side (measured).
    var columnWidth: CGFloat { width.points }
    var composerWidth: CGFloat { width.points + 43 }
    /// The new-chat composer and its Recents list are narrower than the in-chat bar: measured
    /// 656 pt (1312 px at 2x) in a 1160 pt window, a fixed cap that doesn't follow the column-width setting.
    static let newChatComposerWidth: CGFloat = 656

    var bodySize: CGFloat { Self.baseSize * textScale }
    /// Reference line height is ~1.48× the body size (21 pt at 14 pt); density nudges it.
    var lineHeight: CGFloat { (bodySize * 1.48 + density.lineSpacing - 1).rounded() }
    var readingFont: Font { Self.font(bodySize, weight: Self.textWeight, design: replyFont.design, family: family) }
    var plainFont: Font { Self.font(bodySize, weight: Self.textWeight) }
    var codeFont: Font { .system(size: (bodySize * 0.9).rounded(), design: .monospaced) }

    // MARK: Type ramp (measured from the reference desktop app)
    // greeting 40 serif · h1 18 · h2 16 · h3 14 medium · body = sidebar rows 14 (21 pt line) · labels 13 · section/caption 12

    /// Sidebar rows and the toolbar title: the same size and weight as chat text, as in the reference app.
    var uiFont: Font { Self.font(Self.baseSize, weight: Self.textWeight) }
    /// Sidebar rows: a point larger than body text (measured: "Search" is 7% wider in the reference).
    var sidebarFont: Font { Self.font(Self.baseSize + 1, weight: Self.textWeight) }
    static var baseUISize: CGFloat { baseSize }
    /// Model picker, attachment chips, inline labels.
    var labelFont: Font { Self.font(scaled(13), weight: Self.textWeight) }  // model picker, chips
    /// Sidebar section headers ("Pinned", "Recents").
    var sectionFont: Font { Self.font(scaled(12), weight: Self.textWeight) }
    /// Model name under replies, sources, timestamps.
    var captionFont: Font { Self.font(scaled(12), weight: Self.textWeight) }
    /// Icon glyphs in the composer and message action rows.
    var iconFont: Font { .system(size: scaled(15), weight: .light) }
    /// Icon glyphs in the row under a message (copy, read aloud, rating, edit, retry, more): about the size of
    /// the caption beside them. Their buttons keep IconButtonStyle's 28-point target.
    var messageActionFont: Font { .system(size: scaled(10), weight: .light) }

    // Weights measured against the reference app, whose web text renders lighter than native text:
    // its body matches SF at weight 330 (ink per column 7.15 vs 7.12 at 330, 7.83 at regular 400).
    static let textWeight: CGFloat = 330
    static let strongWeight: CGFloat = 540
    static let headingWeight: CGFloat = 600

    /// San Francisco at an exact variable weight (100–900); other designs fall back to the nearest named weight.
    static func font(_ size: CGFloat, weight: CGFloat, design: Font.Design = .default, family: String? = nil) -> Font {
        if let family, let named = familyFont(family, size: size, weight: weight) { return Font(named) }
        guard design == .default else {
            return .system(size: size, weight: weight >= 500 ? (weight >= 580 ? .semibold : .medium) : .regular, design: design)
        }
        #if os(macOS)
        let base = NSFont.systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return Font(NSFont(descriptor: descriptor, size: size) ?? base)
        #else
        let base = UIFont.systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return Font(UIFont(descriptor: descriptor, size: size))
        #endif
    }

    /// A face of an installed family, bold from weight 500; nil when the family isn't installed.
    static func familyFont(_ family: String, size: CGFloat, weight: CGFloat, italic: Bool = false) -> PlatformFont? {
        #if os(macOS)
        var traits: NSFontDescriptor.SymbolicTraits = []
        if weight >= 450 { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let descriptor = NSFontDescriptor(fontAttributes: [.family: family]).withSymbolicTraits(traits)
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return nil }
        return font
        #else
        var traits: UIFontDescriptor.SymbolicTraits = []
        if weight >= 450 { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        let base = UIFontDescriptor(fontAttributes: [.family: family])
        let font = UIFont(descriptor: base.withSymbolicTraits(traits) ?? base, size: size)
        return font.familyName == family ? font : nil
        #endif
    }

    private func scaled(_ size: CGFloat) -> CGFloat {
        #if os(macOS)
        (size * textScale).rounded()
        #else
        (size * 16 / 14 * textScale).rounded()
        #endif
    }

    /// Headings inside replies follow the reply font; the greeting uses `display`.
    /// In chat every heading is the body size, so only weight sets it apart.
    func headingSize(_ level: Int) -> CGFloat {
        guard sizedHeadings else { return bodySize }
        return bodySize * (level == 1 ? 18.0 / 14 : level == 2 ? 16.0 / 14 : 1.0)
    }

    func heading(_ level: Int) -> Font {
        Self.font(headingSize(level), weight: Self.headingWeight, design: replyFont.design, family: family)
    }

    var greetingFont: Font { display(40) }

    func display(_ size: CGFloat) -> Font {
        headingFont == .sans ? Self.font(size, weight: 340) : .system(size: size, weight: .regular, design: headingFont.design)
    }
}

/// Static fallbacks for places outside the main window (sign-in).
enum Theme {
    static func display(_ size: CGFloat) -> Font {
        Look.font(size, weight: 340)
    }
}

extension Color {
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt64(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    var hexString: String {
        let c = resolve(in: EnvironmentValues())
        let r = Int((max(0, min(1, c.red)) * 255).rounded())
        let g = Int((max(0, min(1, c.green)) * 255).rounded())
        let b = Int((max(0, min(1, c.blue)) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

/// The app's colors: the theme's when one is chosen (`ThemeStore`), otherwise the asset colors, which follow
/// light and dark mode. Read while a view draws, so a change of theme redraws it.
enum Palette {
    private static var theme: AppTheme? { ThemeStore.shared.theme }

    static var sidebar: Color { theme?.sidebar ?? Color("SidebarBackground") }
    static var selection: Color { theme?.selection ?? Color("SidebarSelection") }
    static var hover: Color { theme?.hover ?? Color.primary.opacity(0.09) }
    static var pressed: Color { theme?.pressed ?? Color.primary.opacity(0.14) }
    static var canvas: Color { theme?.canvas ?? Color("CanvasBackground") }
    static var userBubble: Color { theme?.userBubble ?? Color("UserBubble") }
    static var composerBorder: Color { theme?.border ?? Color("ComposerBorder") }
    /// The composer card: white in light mode, a step above the canvas in dark mode.
    static var composerFill: Color { theme?.surface ?? Color("ComposerFill") }
    static var text: Color { theme?.text ?? Color("TextPrimary") }
    static var citationHighlight: Color { theme?.citationHighlight ?? Color("CitationHighlight") }
    static var secondaryText: Color { theme?.secondaryText ?? Color("TextSecondary") }
    static var hairline: Color { theme?.hairline ?? Color.primary.opacity(0.1) }

    // The system's own styles where no theme is chosen, so the system look is unchanged; the theme's colors otherwise.

    /// The label color.
    static var primary: Color { theme?.text ?? Color.primary }
    static var primaryStyle: AnyShapeStyle { theme.map { AnyShapeStyle($0.text) } ?? AnyShapeStyle(.primary) }
    static var secondaryStyle: AnyShapeStyle { theme.map { AnyShapeStyle($0.secondaryText) } ?? AnyShapeStyle(.secondary) }
    static var tertiaryStyle: AnyShapeStyle { theme.map { AnyShapeStyle($0.secondaryText.opacity(0.75)) } ?? AnyShapeStyle(.tertiary) }
    static var separator: AnyShapeStyle { theme.map { AnyShapeStyle($0.text.opacity(0.16)) } ?? AnyShapeStyle(.separator) }
    /// A small filled chip, such as a citation's.
    static var chipFill: Color { theme.map { $0.text.opacity(0.12) } ?? Color(.secondarySystemFill) }
    /// A floating panel's background: a material, or the theme's surface.
    static var panel: AnyShapeStyle { theme.map { AnyShapeStyle($0.surface) } ?? AnyShapeStyle(.regularMaterial) }
    /// The window's background style, as in a symbol knocked out of a filled circle.
    static var canvasStyle: AnyShapeStyle { theme.map { AnyShapeStyle($0.canvas) } ?? AnyShapeStyle(.background) }
    /// A soft fill behind a chip or an attachment.
    static var softFill: AnyShapeStyle { theme.map { AnyShapeStyle($0.text.opacity(0.07)) } ?? AnyShapeStyle(.quaternary.opacity(0.5)) }
    /// The chat bar's 1 pt edge.
    static var chatBarBorder: Color { theme?.border ?? Color.primary.opacity(0.15) }
    /// A code block's background.
    static var codeBackground: Color { theme?.codeBackground ?? text.opacity(0.04) }
}

/// Sidebar and menu labels with plain black (or white) line symbols, never accent-tinted.
struct MonochromeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Palette.text)
                .font(.system(size: 15, weight: .regular))   // the reference's sidebar glyphs are regular weight, not light
                .frame(width: 20)
            configuration.title.foregroundStyle(Palette.text)
        }
    }
}

extension LabelStyle where Self == MonochromeLabelStyle {
    static var monochrome: MonochromeLabelStyle { MonochromeLabelStyle() }
}

/// Quiet icon buttons used in the composer and under messages, with a soft hover highlight.
/// A text button with no fill until hovered: Cancel beside a sheet's primary pill. `IconButtonStyle`'s states
/// with room for a word.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietBody(configuration: configuration) }

    private struct QuietBody: View {
        @Environment(Look.self) private var look
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(look.uiFont)
                .foregroundStyle(Palette.text)
                .opacity(isEnabled ? 1 : 0.45)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(configuration.isPressed ? Palette.pressed : hovering ? Palette.hover : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var isOn = false
    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, isOn: isOn)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .symbolRenderingMode(.monochrome)
                .fontWeight(.light)
                .imageScale(.medium)
                .foregroundStyle(isOn || hovering ? Palette.text : Palette.secondaryText)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(minWidth: 28, minHeight: 28)
                .padding(.horizontal, 2)
                .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }

        private var fill: Color {
            if configuration.isPressed { return Palette.pressed }
            if isOn || hovering { return Palette.hover }
            return .clear
        }
    }
}

/// A soft rounded gray highlight while the pointer is over the view (macOS, iPad pointer).
struct HoverHighlight: ViewModifier {
    var cornerRadius: CGFloat = 8
    var padding: EdgeInsets = EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(hovering ? Palette.hover : .clear,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension View {
    func hoverHighlight(cornerRadius: CGFloat = 8,
                        padding: EdgeInsets = EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius, padding: padding))
    }
}

extension View {
    /// The rounded "card" used for the composer.
    func composerCard() -> some View {
        self
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
            // Border drawn behind the content, so panels opening from the composer sit on top of it.
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.composerFill)
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.composerBorder))
            }
            .shadow(color: .black.opacity(0.035), radius: 6, y: 2)
    }
}

/// A plain button that still shows it's clickable: a soft fill on hover, a stronger one while pressed.
/// The fill reaches a little past the label, so it doesn't change the layout.
struct HoverButtonStyle: ButtonStyle {
    var inset: CGFloat = 4
    var cornerRadius: CGFloat = 7
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, inset: inset, cornerRadius: cornerRadius)
    }

    private struct HoverBody: View {
        let configuration: Configuration
        let inset: CGFloat
        let cornerRadius: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .opacity(isEnabled ? 1 : 0.45)
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Palette.text.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0))
                        .padding(-inset)
                }
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
