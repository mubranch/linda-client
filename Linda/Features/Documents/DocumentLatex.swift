import ImageIO
import SwiftMath
import SwiftUI

// A ```latex block in a document: bare TeX, drawn as a display formula. SwiftMath (MIT, from Swift Package
// Manager) typesets it natively with its bundled Latin Modern Math font, so it works offline and draws the same
// picture on the page and in the PDF, Word and HTML exports. Each paragraph of the block is one formula; the
// wrappers models often add ($$…$$, \[…\], an equation environment, \label) are taken off first.

/// A fenced block the document page draws that slides leave as code: a LaTeX formula, or a CSV table.
nonisolated enum DocExtraBlock: Equatable, Sendable {
    case latex, csv

    init?(language: String) {
        switch language.lowercased() {
        case "latex", "tex", "math", "katex", "equation": self = .latex
        case "csv", "tsv": self = .csv
        default: return nil
        }
    }
}

nonisolated enum DocLatex {
    /// The block's formulas, one per paragraph, each without its wrappers; none while it's empty.
    static func formulas(_ source: String) -> [String] {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
        var paragraphs: [String] = []
        var current: [String] = []
        // A blank line inside an environment doesn't end the formula.
        var depth = 0
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty, depth == 0 {
                if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
                current = []
                continue
            }
            depth += trimmed.components(separatedBy: "\\begin{").count - 1
            depth -= trimmed.components(separatedBy: "\\end{").count - 1
            depth = max(depth, 0)
            current.append(line)
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
        return paragraphs.map(clean).filter { !$0.isEmpty }
    }

    /// A formula without what SwiftMath doesn't need or read: math delimiters, an equation environment around it,
    /// labels, tags and `\nonumber`, comments.
    static func clean(_ formula: String) -> String {
        var text = formula.components(separatedBy: "\n").map { line -> String in
            // A `%` comment to the end of the line (not `\%`).
            var out = ""
            var previous: Character?
            for ch in line {
                if ch == "%", previous != "\\" { break }
                out.append(ch)
                previous = ch
            }
            return out
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("$$", "$$"), ("\\[", "\\]"), ("\\(", "\\)"), ("$", "$")]
        where text.hasPrefix(open) && text.hasSuffix(close) && text.count >= open.count + close.count {
            text = String(text.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        for env in ["equation", "equation*", "displaymath", "math"] {
            let open = "\\begin{\(env)}", close = "\\end{\(env)}"
            if text.hasPrefix(open), text.hasSuffix(close) {
                text = String(text.dropFirst(open.count).dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        for pattern in [#"\\label\{[^}]*\}"#, #"\\tag\*?\{[^}]*\}"#, #"\\nonumber\b"#, #"\\notag\b"#] {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A formula drawn: its picture and the size to show it at, in points.
struct DocFormulaImage {
    let image: CGImage
    let size: CGSize
}

/// Typesets formulas with SwiftMath, keeping what it drew for the session.
@MainActor
enum DocLatexRenderer {
    enum Outcome {
        case drawn(DocFormulaImage)
        case failed(String)
    }

    private static var cache: [String: Outcome] = [:]

    /// One formula at `fontSize` points in `color`, drawn at `scale` pixels per point.
    static func render(_ formula: String, fontSize: CGFloat, color: SlideColor, scale: CGFloat = 2) -> Outcome {
        let key = "\(fontSize)|\(scale)|\(color.hex)|\(formula)"
        if let cached = cache[key] { return cached }
        let outcome = draw(formula, fontSize: fontSize, color: color, scale: scale)
        if cache.count > 400 { cache.removeAll() }
        cache[key] = outcome
        return outcome
    }

    private static func draw(_ formula: String, fontSize: CGFloat, color: SlideColor, scale: CGFloat) -> Outcome {
        #if os(macOS)
        let platformColor = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        #else
        let platformColor = UIColor(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        #endif
        // Drawn `scale` times larger, then shown at its size in points.
        let math = MTMathImage(latex: formula, fontSize: fontSize * scale, textColor: platformColor, labelMode: .display,
                               textAlignment: .center)
        let (error, image) = math.asImage()
        if let error { return .failed(error.localizedDescription) }
        guard let image else { return .failed("The formula couldn't be drawn.") }
        #if os(macOS)
        guard image.size.width > 0, image.size.height > 0,
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .failed("The formula is empty.") }
        #else
        guard image.size.width > 0, image.size.height > 0, let cg = image.cgImage else { return .failed("The formula is empty.") }
        #endif
        return .drawn(DocFormulaImage(image: cg, size: CGSize(width: image.size.width / scale, height: image.size.height / scale)))
    }

    /// A block's formulas as one picture for an export, centered one above the other; nil when none can be drawn.
    static func asset(_ source: String, fontSize: CGFloat, color: SlideColor, scale: CGFloat = 3) -> DocAsset? {
        let drawn = DocLatex.formulas(source).compactMap { formula -> DocFormulaImage? in
            if case .drawn(let image) = render(formula, fontSize: fontSize, color: color, scale: scale) { return image }
            return nil
        }
        guard !drawn.isEmpty else { return nil }
        let gap = fontSize * 0.8
        let width = drawn.map(\.size.width).max() ?? 0
        let height = drawn.map(\.size.height).reduce(0, +) + gap * CGFloat(drawn.count - 1)
        let pixels = CGSize(width: (width * scale).rounded(.up), height: (height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // From the top down (CoreGraphics counts from the bottom).
        var y = pixels.height
        for formula in drawn {
            let w = formula.size.width * scale, h = formula.size.height * scale
            y -= h
            context.draw(formula.image, in: CGRect(x: (pixels.width - w) / 2, y: y, width: w, height: h))
            y -= gap * scale
        }
        guard let image = context.makeImage(), let png = DocImageData.png(image) else { return nil }
        return DocAsset(png: png, size: CGSize(width: width, height: height))
    }
}

/// A LaTeX block on the page: each formula centered in the text's color, shrunk to fit the column; a formula
/// SwiftMath can't read shows its source and why.
struct DocLatexView: View {
    let source: String
    let style: DocPageStyle

    var body: some View {
        let formulas = DocLatex.formulas(source)
        VStack(spacing: style.base * 0.7) {
            if formulas.isEmpty {
                Text("Formula")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(style.muted)
                    .frame(maxWidth: .infinity, minHeight: style.base * 3)
                    .background(style.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            ForEach(Array(formulas.enumerated()), id: \.offset) { _, formula in
                switch DocLatexRenderer.render(formula, fontSize: (style.base * 1.12).rounded(), color: style.theme.palette.text) {
                case .drawn(let drawn):
                    Image(decorative: drawn.image, scale: drawn.image.width > 0 ? CGFloat(drawn.image.width) / drawn.size.width : 2)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: drawn.size.width, maxHeight: drawn.size.height)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(formula)
                case .failed(let reason):
                    VStack(alignment: .leading, spacing: 4) {
                        Text(formula).font(style.codeLook.font).foregroundStyle(style.text)
                        Label(reason, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11)).foregroundStyle(style.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(style.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(.vertical, style.base * 0.3)
        .frame(maxWidth: .infinity)
        .uiTestID("document.latex")
    }
}
