import SwiftUI

// Figures: a paragraph of nothing but images is a figure, each image with its Markdown title as a caption and
// an optional width, `![Team offsite](/api/v1/files/abc/content "The team in Lisbon"){width=60%}`; two or three
// images in one paragraph sit side by side. Images load through the signed-in session when they're on the
// server (as Open WebUI's generated images and uploads are), from the web otherwise.

/// Reads a paragraph as a figure.
nonisolated enum DocFigureParser {
    /// The images of a paragraph made only of images (with `{width=…}` after one, or a `<!-- width: … -->`
    /// comment), each caption's range offset by `base`; nil for any other paragraph.
    static func parse(_ text: String, base: Int = 0) -> [DocFigureImage]? {
        let chars = Array(text.utf8)
        var i = 0
        var images: [DocFigureImage] = []
        func at(_ n: Int) -> UInt8? { n < chars.count ? chars[n] : nil }
        func skipSpace() {
            while i < chars.count {
                let c = chars[i]
                if c == 32 || c == 9 || c == 10 || c == 13 { i += 1; continue }
                // A hard line break's backslash between images.
                if c == 92, at(i + 1) == 10 { i += 1; continue }
                break
            }
        }
        func string(_ range: Range<Int>) -> String { String(decoding: chars[range], as: UTF8.self) }

        while true {
            skipSpace()
            guard i < chars.count else { break }
            if chars[i] == UInt8(ascii: "<"), string(i..<min(i + 4, chars.count)) == "<!--" {
                guard let close = find("-->", in: chars, from: i + 4) else { return nil }
                if let width = widthComment(string((i + 4)..<close)) {
                    for n in images.indices where images[n].width == nil { images[n].width = width }
                } else if !images.isEmpty {
                    return nil
                }
                i = close + 3
                continue
            }
            guard chars[i] == UInt8(ascii: "!"), at(i + 1) == UInt8(ascii: "[") else { return nil }
            // The alt text, to its matching bracket.
            var j = i + 2
            var depth = 1
            while j < chars.count {
                let c = chars[j]
                if c == 92 { j += 2; continue }
                if c == UInt8(ascii: "[") { depth += 1 }
                if c == UInt8(ascii: "]") { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j < chars.count, at(j + 1) == UInt8(ascii: "(") else { return nil }
            let alt = DocumentMarkdown.plainText(DocumentMarkdown.parseInlines(string((i + 2)..<j)))
            j += 2
            while at(j) == 32 { j += 1 }
            // The destination: <…> or a run without spaces, its parentheses balanced.
            var url = ""
            if at(j) == UInt8(ascii: "<") {
                guard let close = chars[j...].firstIndex(of: UInt8(ascii: ">")) else { return nil }
                url = string((j + 1)..<close)
                j = close + 1
            } else {
                let start = j
                var parens = 0
                while j < chars.count {
                    let c = chars[j]
                    if c == 32 || c == 10 { break }
                    if c == UInt8(ascii: "(") { parens += 1 }
                    if c == UInt8(ascii: ")") { if parens == 0 { break }; parens -= 1 }
                    j += 1
                }
                url = string(start..<j)
            }
            while at(j) == 32 || at(j) == 10 { j += 1 }
            // The title, which is the caption.
            var caption: DocText?
            if let q = at(j), q == UInt8(ascii: "\"") || q == UInt8(ascii: "'") {
                let start = j + 1
                var k = start
                while k < chars.count, chars[k] != q { k += chars[k] == 92 ? 2 : 1 }
                guard k < chars.count else { return nil }
                let raw = string(start..<k)
                let unescaped = raw.replacingOccurrences(of: "\\" + String(UnicodeScalar(q)), with: String(UnicodeScalar(q)))
                caption = DocText(text: unescaped, range: (base + start)..<(base + k))
                j = k + 1
                while at(j) == 32 { j += 1 }
            }
            guard at(j) == UInt8(ascii: ")") else { return nil }
            j += 1
            var image = DocFigureImage(alt: alt, url: url, caption: caption, width: nil)
            // `{width=50%}` right after it.
            var k = j
            while at(k) == 32 { k += 1 }
            if at(k) == UInt8(ascii: "{"), let close = chars[k...].firstIndex(of: UInt8(ascii: "}")) {
                image.width = attributeWidth(string((k + 1)..<close))
                j = close + 1
            }
            images.append(image)
            i = j
        }
        return images.isEmpty ? nil : images
    }

    /// The width a `{…}` attribute list asks for: `width=50%`, `width="320px"`, `width: 40%`.
    static func attributeWidth(_ attributes: String) -> DocImageWidth? {
        guard let match = attributes.range(of: #"width\s*[=:]\s*("[^"]*"|'[^']*'|[^\s}]+)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let value = attributes[match].drop { $0 != "=" && $0 != ":" }.dropFirst()
        return DocImageWidth(String(value))
    }

    /// The width a comment's text asks for (`width: 50%`), nil for any other comment.
    static func widthComment(_ inside: String) -> DocImageWidth? {
        let text = inside.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("width") else { return nil }
        let value = text.dropFirst(5).drop { $0 == " " || $0 == ":" || $0 == "=" }
        return DocImageWidth(String(value))
    }

    private static func find(_ needle: String, in chars: [UInt8], from start: Int) -> Int? {
        let n = Array(needle.utf8)
        guard chars.count >= n.count, start <= chars.count - n.count else { return nil }
        for k in start...(chars.count - n.count) where Array(chars[k..<(k + n.count)]) == n { return k }
        return nil
    }
}

// MARK: - Loading

/// Images for figures, loaded once per session: through the signed-in session for the server's own files
/// (`/api/v1/files/<id>/content`, relative or absolute) and from the web otherwise.
@MainActor
enum DocImageLoader {
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    static func cached(_ url: String) -> Data? { cache.object(forKey: url as NSString) as Data? }

    static func load(_ url: String, api: APIClient?) async throws -> Data {
        if let hit = cached(url) { return hit }
        let data: Data
        if let api {
            data = try await api.markdownImage(url)
        } else if url.hasPrefix("data:"), let comma = url.firstIndex(of: ","), url[..<comma].hasSuffix(";base64"),
                  let decoded = Data(base64Encoded: String(url[url.index(after: comma)...])) {
            data = decoded
        } else {
            guard let link = URL(string: url), ["http", "https"].contains(link.scheme?.lowercased() ?? "") else { throw URLError(.badURL) }
            let (loaded, response) = try await URLSession.shared.data(from: link)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
            data = loaded
        }
        cache.setObject(data as NSData, forKey: url as NSString, cost: data.count)
        return data
    }
}

// MARK: - Views

/// A figure on the page: its images (side by side when there are several) and their captions, centered.
struct DocFigureView: View {
    let block: Int
    let figure: DocFigure
    let style: DocPageStyle
    let session: DocumentEditSession?
    /// The text column's width, for widths given as a share of it, until the figure has measured its own.
    var column: CGFloat
    @State private var measured: CGFloat?

    var body: some View {
        let images = figure.images
        let column = measured ?? column
        let captionLook = DocTextLook(face: style.theme.bodyFont, size: (style.base * 0.84).rounded(), weight: .regular, color: style.muted,
                                      alignment: .center)
        Group {
            if images.count == 1, let image = images.first {
                item(image, index: 0, captionLook: captionLook, maxWidth: image.width.map { CGFloat($0.points(in: Double(column))) } ?? column)
                    .frame(maxWidth: .infinity)
            } else {
                let gap = style.base * 0.9
                let each = (column - gap * CGFloat(images.count - 1)) / CGFloat(max(images.count, 1))
                HStack(alignment: .top, spacing: gap) {
                    ForEach(Array(images.enumerated()), id: \.offset) { n, image in
                        item(image, index: n, captionLook: captionLook, maxWidth: image.width.map { CGFloat($0.points(in: Double(each))) } ?? each)
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
        }
        .padding(.vertical, style.base * 0.3)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured = $0 }
        .uiTestID("document.figure.\(block)")
    }

    private func item(_ image: DocFigureImage, index: Int, captionLook: DocTextLook, maxWidth: CGFloat) -> some View {
        VStack(spacing: style.base * 0.5) {
            DocRemoteImage(url: image.url, alt: image.alt, style: style, maxWidth: maxWidth, natural: image.width == nil)
            if let caption = image.caption, !caption.text.isEmpty || session?.editing == .caption(block, index) {
                DocEditableText(element: .caption(block, index), text: caption.text, look: captionLook, style: style, session: session)
                    .frame(maxWidth: max(maxWidth, 160))
            }
        }
    }
}

/// An image loaded for the page: a quiet card while it loads, the alt text when it can't.
struct DocRemoteImage: View {
    @Environment(AppModel.self) private var app
    let url: String
    let alt: String
    let style: DocPageStyle
    let maxWidth: CGFloat
    /// Shown no wider than the picture itself (small images stay small); off when a width was asked for.
    var natural = true
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        Group {
            if let data = data ?? DocImageLoader.cached(url), let image = DocImageData.cgImage(data) {
                let pixels = CGSize(width: image.width, height: image.height)
                let width = natural ? min(maxWidth, pixels.width) : maxWidth
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    // At most this wide, and narrower when the page is (a panel narrower than the text column):
                    // a fixed width would hold the page open and push it past the panel's edge.
                    .frame(maxWidth: width)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityLabel(alt.isEmpty ? "Image" : alt)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(style.surface)
                    .frame(maxWidth: maxWidth)
                    .frame(height: min(maxWidth * 0.56, 320))
                    .overlay {
                        if failed {
                            VStack(spacing: 6) {
                                Image(systemName: "photo").font(.system(size: 22, weight: .light))
                                if !alt.isEmpty { Text(alt).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.center) }
                            }
                            .foregroundStyle(style.muted)
                            .padding(12)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .accessibilityLabel(alt.isEmpty ? "Image" : alt)
            }
        }
        .task(id: url) {
            guard DocImageLoader.cached(url) == nil else { return }
            do {
                data = try await DocImageLoader.load(url, api: app.api)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
