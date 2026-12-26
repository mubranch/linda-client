//
//  DesktopShots.swift
//  Linda
//
//  The screenshots a reply's desktop steps took: small in a row while the steps are folded, one under each
//  step when they are open. Clicking one opens it in Quick Look on the Mac (the space bar too, once it has
//  the focus), full screen on iOS.
//

import SwiftUI
import CryptoKit
#if os(macOS)
import Quartz
#endif

/// Screenshots already loaded, by address, so folding and opening the steps doesn't load them again.
enum DesktopShotCache {
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    static func data(for link: String) -> Data? { cache.object(forKey: link as NSString) as Data? }
    static func keep(_ data: Data, for link: String) { cache.setObject(data as NSData, forKey: link as NSString, cost: data.count) }

    /// What kind of picture the bytes are, as a file name's ending (Quick Look goes by it).
    nonisolated static func fileExtension(of data: Data) -> String {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if head.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if head.count == 12, head.starts(with: [0x52, 0x49, 0x46, 0x46]), Array(head[8...]) == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        return "jpg"
    }

    /// The name of a screenshot's file: the same for the same address, and never the address itself (it can be the picture).
    nonisolated static func fileName(for link: String, data: Data) -> String {
        let digest = SHA256.hash(data: Data(link.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "Screenshot \(digest).\(fileExtension(of: data))"
    }

    #if os(macOS)
    /// The loaded screenshot as a file in the app's temporary folder, for Quick Look.
    static func file(for link: String) -> URL? {
        guard let data = data(for: link) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Screenshots", isDirectory: true)
        let url = folder.appendingPathComponent(fileName(for: link, data: data))
        if FileManager.default.fileExists(atPath: url.path) { return url }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
    #endif
}

#if os(macOS)
/// Quick Look for screenshots: the system's preview panel, with the reply's other screenshots beside the one
/// opened (the arrow keys move between them), zooming out of and back into the small picture in the reply.
final class DesktopShotPreview: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = DesktopShotPreview()

    private final class Item: NSObject, QLPreviewItem {
        let link: String
        let url: URL
        let title: String
        init(link: String, url: URL, title: String) { self.link = link; self.url = url; self.title = title }
        var previewItemURL: URL! { url }
        var previewItemTitle: String! { title }
    }

    private final class Anchor { weak var view: NSView? }

    private var items: [Item] = []
    /// Where each screenshot is drawn in the reply, by address: the panel zooms from there.
    private var anchors: [String: Anchor] = [:]

    func note(_ view: NSView, for link: String) {
        let anchor = anchors[link] ?? Anchor()
        anchor.view = view
        anchors[link] = anchor
    }

    /// Opens `link` (with `links`, the screenshots shown with it), or closes the panel when it already shows it.
    func toggle(_ link: String, among links: [String]) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, panel.dataSource === self, items.indices.contains(panel.currentPreviewItemIndex),
           items[panel.currentPreviewItemIndex].link == link {
            return panel.orderOut(nil)
        }
        // Only the ones already loaded: the panel shows files.
        var all: [String] = []
        for one in links.contains(link) ? links : [link] where !all.contains(one) { all.append(one) }
        let loaded = all.compactMap { link in DesktopShotCache.file(for: link).map { (link, $0) } }
        items = loaded.enumerated().map { index, pair in
            Item(link: pair.0, url: pair.1, title: loaded.count > 1 ? "Screenshot \(index + 1) of \(loaded.count)" : "Screenshot")
        }
        guard let index = items.firstIndex(where: { $0.link == link }) else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = index
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        items.indices.contains(index) ? items[index] : nil
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        guard let item = item as? Item, let view = anchors[item.link]?.view, let window = view.window else { return .zero }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

/// Marks where a screenshot is drawn, for Quick Look's zoom.
private struct DesktopShotAnchor: NSViewRepresentable {
    let link: String

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { DesktopShotPreview.shared.note(view, for: link) }
}
#endif

/// One screenshot, fitted under `maxHeight`. Clicking it opens it in Quick Look on the Mac, and so does the
/// space bar once it was clicked or tabbed to; on iOS it opens full screen, where it zooms.
struct DesktopShot: View {
    @Environment(AppModel.self) private var app
    let link: String
    let maxHeight: CGFloat
    /// The screenshots shown with this one, which Quick Look pages through.
    var siblings: [String] = []
    @State private var data: Data?
    @State private var failed = false
    @State private var fullScreen = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let data, let image = ImageFileView.still(data) {
                let size = image.size
                let aspect = size.height > 0 ? size.width / size.height : 1.6
                let small = picture(image)
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: maxHeight * aspect, maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.hairline))
                    .contentShape(Rectangle())
                #if os(macOS)
                small
                    .background(DesktopShotAnchor(link: link))
                    .focusable()
                    .focused($focused)
                    .focusEffectDisabled()
                    // The selection, as a picture selected in Finder or Photos has it.
                    .overlay {
                        if focused { RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.primary, lineWidth: 2) }
                    }
                    .onTapGesture {
                        focused = true
                        quickLook()
                    }
                    .onKeyPress(.space) {
                        quickLook()
                        return .handled
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Screenshot")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { quickLook() }
                    .uiTestID("desktop.shot")
                #else
                Button { fullScreen = true } label: { small }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Screenshot")
                    .uiTestID("desktop.shot")
                    .fullScreenArtifactSheet(isPresented: $fullScreen, title: "Screenshot") {
                        ImageFileView(data: data, isSVG: false)
                    }
                #endif
            } else {
                RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                    .fill(Palette.hover)
                    .frame(width: maxHeight * 1.6, height: maxHeight)
                    .overlay {
                        if failed || data != nil {
                            Image(systemName: "photo").foregroundStyle(Palette.secondaryText)
                        }
                    }
            }
        }
        .task(id: link) { await load() }
    }

    #if os(macOS)
    private func quickLook() { DesktopShotPreview.shared.toggle(link, among: siblings) }
    #endif

    private func picture(_ image: PlatformImage) -> some View {
        #if os(macOS)
        Image(nsImage: image).resizable().interpolation(.high)
        #else
        Image(uiImage: image).resizable().interpolation(.high)
        #endif
    }

    private func load() async {
        if let kept = DesktopShotCache.data(for: link) { data = kept; return }
        guard let api = app.api else { failed = true; return }
        do {
            let loaded = try await api.markdownImage(link)
            DesktopShotCache.keep(loaded, for: link)
            data = loaded
        } catch {
            failed = !Task.isCancelled
        }
    }
}

/// A reply's screenshots in a row, small.
struct DesktopShotStrip: View {
    let links: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    DesktopShot(link: link, maxHeight: 56, siblings: links)
                }
            }
            .padding(.vertical, 1)
        }
    }
}
