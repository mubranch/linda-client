import SwiftUI

// Tooltips: a small dark label that appears just below a control after a short hover,
// with its keyboard shortcut in gray. On the Mac it floats in its own window so nothing clips it.

extension View {
    /// A hover tooltip. Replaces `.help` so a system tooltip doesn't appear on top of it.
    func tip(_ text: String, shortcut: String? = nil) -> some View {
        modifier(TipModifier(text: text, shortcut: shortcut))
    }
}

struct TipLabel: View {
    let text: String
    let shortcut: String?
    var body: some View {
        HStack(spacing: 6) {
            Text(text).foregroundStyle(.white)
            if let shortcut { Text(shortcut).foregroundStyle(.white.opacity(0.55)) }
        }
        .textRole(.small)
        .lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .fixedSize()
    }
}

#if os(macOS)
import AppKit

private struct TipModifier: ViewModifier {
    let text: String
    let shortcut: String?
    @State private var box = TipViewBox()

    func body(content: Content) -> some View {
        content
            .background(TipAnchor(box: box))
            .onHover { inside in
                guard let view = box.view else { return }
                if inside { TipWindow.shared.schedule(text, shortcut: shortcut, below: view) }
                else { TipWindow.shared.hide(for: view) }
            }
            .onDisappear { if let view = box.view { TipWindow.shared.hide(for: view) } }
            .accessibilityHint(text)
    }
}

final class TipViewBox { weak var view: NSView? }

private struct TipAnchor: NSViewRepresentable {
    let box: TipViewBox
    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        box.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

/// One shared tooltip window for the whole app.
final class TipWindow {
    static let shared = TipWindow()

    private var panel: NSPanel?
    private var hosting: NSHostingView<TipLabel>?
    private var pending: DispatchWorkItem?
    private weak var owner: NSView?
    private var monitor: Any?
    /// Moving between controls shows the next tooltip at once, as menus do.
    private var lastHidden = Date.distantPast

    /// `always`: also for a window that is neither key nor main, while another app is in front (the bar shown
    /// over every app while the model uses this Mac).
    func schedule(_ text: String, shortcut: String?, below view: NSView, always: Bool = false) {
        pending?.cancel()
        owner = view
        let item = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view, always || view.window?.isKeyWindow == true || view.window?.isMainWindow == true else { return }
            self.show(text, shortcut: shortcut, below: view, always: always)
        }
        pending = item
        let delay = Date.now.timeIntervalSince(lastHidden) < 0.4 ? 0.05 : 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        installMonitor()
    }

    func hide(for view: NSView? = nil) {
        guard view == nil || view === owner else { return }
        pending?.cancel()
        pending = nil
        if panel?.isVisible == true { lastHidden = .now }
        panel?.orderOut(nil)
    }

    private func show(_ text: String, shortcut: String?, below view: NSView, always: Bool = false) {
        guard let window = view.window else { return }
        let label = TipLabel(text: text, shortcut: shortcut)
        if hosting == nil {
            let hosting = NSHostingView(rootView: label)
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            panel.contentView = hosting
            self.hosting = hosting
            self.panel = panel
        }
        guard let panel, let hosting else { return }
        hosting.rootView = label
        let size = hosting.fittingSize
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - 6 - size.height)
        if let screen = window.screen?.visibleFrame {
            if origin.y < screen.minY { origin.y = rect.maxY + 6 }
            origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        // Over another app, also a full-screen one, the tooltip follows the bar it belongs to.
        panel.collectionBehavior = always ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle] : []
        if always { panel.orderFrontRegardless() } else { panel.orderFront(nil) }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            self?.hide()
            return event
        }
    }
}
#else
private struct TipModifier: ViewModifier {
    let text: String
    let shortcut: String?
    func body(content: Content) -> some View { content.accessibilityHint(text) }
}
#endif
