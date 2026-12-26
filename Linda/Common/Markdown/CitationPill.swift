import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension EnvironmentValues {
    /// The name each citation number shows inline, such as "crusoe.ai", set by the reply that owns the sources.
    @Entry var citationLabels: [Int: String] = [:]
}

extension Citation {
    /// The short name an inline citation shows: the site's name for a web page ("Lenovo" for www.lenovo.com),
    /// the file name otherwise.
    var label: String {
        if let host = url?.host() { return Self.siteName(host) }
        return title.count > 28 ? String(title.prefix(27)) + "…" : title
    }

    /// "Lenovo" for www.lenovo.com, "Wikipedia" for en.wikipedia.org, "BBC" for bbc.co.uk: the name part of the
    /// host, capitalized (all capitals when it is three letters or fewer). An address without a name stays as it is.
    static func siteName(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".").map(String.init)
        guard parts.count >= 2, !parts.allSatisfy({ Int($0) != nil }) else { return host }
        var index = parts.count - 2
        // A two-part ending such as co.uk or com.au.
        if index > 0, parts[index + 1].count == 2, ["co", "com", "org", "net", "ac", "gov", "edu"].contains(parts[index]) { index -= 1 }
        let name = parts[index]
        return name.count <= 3 ? name.uppercased() : name.prefix(1).uppercased() + name.dropFirst()
    }
}

/// An inline citation drawn as a small rounded pill after the claim it supports.
enum CitationPill {
    /// The citation numbers a `citationScheme` link points at, in order, without repeats.
    static func numbers(in url: URL, scheme: String) -> [Int] {
        let ids = String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding ?? ""
        return ids.split(separator: ",")
            .compactMap { Int($0.split(separator: "#").first?.trimmingCharacters(in: .whitespaces) ?? "") }
            .reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The link with only the references whose sources the reply has, or nil when it has none of them,
    /// as while a reply streams before its sources arrive: a citation shows only once it can open its source.
    static func resolved(_ url: URL, scheme: String, labels: [Int: String]) -> URL? {
        let ids = String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding ?? ""
        let kept = ids.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { id in
            Int(id.split(separator: "#").first ?? "").map { labels[$0] != nil } ?? false
        }
        guard !kept.isEmpty else { return nil }
        let joined = kept.joined(separator: ",")
        return URL(string: "\(scheme):" + (joined.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? joined))
    }

    /// The page a `Markdown.sourceLinkScheme` link stands for, and the name its pill shows (the site's).
    static func page(_ url: URL) -> (url: URL, name: String)? {
        guard url.scheme == Markdown.sourceLinkScheme else { return nil }
        // The address and, for a link the reply named itself, that name after a slash; both percent-encoded.
        let parts = url.absoluteString.dropFirst(Markdown.sourceLinkScheme.count + 1).split(separator: "/", maxSplits: 1)
        guard let address = parts.first.flatMap({ String($0).removingPercentEncoding }), let page = URL(string: address) else { return nil }
        if parts.count > 1, let name = String(parts[1]).removingPercentEncoding, !name.isEmpty { return (page, name) }
        return (page, page.host().map(Citation.siteName) ?? address)
    }

    /// What the pills say: the first source's name, and how many more sources the claim cites.
    static func parts(for numbers: [Int], labels: [Int: String]) -> (name: String, more: Int) {
        guard let first = numbers.first else { return ("", 0) }
        return (labels[first] ?? "\(first)", numbers.count - 1)
    }

    /// "Lenovo", or "Lenovo +2" when the claim cites more than one source.
    static func title(for numbers: [Int], labels: [Int: String]) -> String {
        let parts = parts(for: numbers, labels: labels)
        return parts.more > 0 ? "\(parts.name) +\(parts.more)" : parts.name
    }

    /// The size of a chip's text in text of a size: 2 pt under it (13 pt in 15 pt text), as the other quiet text in a chat is.
    static func labelSize(in size: CGFloat) -> CGFloat { size - 2 }

    /// A chip's height in text of a size, and the room left and right of its name: one chip, inline and under a reply.
    static func height(in size: CGFloat) -> CGFloat { (size * 1.2).rounded() }
    static func inset(in size: CGFloat) -> CGFloat { (height(in: size) * 0.38).rounded() }

    /// The chip's fill: the text's color at a sixth, dark enough to read as a pill on a light or dark page.
    static var fill: Color {
        if let theme = ThemeStore.shared.theme { return theme.text.opacity(0.18) }
        #if os(macOS)
        return Color(nsColor: platformFill)
        #else
        return Color(uiColor: platformFill)
        #endif
    }

    /// Darker than the page it sits on, in light and dark mode (he asked for the pill darker than the background).
    #if os(macOS)
    static let platformFill = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0, alpha: 0.42) : NSColor(white: 0, alpha: 0.08)
    }
    #else
    static let platformFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.42) : UIColor(white: 0, alpha: 0.08) }
    #endif

    /// Punctuation after a chip closes up to it: "claim [Source]." not "claim [Source] .".
    static func closingUp(_ text: String) -> String {
        let rest = text.drop(while: { $0 == " " || $0 == "\u{00A0}" })
        guard rest.count < text.count, let first = rest.first, ".,;:!?)".contains(first) else { return text }
        return String(rest)
    }

    /// Between the name's capsule and the count's.
    static let gap: CGFloat = 3

    /// The citation as a text attachment, centered on the line's capitals: the source's name in a capsule and,
    /// when the claim cites more sources, their count in a second capsule beside it ("Lenovo" "+8").
    /// `label` is the chip's own font: the text's face at its plain weight (never bold, also in a heading or in bold
    /// text) at `labelSize` (13 pt in 15 pt text), in the text's own color, so a source reads as a quiet note beside the claim.
    static func attachment(_ name: String, more: Int = 0, size: CGFloat, font: PlatformFont,
                           label labelFont: PlatformFont) -> NSAttributedString {
        let height = height(in: size)
        let inset = inset(in: size)
        let titles = more > 0 ? [name, "+\(more)"] : [name]
        let sizes = titles.map { ($0 as NSString).size(withAttributes: [.font: labelFont]) }
        var x: CGFloat = 0
        let rects = sizes.map { textSize -> CGRect in
            defer { x += ceil(textSize.width) + inset * 2 + gap }
            return CGRect(x: x, y: 0, width: ceil(textSize.width) + inset * 2, height: height)
        }
        let total = CGSize(width: x - gap, height: height)
        let attachment = PillAttachment()
        attachment.pills = rects
        let drawAll = { [unowned attachment] (fill: PlatformColorType, text: PlatformColorType) in
            for (index, rect) in rects.enumerated() {
                let hovered = attachment.hovered == index || PillAttachment.hoverAll
                draw(titles[index], font: labelFont, textSize: sizes[index], rect: rect, fill: fill,
                     over: hovered ? text.withAlphaComponent(0.09) : nil, text: text)
            }
        }
        // A theme's pill is drawn in its colors; the text is styled again when the theme changes.
        let theme = ThemeStore.shared.theme
        #if os(macOS)
        // Drawn when shown, so the colors follow light and dark mode.
        attachment.image = NSImage(size: total, flipped: false) { _ in
            drawAll(theme.map { NSColor($0.text).withAlphaComponent(0.18) } ?? platformFill,
                    theme.map { NSColor($0.text) } ?? NSColor(named: "TextPrimary") ?? .labelColor)
            return true
        }
        // Drawn again on hover, not from a kept copy.
        attachment.image?.cacheMode = .never
        #else
        let format = UIGraphicsImageRendererFormat()
        let renderer = UIGraphicsImageRenderer(size: total, format: format)
        let image = { (style: UIUserInterfaceStyle) in
            let traits = UITraitCollection(userInterfaceStyle: style)
            return renderer.image { _ in
                traits.performAsCurrent {
                    drawAll(theme.map { UIColor($0.text).withAlphaComponent(0.18) } ?? platformFill,
                            theme.map { UIColor($0.text) } ?? UIColor(named: "TextPrimary") ?? .label)
                }
            }
        }
        let light = image(.light)
        light.imageAsset?.register(image(.dark), with: UITraitCollection(userInterfaceStyle: .dark))
        attachment.image = light
        #endif
        attachment.bounds = CGRect(x: 0, y: ((font.capHeight - height) / 2).rounded(), width: total.width, height: total.height)
        return NSAttributedString(attachment: attachment)
    }

    private static func draw(_ title: String, font: PlatformFont, textSize: CGSize, rect: CGRect,
                             fill: PlatformColorType, over hover: PlatformColorType? = nil, text: PlatformColorType) {
        let radius = rect.height / 2
        // The pill, and on hover the hover gray (the text's color at 9%, as Palette.hover) over the same shape.
        for color in [fill, hover].compactMap({ $0 }) {
            color.setFill()
            #if os(macOS)
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            #else
            UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
            #endif
        }
        let origin = CGPoint(x: rect.minX + (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2)
        (title as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: text])
    }
}

/// The picture of one citation: its pills' frames within it, left to right, so the text can say which one the pointer is on.
final class PillAttachment: NSTextAttachment {
    var pills: [CGRect] = []
    /// The pill the pointer is on, drawn in the hover gray (on the Mac).
    var hovered: Int?
    /// For pictures in tests: every pill drawn as if the pointer were on it.
    nonisolated(unsafe) static var hoverAll = false
}
