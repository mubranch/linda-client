//
//  ImageFileView.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI
import ImageIO

/// An image file fitted to the panel, zoomable (pinch, or ⌘-scroll on the Mac): PNG, JPEG, GIF, WebP,
/// HEIC, AVIF, TIFF, BMP and SVG. Animated GIF, APNG, WebP and HEICS play. SVG that the system can't
/// draw falls back to WebKit.
struct ImageFileView: View {
    let data: Data
    let isSVG: Bool

    var body: some View {
        if let still = Self.still(data) {
            ZoomableImage(data: data, still: still)
        } else if isSVG, let svg = String(data: data, encoding: .utf8) {
            ArtifactWebView(html: Artifact(title: "", language: "svg", code: svg).html)
        } else {
            ContentUnavailableView("Can't Show This Image", systemImage: "photo",
                                   description: Text("The image is damaged or in a format this device can't read."))
        }
    }

    /// The first frame, or the whole image for formats ImageIO doesn't read (SVG, PDF on the Mac).
    static func still(_ data: Data) -> PlatformImage? {
        #if os(macOS)
        return NSImage(data: data)
        #else
        return UIImage(data: data)
        #endif
    }

    /// Whether the data holds more than one frame, so it should play.
    static func isAnimated(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }
}

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif

/// Plays an animated image's frames on `onFrame` until stopped, at the timing the file gives.
private final class FramePlayer {
    private var stopped = false

    func play(_ data: Data, onFrame: @escaping (CGImage) -> Void) {
        CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
            guard let self, !self.stopped else { stop.pointee = true; return }
            onFrame(frame)
        }
    }

    func stop() { stopped = true }
}

#if os(macOS)
private struct ZoomableImage: NSViewRepresentable {
    let data: Data
    let still: NSImage

    final class Coordinator { var player: FramePlayer?; var data: Data? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 8
        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.animates = false
        imageView.autoresizingMask = [.width, .height]
        imageView.frame = scroll.contentView.bounds
        scroll.documentView = imageView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.data != data, let imageView = scroll.documentView as? NSImageView else { return }
        context.coordinator.data = data
        context.coordinator.player?.stop()
        context.coordinator.player = nil
        imageView.image = still
        guard ImageFileView.isAnimated(data) else { return }
        let size = still.size
        let player = FramePlayer()
        player.play(data) { [weak imageView] frame in imageView?.image = NSImage(cgImage: frame, size: size) }
        context.coordinator.player = player
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.player?.stop() }
}
#else
private struct ZoomableImage: UIViewRepresentable {
    let data: Data
    let still: UIImage

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var player: FramePlayer?
        var data: Data?
        let imageView = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = FittingScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 8
        scroll.backgroundColor = .clear
        let imageView = context.coordinator.imageView
        imageView.contentMode = .scaleAspectFit
        scroll.imageView = imageView
        scroll.addSubview(imageView)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.data != data else { return }
        coordinator.data = data
        coordinator.player?.stop()
        coordinator.player = nil
        coordinator.imageView.image = still
        guard ImageFileView.isAnimated(data) else { return }
        let player = FramePlayer()
        player.play(data) { [weak imageView = coordinator.imageView] frame in imageView?.image = UIImage(cgImage: frame) }
        coordinator.player = player
    }

    static func dismantleUIView(_ scroll: UIScrollView, coordinator: Coordinator) { coordinator.player?.stop() }

    /// Keeps the image the size of the panel while it isn't zoomed.
    final class FittingScrollView: UIScrollView {
        weak var imageView: UIImageView?
        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale == 1 { imageView?.frame = bounds }
        }
    }
}
#endif
