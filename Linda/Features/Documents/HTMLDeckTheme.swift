import Foundation

// The look an HTML deck's slides start from: the deck's theme (built-in, saved, or the person's default) as CSS
// variables, and a small utility stylesheet the model can lean on, so its own HTML stays short and on-theme.
//
// Variables (all on `:root`):
//   colors   --bg --bg-fill --text --muted --accent --accent2 --surface --hairline --on-accent --accent-soft
//   fonts    --font-heading --font-body --font-mono  (only fonts on both macOS and iOS)
//   shape    --radius-sm --radius --radius-lg
//   space    --pad (slide margin) --gap (between blocks)
//   type     --text-xs 16px · --text-sm 20px · --text-base 26px · --text-lg 32px · --text-xl 44px
//            --text-2xl 60px · --text-3xl 84px · --text-4xl 120px
//
// Utilities (on any element):
//   layout   .pad .stack .row .wrap .grid-2 .grid-3 .grid-4 .grid-5 .span-2 .span-3 .split .center .middle .between
//            .end .items-start .items-center .items-end .grow .full .gap-xs .gap-sm .gap-lg .gap-xl .mt-auto
//            .text-left .text-center .text-right .w-sm .w-md .w-lg
//   type     .display .headline .title .subtitle .lead .eyebrow .big .small .xs .muted .accent .accent2 .bold
//            .medium .light .italic .caps .serif .mono .tight .num
//   parts    .card .card-outline .card-accent .pill .pill-outline .stat .stat-value .stat-label .icon .icon-sm
//            .icon-lg .bar-accent .divider .dot .quote .cite .cover .scrim .list-clean .badge
//   slides   .slide.invert (text color as background) .slide.accent-bg (accent as background)

nonisolated enum HTMLDeckTheme {
    /// The theme a deck resolves to: its front matter's theme, or the person's default; `dark` for the Linda theme
    /// following the system appearance.
    static func resolve(_ deck: HTMLDeck, dark: Bool, library: ThemeLibrary = ThemeLibrary.current) -> SlideResolvedTheme {
        SlideResolvedTheme.resolve(deck.theme, dark: dark, library: library)
    }

    /// A CSS color: `#RRGGBB`, or `rgba()` when it's translucent.
    static func css(_ color: SlideColor) -> String {
        if color.alpha >= 0.999 { return "#" + color.hex }
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return "rgba(\(byte(color.red)), \(byte(color.green)), \(byte(color.blue)), \(String(format: "%.3f", color.alpha)))"
    }

    /// The slide's background as a CSS `background` value.
    static func fill(_ background: SlideBackground) -> String {
        switch background {
        case .color(let color): return css(color)
        case .gradient(let colors, let angle):
            return "linear-gradient(\(Int(angle.rounded()))deg, \(colors.map(css).joined(separator: ", ")))"
        case .image(let url):
            let image = HTMLDeckImageURL.rewrite(url.absoluteString) ?? ""
            let scrim = css(SlideResolvedTheme.scrimColor)
            return "linear-gradient(\(scrim), \(scrim)), url(\"\(image)\") center / cover no-repeat"
        }
    }

    /// A CSS font stack for a curated face (installed on the Mac and iPhone), falling back to a close system design.
    static func stack(_ font: SlideFont) -> String {
        switch font {
        case .sans: return "-apple-system, \"SF Pro Text\", \"Helvetica Neue\", Helvetica, Arial, sans-serif"
        case .serif: return "\"New York\", ui-serif, Georgia, \"Times New Roman\", serif"
        case .rounded: return "ui-rounded, \"SF Pro Rounded\", -apple-system, \"Helvetica Neue\", sans-serif"
        case .mono: return "ui-monospace, \"SF Mono\", Menlo, monospace"
        default:
            let family = font.familyName ?? "Helvetica Neue"
            return "\"\(family)\", " + (font.isSerif ? "Georgia, serif" : "\"Helvetica Neue\", Arial, sans-serif")
        }
    }

    /// Black or white, whichever reads better on the accent.
    static func onAccent(_ accent: SlideColor) -> SlideColor {
        let light = SlideColor(hex: 0xFFFFFF), dark = SlideColor(hex: 0x111111)
        return light.contrast(with: accent.withAlpha(1)) >= dark.contrast(with: accent.withAlpha(1)) * 0.82 ? light : dark
    }

    /// The `:root` rule with the theme's variables.
    static func variables(_ theme: SlideResolvedTheme) -> String {
        let p = theme.palette
        let type = theme.density.type
        func px(_ v: Double) -> String { "\(Int((v).rounded()))px" }
        return """
        :root {
          color-scheme: \(p.background.isDark ? "dark" : "light");
          --bg: \(css(p.background));
          --bg-fill: \(fill(theme.fill));
          --text: \(css(p.text));
          --muted: \(css(p.muted));
          --accent: \(css(p.accent));
          --accent2: \(css(p.accent2));
          --surface: \(css(p.surface));
          --hairline: \(css(p.hairline));
          --on-accent: \(css(onAccent(p.accent)));
          --accent-soft: \(css(p.accent.withAlpha(0.14)));
          --font-heading: \(stack(theme.headingFont));
          --font-body: \(stack(theme.bodyFont));
          --font-mono: \(stack(.mono));
          --radius-sm: \(px(theme.corners.radius(8)));
          --radius: \(px(theme.corners.radius(16)));
          --radius-lg: \(px(theme.corners.radius(28)));
          --pad: \(px(76 * theme.density.margin));
          --gap: \(px(28 * theme.density.spacing));
          --text-xs: \(px(16 * type));
          --text-sm: \(px(20 * type));
          --text-base: \(px(26 * type));
          --text-lg: \(px(32 * type));
          --text-xl: 44px;
          --text-2xl: 60px;
          --text-3xl: 84px;
          --text-4xl: 120px;
        }
        """
    }

    /// The slides' base style and the utility classes.
    static let utilities = """
    *, *::before, *::after { box-sizing: border-box; }
    html, body { margin: 0; padding: 0; background: transparent; }
    body { -webkit-font-smoothing: antialiased; -webkit-text-size-adjust: 100%; }
    .slide { position: relative; display: block; width: 1280px; height: 720px; overflow: hidden; margin: 0;
      background: var(--bg-fill); color: var(--text); font-family: var(--font-body); font-size: var(--text-base);
      line-height: 1.4; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
    .slide aside.notes { display: none !important; }
    .slide h1, .slide h2, .slide h3, .slide h4, .slide h5 { font-family: var(--font-heading); margin: 0; line-height: 1.08;
      font-weight: 700; letter-spacing: -0.02em; }
    .slide h1 { font-size: var(--text-3xl); letter-spacing: -0.03em; }
    .slide h2 { font-size: var(--text-2xl); }
    .slide h3 { font-size: var(--text-xl); font-weight: 650; }
    .slide h4 { font-size: var(--text-lg); font-weight: 600; letter-spacing: -0.01em; }
    .slide h5 { font-size: var(--text-base); font-weight: 600; letter-spacing: 0; }
    .slide p { margin: 0; }
    .slide ul, .slide ol { margin: 0; padding-left: 1.15em; }
    .slide li + li { margin-top: 0.45em; }
    .slide li::marker { color: var(--accent); }
    .slide img { display: block; max-width: 100%; }
    .slide a { color: var(--accent); text-decoration: none; }
    .slide strong, .slide b { font-weight: 700; }
    .slide code { font-family: var(--font-mono); font-size: 0.84em; background: var(--surface); padding: 0.08em 0.34em;
      border-radius: 6px; }
    .slide pre { font-family: var(--font-mono); font-size: var(--text-sm); line-height: 1.55; background: var(--surface);
      border-radius: var(--radius); padding: 26px 30px; margin: 0; white-space: pre; overflow: hidden; }
    .slide pre code { background: none; padding: 0; font-size: inherit; border-radius: 0; }
    .slide table { border-collapse: collapse; width: 100%; font-size: var(--text-sm); }
    .slide th, .slide td { text-align: left; padding: 14px 18px; border-bottom: 1px solid var(--hairline); vertical-align: top; }
    .slide th { font-weight: 600; color: var(--muted); font-size: var(--text-xs); text-transform: uppercase; letter-spacing: 0.08em; }
    .slide blockquote { margin: 0; }
    .slide svg { display: block; }

    .pad { padding: var(--pad); }
    .stack { display: flex; flex-direction: column; gap: var(--gap); }
    .row { display: flex; flex-direction: row; align-items: center; gap: var(--gap); }
    .wrap { flex-wrap: wrap; }
    .grid-2, .grid-3, .grid-4, .grid-5 { display: grid; gap: var(--gap); }
    .grid-2 { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .grid-3 { grid-template-columns: repeat(3, minmax(0, 1fr)); }
    .grid-4 { grid-template-columns: repeat(4, minmax(0, 1fr)); }
    .grid-5 { grid-template-columns: repeat(5, minmax(0, 1fr)); }
    .span-2 { grid-column: span 2; }
    .span-3 { grid-column: span 3; }
    .split { display: grid; grid-template-columns: 1fr 1fr; height: 100%; }
    .slide.split, .slide.full { height: 720px; }
    .center { display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }
    .middle { justify-content: center; }
    .between { justify-content: space-between; }
    .end { justify-content: flex-end; }
    .items-start { align-items: flex-start; }
    .items-center { align-items: center; }
    .items-end { align-items: flex-end; }
    .items-stretch { align-items: stretch; }
    .grow { flex: 1 1 0; min-width: 0; min-height: 0; }
    .full { position: absolute; inset: 0; }
    .gap-xs { gap: 8px; }
    .gap-sm { gap: calc(var(--gap) * 0.5); }
    .gap-lg { gap: calc(var(--gap) * 1.6); }
    .gap-xl { gap: calc(var(--gap) * 2.4); }
    .mt-auto { margin-top: auto; }
    .text-left { text-align: left; }
    .text-center { text-align: center; }
    .text-right { text-align: right; }
    .w-sm { max-width: 640px; }
    .w-md { max-width: 860px; }
    .w-lg { max-width: 1040px; }

    .display { font-family: var(--font-heading); font-size: var(--text-4xl); font-weight: 800; line-height: 0.96;
      letter-spacing: -0.04em; }
    .headline { font-family: var(--font-heading); font-size: var(--text-3xl); font-weight: 750; line-height: 1.02;
      letter-spacing: -0.03em; }
    .title { font-family: var(--font-heading); font-size: var(--text-2xl); font-weight: 700; line-height: 1.08;
      letter-spacing: -0.02em; }
    .subtitle { font-size: var(--text-lg); color: var(--muted); line-height: 1.35; font-weight: 400; }
    .lead { font-size: var(--text-lg); line-height: 1.4; color: var(--muted); }
    .eyebrow { font-size: var(--text-xs); font-weight: 700; letter-spacing: 0.16em; text-transform: uppercase;
      color: var(--accent); line-height: 1.2; }
    .big { font-size: var(--text-lg); }
    .small { font-size: var(--text-sm); }
    .xs { font-size: var(--text-xs); }
    .muted { color: var(--muted); }
    .accent { color: var(--accent); }
    .accent2 { color: var(--accent2); }
    .bold { font-weight: 700; }
    .medium { font-weight: 500; }
    .light { font-weight: 300; }
    .italic { font-style: italic; }
    .caps { text-transform: uppercase; letter-spacing: 0.1em; }
    .serif { font-family: "New York", ui-serif, Georgia, serif; }
    .mono { font-family: var(--font-mono); }
    .tight { line-height: 1.04; }
    .num { font-variant-numeric: tabular-nums; }

    .card { background: var(--surface); border-radius: var(--radius); padding: 32px; }
    .card-outline { border: 1.5px solid var(--hairline); border-radius: var(--radius); padding: 32px; }
    .card-accent { background: var(--accent); color: var(--on-accent); border-radius: var(--radius); padding: 32px; }
    .card-accent .muted, .card-accent .stat-label { color: var(--on-accent); opacity: 0.8; }
    .card-accent .stat-value, .card-accent .accent, .card-accent .eyebrow { color: var(--on-accent); }
    .pill, .pill-outline { display: inline-flex; align-items: center; gap: 8px; padding: 6px 16px; border-radius: 999px;
      font-size: var(--text-xs); font-weight: 600; line-height: 1.3; width: max-content; }
    .pill { background: var(--accent-soft); color: var(--accent); }
    .pill-outline { border: 1.5px solid var(--hairline); color: var(--muted); }
    .badge { display: inline-flex; align-items: center; justify-content: center; min-width: 40px; height: 40px;
      padding: 0 12px; border-radius: 999px; background: var(--accent); color: var(--on-accent); font-weight: 700;
      font-size: var(--text-xs); }
    .stat { display: flex; flex-direction: column; gap: 6px; }
    .stat-value { font-family: var(--font-heading); font-size: var(--text-3xl); font-weight: 800; line-height: 1;
      letter-spacing: -0.035em; color: var(--accent); font-variant-numeric: tabular-nums; }
    .stat-label { font-size: var(--text-sm); color: var(--muted); line-height: 1.3; }
    .icon { width: 64px; height: 64px; flex: none; border-radius: var(--radius-sm); background: var(--accent-soft);
      color: var(--accent); display: inline-flex; align-items: center; justify-content: center; font-size: 32px; line-height: 1; }
    .icon-sm { width: 44px; height: 44px; font-size: 22px; }
    .icon-lg { width: 96px; height: 96px; font-size: 48px; }
    .icon svg { width: 52%; height: 52%; }
    .bar-accent { width: 72px; height: 6px; border-radius: 3px; background: var(--accent); flex: none; }
    .divider { height: 1px; width: 100%; background: var(--hairline); flex: none; }
    .dot { width: 16px; height: 16px; border-radius: 50%; background: var(--accent); flex: none; }
    .quote { font-family: var(--font-heading); font-size: var(--text-2xl); line-height: 1.16; font-weight: 500;
      letter-spacing: -0.015em; }
    .cite { font-size: var(--text-sm); color: var(--muted); }
    .cover { width: 100%; height: 100%; object-fit: cover; }
    .scrim { position: absolute; inset: 0; background: linear-gradient(180deg, rgba(0,0,0,0) 25%, rgba(0,0,0,0.7) 100%); }
    .list-clean { list-style: none; padding: 0; }

    .slide.invert { background: var(--text); color: var(--bg); }
    .slide.invert .muted, .slide.invert .lead, .slide.invert .subtitle, .slide.invert .stat-label, .slide.invert .cite {
      color: color-mix(in srgb, var(--bg) 68%, var(--text)); }
    .slide.invert .card { background: color-mix(in srgb, var(--bg) 10%, var(--text)); }
    .slide.accent-bg { background: var(--accent); color: var(--on-accent); }
    .slide.accent-bg .muted, .slide.accent-bg .lead, .slide.accent-bg .subtitle, .slide.accent-bg .eyebrow,
    .slide.accent-bg .stat-label { color: var(--on-accent); opacity: 0.82; }
    .slide.accent-bg .accent, .slide.accent-bg .stat-value { color: var(--on-accent); }
    """
}

// MARK: - Page

/// The web page an HTML deck is drawn from: the theme's variables, the utilities, the deck's CSS and every slide
/// sanitized, under a policy that lets nothing load but Linda's own images and runs no script of the page's own.
nonisolated struct HTMLDeckPage: Equatable, Sendable {
    /// The whole page.
    var html: String
    /// Each slide's content key: what its picture depends on (the page's style and the slide's own markup).
    var slideKeys: [String]
    var slideCount: Int

    /// No network, no scripts, no frames or forms; images only from `linda-image:` and `data:`.
    static let contentSecurityPolicy = "default-src 'none'; img-src linda-image: data:; style-src 'unsafe-inline'; "
        + "font-src data:; script-src 'none'; object-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'"

    /// The deck's page. `show` draws only that slide (the others aren't laid out); nil draws them all, top to
    /// bottom. `editable` marks the texts that can be edited (`data-lid`).
    static func make(_ deck: HTMLDeck, theme: SlideResolvedTheme, show: Int? = nil, editable: Bool = false) -> HTMLDeckPage {
        let bytes = Array(deck.source.utf8)
        var slidesHTML: [String] = []
        var slideCSS: [String] = []
        for slide in deck.slides {
            let sanitized = HTMLSanitizer.sanitize(bytes, range: slide.inner, idPrefix: "s\(slide.id)-", editable: editable)
            var attributes = slide.attributes.filter { $0.name != "class" && $0.name != "data-slide" }
            let classes = (["slide"] + slide.classes.filter { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } })
                .joined(separator: " ")
            attributes.insert(HTMLAttribute(name: "class", value: classes, range: 0..<0), at: 0)
            let tag = HTMLSanitizer.startTag("section", attributes, id: nil) ?? "<section class=\"slide\">"
            let open = tag.replacingOccurrences(of: "<section", with: "<section data-slide=\"\(slide.id)\"",
                                                options: .anchored)
            slidesHTML.append(open + sanitized.html + "</section>")
            slideCSS.append(sanitized.css)
        }
        let deckCSS = HTMLDeckCSS.sanitize(deck.css) + "\n" + slideCSS.filter { !$0.isEmpty }.joined(separator: "\n")
        let style = HTMLDeckTheme.variables(theme) + "\n" + HTMLDeckTheme.utilities
        let showCSS = show.map { ".slide:not([data-slide=\"\($0)\"]) { display: none !important; }" } ?? ""
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="viewport" content="width=1280">
        <style id="linda-theme">
        \(style)
        </style>
        <style id="linda-deck">
        \(deckCSS)
        </style>
        <style id="linda-show">\(showCSS)</style>
        <style id="linda-tools"></style>
        </head><body>
        \(slidesHTML.joined(separator: "\n"))
        </body></html>
        """
        let base = String(Self.hash(style + "\u{1}" + deckCSS))
        let keys = slidesHTML.map { base + "-" + String(Self.hash($0)) }
        return HTMLDeckPage(html: html, slideKeys: keys, slideCount: slidesHTML.count)
    }

    /// FNV-1a, stable between launches (unlike `Hasher`), for cache keys.
    static func hash(_ text: String) -> UInt64 {
        var value: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x100000001b3
        }
        return value
    }
}
