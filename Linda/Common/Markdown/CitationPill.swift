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
    /// The short name an inline citation shows: the site for a web page, the file name otherwise.
    var label: String {
        if let host = url?.host() {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return title.count > 28 ? String(title.prefix(27)) + "…" : title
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

    /// "crusoe.ai", or "crusoe.ai +2" when the claim cites more than one source.
    static func title(for numbers: [Int], labels: [Int: String]) -> String {
        guard let first = numbers.first else { return "" }
        let name = labels[first] ?? "\(first)"
        return numbers.count > 1 ? "\(name) +\(numbers.count - 1)" : name
    }

    static let leadingGap: CGFloat = 0

    /// The pill as a text attachment, centered on the line's capitals.
    static func attachment(_ title: String, size: CGFloat, font: PlatformFont) -> NSAttributedString {
        let labelFont = PlatformFont.systemFont(ofSize: (size * 0.78).rounded(), weight: .regular)
        let textSize = (title as NSString).size(withAttributes: [.font: labelFont])
        let height = (size * 1.3).rounded()
        let pill = CGSize(width: ceil(textSize.width) + 16, height: height)
        let total = CGSize(width: pill.width + leadingGap, height: height)

        let attachment = NSTextAttachment()
        // A theme's pill is drawn in its colors; the text is styled again when the theme changes.
        let theme = ThemeStore.shared.theme
        #if os(macOS)
        // Drawn when shown, so the colors follow light and dark mode.
        attachment.image = NSImage(size: total, flipped: false) { _ in
            draw(title, font: labelFont, textSize: textSize, pill: pill,
                 fill: theme.map { NSColor($0.text).withAlphaComponent(0.12) } ?? .secondarySystemFill,
                 text: theme.map { NSColor($0.secondaryText) } ?? .secondaryLabelColor)
            return true
        }
        #else
        let format = UIGraphicsImageRendererFormat()
        let renderer = UIGraphicsImageRenderer(size: total, format: format)
        let image = { (style: UIUserInterfaceStyle) in
            let traits = UITraitCollection(userInterfaceStyle: style)
            return renderer.image { _ in
                traits.performAsCurrent {
                    draw(title, font: labelFont, textSize: textSize, pill: pill,
                         fill: theme.map { UIColor($0.text).withAlphaComponent(0.12) } ?? .secondarySystemFill,
                         text: theme.map { UIColor($0.secondaryText) } ?? .secondaryLabel)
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

    private static func draw(_ title: String, font: PlatformFont, textSize: CGSize, pill: CGSize,
                             fill: PlatformColorType, text: PlatformColorType) {
        let rect = CGRect(x: leadingGap, y: 0, width: pill.width, height: pill.height)
        fill.setFill()
        let radius = pill.height * 0.42
        #if os(macOS)
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        #else
        UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()
        #endif
        let origin = CGPoint(x: rect.minX + (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2)
        (title as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: text])
    }
}
