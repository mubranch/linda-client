import SwiftUI

// What an export embeds for a document's or a deck's drawn blocks and images: charts drawn by the same view as
// the panel (ImageRenderer), Mermaid diagrams drawn by WebKit, and figures' images loaded through the session,
// all as PNGs. HTML (and so the PDF) embeds them as data URLs, Word and PowerPoint as media.

/// A picture an export embeds: PNG data and the size to show it at, in points.
nonisolated struct DocAsset: Equatable, Sendable {
    var png: Data
    var size: CGSize
}

nonisolated enum DocAssetKey {
    /// The key of a chart's or a diagram's picture: its language and a hash of its source.
    static func block(_ language: String, _ source: String) -> String {
        "linda-asset://\(language.lowercased())/\(fnv(source.trimmingCharacters(in: .whitespacesAndNewlines)))"
    }

    /// FNV-1a, 64 bits, in hex: the same for the same text in every run.
    static func fnv(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }
}

@MainActor
enum DocumentAssets {
    /// The pictures a document's export needs, in its paper theme: its charts and diagrams by
    /// `DocAssetKey.block`, its figures' images by URL. Ones that can't be drawn or loaded are left out.
    static func prepare(title: String, markdown: String, library: ThemeLibrary = ThemeLibrary.current, api: APIClient?) async -> [String: DocAsset] {
        let (theme, _, blocks) = DocumentExport.prepared(title: title, markdown: markdown, library: library)
        var codes: [(String, String)] = []
        var urls: [String] = []
        collect(blocks, codes: &codes, urls: &urls)
        var assets: [String: DocAsset] = [:]
        let width = CGFloat(min(theme.measure.pageInches, 7) * 72)
        let look = DocChartLook(palette: theme.palette, headingFont: theme.headingFont, bodyFont: theme.bodyFont, size: 10.5)
        let style = DiagramStyle(palette: theme.palette, font: theme.bodyFont, fontSize: 15)
        for (language, source) in codes {
            let key = DocAssetKey.block(language, source)
            guard assets[key] == nil else { continue }
            switch DocRichBlock(language: language) {
            case .chart?:
                if let chart = DocChart.parse(source), let image = DocChartView.png(chart, look: look, width: width, scale: 3) {
                    assets[key] = DocAsset(png: image.data, size: image.size)
                }
            case .mermaid?:
                if case .drawn(let image) = await DiagramRenderer.shared.render(source, style: style) {
                    // Drawn at 15 px type; shown at three quarters of that in points, as the page's 11 pt text.
                    let scale = min(0.75, width / max(image.size.width, 1))
                    assets[key] = DocAsset(png: image.png, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
                }
            case nil:
                if DocExtraBlock(language: language) == .latex,
                   let asset = DocLatexRenderer.asset(source, fontSize: 13, color: theme.palette.text) {
                    assets[key] = asset
                }
            }
        }
        await withTaskGroup(of: (String, DocAsset?).self) { group in
            for url in Set(urls) {
                group.addTask { @MainActor in
                    guard let data = try? await DocImageLoader.load(url, api: api), let image = DocImageData.normalized(data) else { return (url, nil) }
                    // Pixels at 96 per inch, as a browser prints them.
                    return (url, DocAsset(png: image.png, size: CGSize(width: image.size.width * 0.75, height: image.size.height * 0.75)))
                }
            }
            for await (url, asset) in group { if let asset { assets[url] = asset } }
        }
        return assets
    }

    private static func collect(_ blocks: [DocumentMarkdown.Block], codes: inout [(String, String)], urls: inout [String]) {
        for block in blocks {
            switch block {
            case .code(let language, let text) where DocRichBlock(language: language) != nil || DocExtraBlock(language: language) == .latex:
                codes.append((language, text))
            case .figure(let images): urls += images.map(\.url)
            case .quote(let inner): collect(inner, codes: &codes, urls: &urls)
            case .callout(_, _, let inner): collect(inner, codes: &codes, urls: &urls)
            case .list(let list): for item in list.items { collect(item.blocks, codes: &codes, urls: &urls) }
            default: break
            }
        }
    }
}

/// A Markdown deck's charts and diagrams as pictures, for the HTML deck it becomes (HTMLDeckConvert).
@MainActor
enum SlideAssets {
    /// The URL a slide's chart or diagram is stored under among an export's images.
    nonisolated static func url(slide: Int, language: String, code: String) -> URL? {
        URL(string: "linda-asset://slide\(slide)/\(language.lowercased())/\(DocAssetKey.fnv(code.trimmingCharacters(in: .whitespacesAndNewlines)))")
    }

    /// A slide's look for its charts, at a slide's scale.
    static func chartLook(_ theme: SlideTheme, scale: CGFloat) -> DocChartLook {
        DocChartLook(palette: theme.resolved.palette, headingFont: theme.resolved.headingFont, bodyFont: theme.resolved.bodyFont,
                     size: (theme.bodySize * 0.72 * scale).rounded(), showsTitle: true)
    }

    static func diagramStyle(_ theme: SlideTheme) -> DiagramStyle {
        DiagramStyle(palette: theme.resolved.palette, font: theme.resolved.bodyFont, fontSize: 18)
    }

    /// PNGs of the deck's charts and diagrams for PowerPoint, by `url(slide:language:code:)`.
    static func pictures(for deck: SlideDeck) async -> [URL: Data] {
        var out: [URL: Data] = [:]
        for slide in deck.slides {
            let theme = SlideTheme.of(slide, scheme: .light)
            let twoColumn = slide.layout == .twoColumn || slide.layout == .comparison
            for case .code(let language, let code) in slide.blocks {
                guard let kind = DocRichBlock(language: language), let url = url(slide: slide.id, language: language, code: code) else { continue }
                switch kind {
                case .chart:
                    var look = chartLook(theme, scale: 1)
                    look.plotHeight = twoColumn ? 300 : 320
                    if let chart = DocChart.parse(code), let image = DocChartView.png(chart, look: look, width: twoColumn ? 520 : 1088, scale: 2) {
                        out[url] = image.data
                    }
                case .mermaid:
                    if case .drawn(let image) = await DiagramRenderer.shared.render(code, style: diagramStyle(theme)) { out[url] = image.png }
                }
            }
        }
        return out
    }
}
