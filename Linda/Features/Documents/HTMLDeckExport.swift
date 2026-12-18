import Foundation
import ImageIO
import CoreGraphics

// Exporting an HTML deck: a PDF with a vector page per slide, an editable PowerPoint file (each slide measured in
// WebKit and written as native shapes, text boxes, pictures and tables, with pictures of what PowerPoint can't
// draw), and a standalone web page (HTMLDeckStandalone). Exports use the theme's light look.

@MainActor enum HTMLDeckExport {
    /// The page exports draw from: every slide, nothing editable, the light look.
    static func page(_ deck: HTMLDeck, library: ThemeLibrary = ThemeLibrary.current) -> HTMLDeckPage {
        HTMLDeckPage.make(deck, theme: HTMLDeckTheme.resolve(deck, dark: false, library: library), show: 0)
    }

    static func pdf(source: String, library: ThemeLibrary = ThemeLibrary.current,
                    renderer: HTMLDeckRenderer = .shared) async -> Data {
        let deck = HTMLDeckParser.parse(source)
        return await renderer.pdf(page(deck, library: library))
    }

    static func pptx(source: String, title: String, library: ThemeLibrary = ThemeLibrary.current,
                     renderer: HTMLDeckRenderer = .shared) async -> Data {
        let deck = HTMLDeckParser.parse(source)
        let (slides, images) = await measure(deck, library: library, renderer: renderer)
        return HTMLDeckPPTX.write(title: title, slides: slides, images: images)
    }

    /// Every slide measured, with the pictures of its rasters, and the images the slides show (PNG or JPEG).
    static func measure(_ deck: HTMLDeck, library: ThemeLibrary = ThemeLibrary.current,
                        renderer: HTMLDeckRenderer = .shared) async -> ([HTMLDeckPPTXSlide], [String: Data]) {
        let page = page(deck, library: library)
        return await renderer.serially {
            let webView = renderer.webView
            await renderer.load(page.html)
            var slides: [HTMLDeckPPTXSlide] = []
            var images: [String: Data] = [:]
            for slide in deck.slides {
                await HTMLDeckWeb.show(slide.id, in: webView)
                await HTMLDeckWeb.settle(webView, timeout: .seconds(4))
                let json = await HTMLDeckWeb.run(HTMLDeckMeasureScript.measure, in: webView, arguments: ["index": slide.id]) as? String
                guard let json, let measurement = HTMLDeckMeasurement.decode(json) else {
                    slides.append(HTMLDeckPPTXSlide(measurement: HTMLDeckMeasurement(background: .init(color: nil, gradient: nil, raster: false),
                                                                                    items: []), rasters: [:], notes: slide.notes))
                    continue
                }
                var rasters: [String: HTMLDeckPicture] = [:]
                var targets: [(id: String, mode: String, rect: HTMLDeckMeasurement.Rect, trim: Bool)] = measurement.items.compactMap { item in
                    guard item.type == "raster", let id = item.raster else { return nil }
                    return (id, item.mode ?? "whole", item.rect, true)
                }
                if measurement.background.raster {
                    targets.insert(("background", "box", .init(x: 0, y: 0, w: HTMLDeck.width, h: HTMLDeck.height), false), at: 0)
                }
                for target in targets {
                    await HTMLDeckWeb.run("document.getElementById('linda-tools').textContent = css; return 1", in: webView,
                                          arguments: ["css": HTMLDeckMeasureScript.isolate(target.id, mode: target.mode)])
                    // Room for shadows and anything drawn outside the box; the clear edges are cut away after.
                    let margin = target.trim ? 48.0 : 0
                    let x0 = max(0, target.rect.x - margin), y0 = max(0, target.rect.y - margin)
                    let x1 = min(HTMLDeck.width, target.rect.x + target.rect.w + margin)
                    let y1 = min(HTMLDeck.height, target.rect.y + target.rect.h + margin)
                    guard x1 - x0 >= 1, y1 - y0 >= 1 else { continue }
                    let scale = 2.0
                    let pixelWidth = Int(((x1 - x0) * scale).rounded())
                    guard let image = await renderer.snapshot(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), pixelWidth: pixelWidth)
                    else { continue }
                    if target.trim {
                        guard let (trimmed, box) = trim(image) else { continue }
                        let fx = (x1 - x0) / Double(image.width), fy = (y1 - y0) / Double(image.height)
                        guard let png = trimmed.pngData else { continue }
                        rasters[target.id] = HTMLDeckPicture(data: png, rect: .init(x: x0 + Double(box.minX) * fx, y: y0 + Double(box.minY) * fy,
                                                                                     w: Double(box.width) * fx, h: Double(box.height) * fy))
                    } else if let png = image.pngData {
                        rasters[target.id] = HTMLDeckPicture(data: png, rect: .init(x: x0, y: y0, w: x1 - x0, h: y1 - y0))
                    }
                }
                await HTMLDeckWeb.run("document.getElementById('linda-tools').textContent = ''; return 1", in: webView)
                for item in measurement.items {
                    guard let src = item.image?.src, images[src] == nil, let data = imageData(src) else { continue }
                    images[src] = data
                }
                slides.append(HTMLDeckPPTXSlide(measurement: measurement, rasters: rasters, notes: slide.notes))
            }
            await HTMLDeckWeb.show(0, in: webView)
            return (slides, images)
        }
    }

    /// An image's bytes as PNG or JPEG, from Linda's image cache or a `data:` URL.
    static func imageData(_ src: String) -> Data? {
        var data: Data?
        if src.hasPrefix("data:"), let comma = src.firstIndex(of: ",") {
            let header = src[..<comma]
            let payload = String(src[src.index(after: comma)...])
            data = header.hasSuffix(";base64") ? Data(base64Encoded: payload) : payload.removingPercentEncoding?.data(using: .utf8)
        } else if let url = URL(string: src), let original = HTMLDeckImageURL.original(url) {
            data = HTMLDeckImages.shared.cached(original)
        }
        guard let data else { return nil }
        if HTMLDeckPPTX.imageExtension(data) != nil { return data }
        // WebP, GIF, HEIC: as PNG, which every PowerPoint reads.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return image.pngData
    }

    /// The image without its clear edges, and where what's left was (in pixels); nil when it's all clear.
    nonisolated static func trim(_ image: CGImage) -> (CGImage, CGRect)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width where pixels[row + x * 4 + 3] > 2 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // The context's rows run top to bottom here (CGContext with data: row 0 is the image's top).
        let box = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = image.cropping(to: box) else { return nil }
        return (cropped, box)
    }
}
