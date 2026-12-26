import SwiftUI

/// User-adjustable look of the app. Saved in UserDefaults; read through `@Environment(Look.self)`.
@Observable
final class Look {
    enum FontStyle: String, CaseIterable, Identifiable {
        case legible, serif, sans, rounded, mono
        var id: String { rawValue }
        var title: String {
            switch self {
            case .legible: "Atkinson Hyperlegible Next"
            case .serif: "Serif"
            case .sans: "Sans Serif"
            case .rounded: "Rounded"
            case .mono: "Monospaced"
            }
        }
        var design: Font.Design {
            switch self {
            case .serif: .serif
            case .sans, .legible: .default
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
            // Room for a message's row of buttons (28 pt) with 3 pt over and under it.
            case .comfortable: 34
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

    /// The tint colors Settings offers, the system's own accent colors. "" (Multicolor) is the built-in accent.
    static let swatches: [Swatch] = [
        Swatch(id: "", name: "Multicolor", hex: ""),
        Swatch(id: "blue", name: "Blue", hex: "#007AFF"),
        Swatch(id: "purple", name: "Purple", hex: "#A550A7"),
        Swatch(id: "pink", name: "Pink", hex: "#F74F9E"),
        Swatch(id: "red", name: "Red", hex: "#FF5257"),
        Swatch(id: "orange", name: "Orange", hex: "#F7821B"),
        Swatch(id: "yellow", name: "Yellow", hex: "#FFC600"),
        Swatch(id: "green", name: "Green", hex: "#62BA46"),
        Swatch(id: "graphite", name: "Graphite", hex: "#8C8C8C"),
    ]

    /// Gray, for what stays neutral whatever the accent: the sidebar and its rows' actions. Every other control
    /// takes the accent through `controlTint()` (he first kept the accent to the send button and his own
    /// messages, then asked for all components to tint with the system accent).
    static let neutralTint = Color.gray
    /// What is drawn on the accent: the send button's arrow.
    var onAccent: Color { theme?.onAccent ?? .white }

    var accentHex: String { didSet { save(accentHex, "look.accent") } }

    /// An earlier build asked the system for its Graphite accent under this key; the gray is now the app's
    /// own accent color in the asset catalog (SystemAccent), which the key would override.
    static func dropSystemAccentOverride() {
        #if os(macOS)
        UserDefaults.standard.removeObject(forKey: "AppleAccentColor")
        #endif
    }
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
        LegibleFont.register()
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
        // v5: replies default to Atkinson Hyperlegible Next. A sans serif saved before was the old default.
        if d.integer(forKey: "look.version") < 5 {
            if d.string(forKey: "look.replyFont") == FontStyle.sans.rawValue { d.removeObject(forKey: "look.replyFont") }
            d.set(5, forKey: "look.version")
        }
        // v6: Linda's text is the system font (SF Pro, SF Mono for code), his choice on 2026-12-24. Atkinson saved
        // before was the old default; it stays a choice in Settings.
        if d.integer(forKey: "look.version") < 6 {
            if d.string(forKey: "look.replyFont") == FontStyle.legible.rawValue { d.removeObject(forKey: "look.replyFont") }
            d.set(6, forKey: "look.version")
        }
        accentHex = d.string(forKey: "look.accent") ?? ""
        Self.dropSystemAccentOverride()
        // Settings no longer offers color themes (only Light, Dark or Auto), so a theme saved by an older
        // build is not applied: there would be no way to turn it off. The saved value is left as it is.
        themeID = ""
        ThemeStore.shared.set(nil)
        replyFont = FontStyle(rawValue: d.string(forKey: "look.replyFont") ?? "") ?? .sans
        headingFont = FontStyle(rawValue: d.string(forKey: "look.headingFont") ?? "") ?? .sans
        textScale = d.object(forKey: "look.textScale") as? Double ?? 1
        width = Width(rawValue: d.string(forKey: "look.width") ?? "") ?? .standard
        density = Density(rawValue: d.string(forKey: "look.density") ?? "") ?? .comfortable
        userBubbles = d.object(forKey: "look.userBubbles") as? Bool ?? true
        showGreetingIcon = d.object(forKey: "look.greetingIcon") as? Bool ?? true
        collapseSteps = d.object(forKey: "look.collapseSteps") as? Bool ?? true
        expandDetails = d.object(forKey: "look.expandDetails") as? Bool ?? false
        #if os(macOS)
        followMacAccent()
        #endif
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

    /// Replies in Atkinson Hyperlegible Next drop to ExtraLight (200) on a dark page, where light strokes on black look
    /// heavier than they are; Light (300) in light mode and with Bold Text or Increase Contrast. Set by `ReplyWeight`.
    var lightReplies = false

    /// False for a look made for one view, such as the reader's larger type, so changing it saves nothing.
    private var persists = true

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
        copy.lightReplies = lightReplies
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
    var accent: Color {
        if let theme { return theme.accent }
        #if os(macOS)
        // A color picked in the Mac's Appearance settings wins: the send button and your messages follow it,
        // as the sidebar's selection does (he asked for Linda to take on the system accent). On Multicolor,
        // where each app supplies its own, it is Linda's.
        _ = accentPulse
        if macPickedAccent { return Color(nsColor: .controlAccentColor) }
        #endif
        // A color saved by an older build, which offered a choice, is not applied.
        return Color("AccentColor")
    }

    #if os(macOS)
    /// Whether the Mac's accent is a picked color, not Multicolor: the system keeps the pick under this key.
    /// Kept as a value that views watch, so a change in the Mac's settings shows at once in open chats.
    private(set) var macPickedAccent = false
    private var accentPulse = 0

    private func followMacAccent() {
        readMacAccent()
        let changed: (Notification) -> Void = { [weak self] _ in
            // The setting can land a moment after the notice.
            for delay in [0.0, 0.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.readMacAccent() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification,
                                               object: nil, queue: .main, using: changed)
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleColorPreferencesChangedNotification"), object: nil, queue: .main, using: changed)
    }

    private func readMacAccent() {
        macPickedAccent = UserDefaults.standard.object(forKey: "AppleAccentColor") != nil
        accentPulse &+= 1   // one picked color to another: the value above stays true, the color changed
    }
    #endif
    /// Background for your messages and code: the theme's or the default bubble color, or a wash of a custom accent.
    var tint: Color {
        if let theme { return theme.userBubble }
        #if os(macOS)
        _ = accentPulse
        if macPickedAccent { return accent.opacity(0.18) }
        #endif
        // Linda's own: a dark muted variation of system blue, pale in light mode (he sent the shade he wants).
        return Color("UserBubble")
    }

    /// The sent message's fill under the pointer: a step lighter.
    var tintHover: Color {
        if let theme { return theme.userBubble }
        #if os(macOS)
        _ = accentPulse
        if macPickedAccent { return accent.opacity(0.27) }
        #endif
        return Color("UserBubbleHover")
    }

    #if os(macOS)
    /// The text: 15 pt on the Mac, with small text and titles two points under it (13), and code a point under
    /// each (14 and 12). The sidebar is a point under all of it (`sidebarStepDown`): he asked for every size one
    /// point down on 2026-12-24, then for the chat back up a point with the sidebar left as it was.
    private static let baseSize: CGFloat = 15
    #else
    private static let baseSize: CGFloat = 16
    #endif

    /// Text column width (reference: ~792 pt), and the composer, which is 21.5 pt wider on each side (measured).
    var columnWidth: CGFloat { width.points }
    var composerWidth: CGFloat { width.points + 43 }
    /// The least room beside the text column: 40 pt in a narrow pane, growing to 148 pt in a wide one
    /// (from 720 pt to 936 pt of pane), so a wide window reads as a page with generous margins.
    static func columnMargin(_ pane: CGFloat) -> CGFloat { min(148, max(40, (pane - 640) / 2)) }
    /// The new-chat composer and its Recents list are narrower than the in-chat bar: measured
    /// 656 pt (1312 px at 2x) in a 1160 pt window, a fixed cap that doesn't follow the column-width setting.
    static let newChatComposerWidth: CGFloat = 656

    /// Whether replies are set in the bundled Atkinson Hyperlegible Next.
    private var isLegible: Bool { replyFont == .legible && family == nil }
    /// The named typeface replies use, if not a system one.
    var replyFamily: String? { family ?? (replyFont == .legible ? LegibleFont.family : nil) }
    /// Replies' text and bold weights. Bold stays the same step above the text, so on a dark page, where the text
    /// is ExtraLight, bold is Regular (in light mode Light and Medium): a heavy bold beside light text reads as shouting in a reply that bolds a lot.
    var replyWeight: CGFloat { isLegible ? (lightReplies ? 200 : 300) : Self.textWeight }
    var replyStrongWeight: CGFloat { isLegible ? (lightReplies ? 400 : 500) : Self.strongWeight }
    /// A heading's weight. A heading is the text's size, so its weight (over bold's) and the room above it are what
    /// make it a heading.
    var replyHeadingWeight: CGFloat { Self.headingWeight }

    /// The size of reply text: 15 pt in Atkinson Hyperlegible Next, else the base size.
    var bodySize: CGFloat { (isLegible ? Self.legibleSize : Self.baseSize) * textScale }
    /// Atkinson Hyperlegible Next is 15 pt everywhere it is the text: replies, what the person types and sends,
    /// and sidebar rows, all at one weight, so the chat and the sidebar read as the same text.
    static let legibleSize: CGFloat = 15
    /// The app's own text (sidebar rows, labels, what the person types and sends) follows the reply font while
    /// that is Atkinson Hyperlegible Next; with another reply font it stays the system's. A transient look's
    /// named typeface (the reader's) changes replies only.
    private var legibleUI: Bool { replyFont == .legible }
    var uiFamily: String? { legibleUI ? LegibleFont.family : nil }
    var uiWeight: CGFloat { legibleUI ? (lightReplies ? 200 : 300) : Self.textWeight }
    var uiStrongWeight: CGFloat { legibleUI ? (lightReplies ? 400 : 500) : Self.strongWeight }
    private var uiSize: CGFloat { legibleUI ? Self.legibleSize : Self.baseSize }
    /// The size of what the person types and sends.
    var fieldSize: CGFloat { uiSize * textScale }
    /// 1.5× the size for Atkinson Hyperlegible Next; elsewhere ~1.48× the size (21 pt at 14 pt). Density nudges it.
    var lineHeight: CGFloat { isLegible ? (bodySize * 1.5 + density.lineSpacing - 1).rounded() : Self.halves(bodySize * 1.48 + density.lineSpacing - 1 + Self.systemLineRoom) }
    /// Extra room per line for the system's typeface, which sets tighter than Atkinson Hyperlegible Next at one
    /// size: 15 pt text is 23.5 pt a line, up from 22 (a trial he said yes to, 2026-12-24; 0 puts it back).
    static let systemLineRoom: CGFloat = 1.3
    private static func halves(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
    /// The line height of the person's own messages.
    var fieldLineHeight: CGFloat { legibleUI ? (fieldSize * 1.5 + density.lineSpacing - 1).rounded() : Self.halves(fieldSize * 1.48 + density.lineSpacing - 1 + Self.systemLineRoom) }
    var readingFont: Font { Self.font(bodySize, weight: replyWeight, design: replyFont.design, family: replyFamily) }
    var plainFont: Font { Self.font(fieldSize, weight: uiWeight, family: uiFamily) }
    /// Code is the text's size and weight in the text's family: Atkinson Hyperlegible Mono beside Atkinson
    /// Hyperlegible Next, the system's monospaced face beside the system's (his rule, 2026-12-24).
    var codeFont: Font { Font(platformCodeFont(bodySize)) }
    /// Small code and code labels (a block's language, a command's output): the small text's size.
    var smallCodeFont: Font { Font(platformCodeFont(asideSize)) }
    #if os(macOS)
    static let systemMonoStepDown: CGFloat = 1
    #else
    static let systemMonoStepDown: CGFloat = 0
    #endif
    func platformCodeFont(_ size: CGFloat, weight: CGFloat? = nil, italic: Bool = false) -> PlatformFont {
        let weight = weight ?? replyWeight
        if legibleUI, family == nil, let mono = LegibleFont.mono(size, weight: weight, italic: italic) { return mono }
        // SF Mono reads larger than SF Pro at one size, so on the Mac it is set a point under the text it sits
        // with: 14 beside 15, 12 beside 13 (he asked for it one down, 2026-12-24).
        return .monospacedSystemFont(ofSize: size - Self.systemMonoStepDown, weight: weight >= 580 ? .semibold : weight >= 450 ? .medium : weight < 350 ? .light : .regular)
    }

    // MARK: Type ramp (measured from the reference desktop app)
    // greeting 40 serif · h1 18 · h2 16 · h3 14 medium · body = sidebar rows 14 (21 pt line) · labels 13 · section/caption 12

    /// Sidebar rows and the toolbar title: the same size and weight as chat text, as in the reference app.
    var uiFont: Font { Self.font(uiSize, weight: uiWeight, family: uiFamily) }
    /// Text in Linda's Settings window: 13 pt on the Mac, as in the system's own Settings (he picked that); the
    /// text's size elsewhere.
    var settingsFont: Font {
        #if os(macOS)
        // Not part of the ramp: it stays at the system's 13 pt when the text's sizes change.
        Self.font(13 * textScale, weight: uiWeight, family: uiFamily)
        #else
        uiFont
        #endif
    }
    /// Linda's own text has three styles and no more (his rule, 2026-12-24): the text (15 pt, `uiFont`), small text
    /// two points under it (13 pt, `labelFont` and `captionFont`), and titles and labels, which are the small
    /// text one weight (100) heavier (`titleFont`): section labels, page and sheet titles. Nothing is larger than
    /// the text. Replies keep their own bold, headings and code at the text's size.
    var titleWeight: CGFloat { uiWeight + 100 }
    var titleFont: Font { Self.font(asideSize, weight: titleWeight, family: uiFamily) }
    /// Sidebar rows: a point larger than body text (measured: "Search" is 7% wider in the reference).
    var sidebarFont: Font { Self.font(uiSize - Self.sidebarStepDown, weight: uiWeight, family: uiFamily) }
    /// The sidebar's section headers ("Pinned", "Recents") and its small text: the sidebar's own small size.
    var sidebarSectionFont: Font { Self.font(uiSize - 2 - Self.sidebarStepDown, weight: titleWeight, family: uiFamily) }
    var sidebarCaptionFont: Font { Self.font(uiSize - 2 - Self.sidebarStepDown, weight: uiWeight, family: uiFamily) }
    /// The sidebar's text is a point under the chat's on the Mac: 14 and 12 beside 15 and 13.
    #if os(macOS)
    static let sidebarStepDown: CGFloat = 1
    #else
    static let sidebarStepDown: CGFloat = 0
    #endif
    static var baseUISize: CGFloat { baseSize }
    /// What in a chat is not a reply's or a message's body (thinking, steps, the time under a reply, follow-ups,
    /// labels): two points under the text (13 under 15), in the secondary color (his rule, 2026-12-23).
    var asideSize: CGFloat { fieldSize - 2 }
    /// Model picker, attachment chips, inline labels: the text's size in Atkinson Hyperlegible Next, where all of a
    /// chat is one size; 13 pt otherwise.
    var labelFont: Font { Self.font(asideSize, weight: uiWeight, family: uiFamily) }
    /// Sidebar section headers ("Pinned", "Recents").
    var sectionFont: Font { titleFont }
    /// Model name under replies, sources, timestamps: the text's size in Atkinson Hyperlegible Next, else 12 pt.
    var captionFont: Font { labelFont }
    /// Icon glyphs in the composer and message action rows.
    var iconFont: Font { .system(size: scaled(15), weight: .light) }
    /// Icon glyphs in the row under a message (copy, read aloud, rating, edit, retry, more): about the size of
    /// the caption beside them. Their buttons keep IconButtonStyle's 28-point target.
    var messageActionFont: Font { .system(size: scaled(11), weight: .regular) }

    // Weights measured against the reference app, whose web text renders lighter than native text:
    // its body matches SF at weight 330 (ink per column 7.15 vs 7.12 at 330, 7.83 at regular 400).
    /// The system font's text is 300 on light and dark pages alike (200, Atkinson's dark weight, is too thin in
    /// SF), bold 500, titles and labels 400.
    static let textWeight: CGFloat = 300
    static let strongWeight: CGFloat = 500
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
        if family == LegibleFont.family { return LegibleFont.font(size, weight: weight, italic: italic) }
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

    /// Headings inside replies follow the reply font; the greeting uses `display`. Everything in a chat is one size
    /// (his rule, 2026-12-23), so a heading of any level is the text's size and differs by weight and spacing alone.
    func headingSize(_ level: Int) -> CGFloat { bodySize }

    /// The space over a heading, in units of the space between paragraphs: a heading belongs to what follows it.
    static func headingLead(_ level: Int) -> CGFloat { level <= 2 ? 2 : 1.67 }

    func heading(_ level: Int) -> Font {
        Self.font(headingSize(level), weight: replyHeadingWeight, design: replyFont.design, family: replyFamily)
    }


    func display(_ size: CGFloat) -> Font {
        headingFont == .sans ? Self.font(size, weight: 340) : .system(size: size, weight: .regular, design: headingFont.design)
    }
}

/// Atkinson Hyperlegible Next, bundled with the app (SIL Open Font License 1.1, in Resources/Fonts): one variable
/// file for the upright and one for the italic, weights 200–800.
enum LegibleFont {
    static let family = "Atkinson Hyperlegible Next"

    private static let registered: Bool = {
        let files = ["AtkinsonHyperlegibleNext", "AtkinsonHyperlegibleNext-Italic"]
        let urls = files.compactMap { Bundle.main.url(forResource: $0, withExtension: "ttf") }
        // False when they are registered already, which is as good.
        for url in urls { _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        return urls.count == files.count
    }()

    /// Atkinson Hyperlegible Mono, the family's face for code (same license, same weights, the same letter
    /// heights as the text's face at a size), bundled beside it.
    private static let monoRegistered: Bool = {
        let files = ["AtkinsonHyperlegibleMono", "AtkinsonHyperlegibleMono-Italic"]
        let urls = files.compactMap { Bundle.main.url(forResource: $0, withExtension: "ttf") }
        for url in urls { _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        return urls.count == files.count
    }()

    /// The code face at an exact weight; nil when the files are missing, so the caller falls back to the system's.
    static func mono(_ size: CGFloat, weight: CGFloat, italic: Bool = false) -> PlatformFont? {
        guard monoRegistered else { return nil }
        // The variable file's default instance is its lightest; the weight is set on the axis.
        return varied(PlatformFont(name: "AtkinsonHyperlegibleMono-ExtraLight" + (italic ? "Italic" : ""), size: size),
                      size: size, weight: weight)
    }

    private static func varied(_ base: PlatformFont?, size: CGFloat, weight: CGFloat) -> PlatformFont? {
        guard let base else { return nil }
        #if os(macOS)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return NSFont(descriptor: descriptor, size: size) ?? base
        #else
        let descriptor = base.fontDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return UIFont(descriptor: descriptor, size: size)
        #endif
    }

    static func register() { _ = registered; _ = monoRegistered }

    /// The face at an exact weight; nil when the files are missing, so the caller falls back to the system font.
    static func font(_ size: CGFloat, weight: CGFloat, italic: Bool = false) -> PlatformFont? {
        guard registered else { return nil }
        let name = "AtkinsonHyperlegibleNext-" + (italic ? "Italic" : "Regular")
        guard let base = PlatformFont(name: name, size: size) else { return nil }
        #if os(macOS)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return NSFont(descriptor: descriptor, size: size) ?? base
        #else
        let descriptor = base.fontDescriptor.addingAttributes([
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]
        ])
        return UIFont(descriptor: descriptor, size: size)
        #endif
    }
}

/// Keeps `Look.lightReplies` in step with the window's appearance and the person's accessibility settings.
struct ReplyWeight: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.legibilityWeight) private var legibility
    let look: Look

    func body(content: Content) -> some View {
        content.onChange(of: scheme == .dark && contrast != .increased && legibility != .bold, initial: true) { _, light in
            look.lightReplies = light
        }
    }
}

/// The corner radii, by the height of what they round. Something inside a rounded box takes the box's radius less
/// the gap between them, and never under `small`. Floating controls are capsules; system menus, sheets and
/// grouped forms keep Apple's own.
enum Radius {
    /// Up to 24 pt tall: tags, checkboxes, badges, thumbnails.
    static let small: CGFloat = 6
    /// 25 to 40 pt: buttons, fields, rows.
    static let control: CGFloat = 8
    /// Taller: cards, form groups, messages, code, menus.
    static let card: CGFloat = 12
    /// Sheets, popovers and palettes of the app's own.
    static let sheet: CGFloat = 20
}

/// The one card of a chat: approvals, questions, forms, the steps of a reply and sub-agents
/// are all drawn in it, so they share corners, an outline and their insets, and each spans the chat's column:
/// from the reply text's left edge to the right edge of the person's messages.
enum ChatCard {
    /// Between the card's edge and its text, left and right.
    static let inset: CGFloat = 16
}

extension View {
    /// The chat's card around this view: the page's own fill inside a hairline with the card's corners, no shadow.
    func chatCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A card's second action (Deny, Cancel, Decline, Previous): small gray text with the shared hover gray,
/// beside the card's one solid button (`PrimaryPillStyle`).
struct CardQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietBody(configuration: configuration) }

    private struct QuietBody: View {
        @Environment(Look.self) private var look
        let configuration: Configuration

        var body: some View {
            HoverButtonStyle().makeBody(configuration: configuration)
                .font(look.captionFont)
                .foregroundStyle(Palette.secondaryText)
        }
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
    /// The one gray behind any control under the pointer: buttons, rows, chips and cards alike.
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
                            in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

struct IconButtonStyle: ButtonStyle {
    var isOn = false
    /// The buttons under a message: a heavier glyph in a smaller button, so the row sits closer together
    /// (he asked for bolder icons with less padding).
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, isOn: isOn, compact: compact)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let isOn: Bool
        let compact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .symbolRenderingMode(.monochrome)
                .fontWeight(compact ? .regular : .light)
                .imageScale(.medium)
                .foregroundStyle(isOn || hovering ? Palette.text : Palette.secondaryText)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(minWidth: compact ? 24 : 28, minHeight: compact ? 24 : 28)
                .padding(.horizontal, compact ? 0 : 2)
                .background(fill, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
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
    var cornerRadius: CGFloat = Radius.control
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
    func hoverHighlight(cornerRadius: CGFloat = Radius.control,
                        padding: EdgeInsets = EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius, padding: padding))
    }
}

extension View {
}

/// A plain button that still shows it's clickable: a soft fill on hover, a stronger one while pressed.
/// The fill reaches a little past the label, so it doesn't change the layout.
struct HoverButtonStyle: ButtonStyle {
    var inset: CGFloat = 4
    var cornerRadius: CGFloat = Radius.small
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
                        .fill(configuration.isPressed ? Palette.pressed : hovering ? Palette.hover : .clear)
                        .padding(-inset)
                }
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// One of the three styles of Linda's own text (see `Look.titleFont`).
enum TextRole { case text, small, title, smallCode, code }

private struct TextRoleModifier: ViewModifier {
    @Environment(Look.self) private var look: Look?
    let role: TextRole

    func body(content: Content) -> some View { content.font(font) }

    private var font: Font {
        let family = look?.uiFamily
        let weight = look?.uiWeight ?? Look.textWeight
        let small = look?.asideSize ?? Look.baseUISize - 2
        switch role {
        case .text: return look?.uiFont ?? Look.font(Look.baseUISize, weight: weight, family: family)
        case .small: return Look.font(small, weight: weight, family: family)
        case .title: return Look.font(small, weight: weight + 100, family: family)
        case .smallCode: return look?.smallCodeFont ?? .system(size: small - Look.systemMonoStepDown, design: .monospaced)
        case .code: return look?.codeFont ?? .system(size: Look.baseUISize - Look.systemMonoStepDown, design: .monospaced)
        }
    }
}

extension View {
    /// Sets one of the three styles of Linda's own text, for a view that does not hold the look itself.
    func textRole(_ role: TextRole) -> some View { modifier(TextRoleModifier(role: role)) }
}

/// Tints a window's controls with the accent: the Mac's picked color, or Linda's blue on Multicolor. Switches,
/// checkboxes, sliders, pickers, progress bars, default buttons and links take it, live as the setting changes.
private struct ControlTint: ViewModifier {
    @Environment(Look.self) private var look
    func body(content: Content) -> some View { content.tint(look.accent) }
}

extension View {
    /// Applied inside a root that already has the `Look` in its environment.
    func controlTint() -> some View { modifier(ControlTint()) }
}
