import Foundation

/// The Linda Artifacts tool's Python source as Linda installs it: `LindaArtifacts.py` from the app's resources
/// with its placeholders filled from Linda's own Swift sources, so the page the tool draws for plain Open WebUI
/// matches Linda's: `{{DATA}}` (base64 JSON: every built-in slide theme's CSS variables, the fonts, corners and
/// densities, every built-in document theme, the slide utility stylesheet and the standalone deck page) and
/// `{{DECK_GUIDE}}` (how to write an HTML deck, in create_deck's description) and `{{REVISION}}` (in the front
/// matter, which Open WebUI keeps as the tool's manifest, so the revision Linda checks survives the server's save).
nonisolated enum ArtifactToolSource {
    /// The Python file in the app's resources.
    static let resourceName = "LindaArtifacts"

    /// The tool's source, or nil when the resource is missing.
    static let source: String? = {
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "py"),
              let template = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return fill(template)
    }()

    /// The template with its placeholders filled.
    static func fill(_ template: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: payload(), options: [.sortedKeys])) ?? Data("{}".utf8)
        let guide = HTMLDeckExamples.guide.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"\"\"", with: "\" \" \"").replacingOccurrences(of: "\n", with: " ")
        return template.replacingOccurrences(of: "{{DATA}}", with: data.base64EncodedString())
            .replacingOccurrences(of: "{{DECK_GUIDE}}", with: guide)
            .replacingOccurrences(of: "{{REVISION}}", with: String(DocumentTool.revision))
    }

    /// What the tool's pages are drawn from.
    static func payload() -> [String: Any] {
        let library = ThemeLibrary()
        var slidePresets: [String: [String: String]] = [:]
        for preset in SlideThemePreset.allCases {
            var spec = SlideThemeSpec()
            spec.preset = preset
            slidePresets[preset.rawValue] = variables(HTMLDeckTheme.variables(SlideResolvedTheme.resolve(spec, dark: false, library: library)))
        }
        var fonts: [String: String] = [:]
        for font in SlideFont.allCases { fonts[font.rawValue] = HTMLDeckTheme.stack(font) }
        var corners: [String: [String]] = [:]
        for value in SlideCorners.allCases {
            corners[value.rawValue] = [8, 16, 28].map { "\(Int(value.radius($0).rounded()))px" }
        }
        var density: [String: [String: String]] = [:]
        for value in SlideDensity.allCases {
            func px(_ v: Double) -> String { "\(Int(v.rounded()))px" }
            density[value.rawValue] = ["--pad": px(76 * value.margin), "--gap": px(28 * value.spacing),
                                       "--text-xs": px(16 * value.type), "--text-sm": px(20 * value.type),
                                       "--text-base": px(26 * value.type), "--text-lg": px(32 * value.type)]
        }
        var docPresets: [String: [String: Any]] = [:]
        for preset in DocThemePreset.allCases {
            var spec = DocThemeSpec()
            spec.preset = preset
            let theme = DocResolvedTheme.resolve(spec, dark: false, library: library)
            docPresets[preset.rawValue] = [
                "background": HTMLDeckTheme.css(theme.palette.background), "text": HTMLDeckTheme.css(theme.palette.text),
                "muted": HTMLDeckTheme.css(theme.palette.muted), "accent": HTMLDeckTheme.css(theme.palette.accent),
                "surface": HTMLDeckTheme.css(theme.opaqueSurface), "hairline": HTMLDeckTheme.css(theme.opaqueHairline),
                "heading_font": HTMLDeckTheme.stack(theme.headingFont), "body_font": HTMLDeckTheme.stack(theme.bodyFont),
                "measure": Int(theme.measure.points), "heading_style": theme.headingStyle.rawValue,
            ]
        }
        return [
            "slide_presets": slidePresets, "fonts": fonts, "corners": corners, "density": density, "doc_presets": docPresets,
            "utilities": HTMLDeckTheme.utilities, "standalone_template": HTMLDeckStandalone.template,
            "standalone_script": HTMLDeckStandalone.script,
        ]
    }

    /// `--name: value;` lines of a `:root` rule as a dictionary (color-scheme left out: the tool works it out).
    static func variables(_ rule: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in rule.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("--"), let colon = trimmed.firstIndex(of: ":") else { continue }
            var value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasSuffix(";") { value.removeLast() }
            out[String(trimmed[..<colon])] = value
        }
        return out
    }
}
