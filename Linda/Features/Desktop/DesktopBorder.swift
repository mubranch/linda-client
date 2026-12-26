#if os(macOS)
import AppKit

/// While a reply uses the Mac Linda runs on (through Cua Driver, or Tether on this Mac): a green line around
/// every display, over every app, full-screen ones and every Space included, so it is plain that Linda is at
/// work on the screen. It stays for as long as the reply does, steady between its steps, and goes when the reply
/// ends, fails or is stopped. Clicks pass through it and it never takes the keyboard.
///
/// It is drawn on every display: neither Cua Driver nor Tether says which one the model is working on.
final class DesktopBorder {
    /// The green of Linda's icon (AppIcon.icon's fill, Display P3).
    static let color = NSColor(displayP3Red: 0.77647, green: 0.94902, blue: 0.30588, alpha: 1)
    static let width: CGFloat = 3

    /// How round a display's top corners are, in points. macOS has no call that says; what it does say is whether
    /// a display is built in and has a camera housing (a safe area at the top). Those MacBook displays are round at
    /// the top and square at the bottom. Any other display, an external one or one Linda can't tell, gets square
    /// corners, which are never wrong by more than a missing curve.
    ///
    /// The curve is the line's outer edge. At 10 points it was drawn on his 14-inch MacBook Pro (the display is
    /// found to be built in, with a 32 point safe area), but he saw no curve: next to a 3 point line that is too
    /// little to read as one, and if the glass is rounder than that, the arc is the part that gets cut off. A
    /// curve at least as wide as the screen's own stays inside it whole, so this one is chosen wide enough to be
    /// both seen and clear of the corner; the cost is a few points of desktop between the line and the corner.
    static let notchedTopRadius: CGFloat = 18

    static func topRadius(builtIn: Bool, safeTop: CGFloat) -> CGFloat { builtIn && safeTop > 0 ? notchedTopRadius : 0 }

    /// The line's path in a view of this size (origin at the bottom left): along the edges, half its width in, round
    /// at the top by `topRadius`. Behind a camera housing the line simply isn't seen.
    static func path(size: CGSize, topRadius: CGFloat) -> CGPath {
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: width / 2, dy: width / 2)
        let radius = max(0, min(topRadius - width / 2, min(rect.width, rect.height) / 2))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - radius))
        if radius > 0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX + radius, y: rect.maxY), radius: radius) }
        else { path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY)) }
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.maxY))
        if radius > 0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY - radius), radius: radius) }
        else { path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)) }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }

    static let layerName = "linda.desktop.border"
    private var panels: [NSPanel] = []
    private var screensObserver: NSObjectProtocol?
    var isShown: Bool { !panels.isEmpty }

    func set(_ on: Bool) {
        guard on != isShown else { return }
        if on {
            build()
            // A display plugged in, taken away or rearranged: the lines follow.
            screensObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                     object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.build() }
            }
        } else {
            if let screensObserver { NotificationCenter.default.removeObserver(screensObserver) }
            screensObserver = nil
            clear()
        }
    }

    /// Whether pictures of the screen may show the line; kept out of them where macOS still honors it, as the Stop bar is.
    func setSharing(_ type: NSWindow.SharingType) { panels.forEach { $0.sharingType = type } }

    private func clear() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels = []
    }

    private func build() {
        clear()
        panels = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.level = .statusBar
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.sharingType = DesktopStopBar.sharing
            panel.setAccessibilityElement(false)
            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            let builtIn = number.map { CGDisplayIsBuiltin($0) != 0 } ?? false
            let line = CAShapeLayer()
            line.frame = view.bounds
            line.path = Self.path(size: screen.frame.size, topRadius: Self.topRadius(builtIn: builtIn, safeTop: screen.safeAreaInsets.top))
            line.fillColor = nil
            line.strokeColor = Self.color.cgColor
            line.lineWidth = Self.width
            line.name = Self.layerName
            view.layer?.addSublayer(line)
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }
}
#endif
