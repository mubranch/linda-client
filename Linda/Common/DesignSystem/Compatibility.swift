import SwiftUI
import WebKit

// Fallbacks for the OS 26 APIs Linda uses, so it also runs on macOS 15 and iOS 18.
// On OS 26 and later each helper calls the real API, so the look there is unchanged.

extension View {
    /// Liquid Glass in a rounded rectangle; a regular material before OS 26. A theme's surface color
    /// when a theme is chosen, as glass would wash its color out.
    @ViewBuilder func glassPanel(cornerRadius: CGFloat) -> some View {
        #if os(visionOS)
        glassBackgroundEffect(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        #else
        if let theme = ThemeStore.shared.theme {
            background(theme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        } else if #available(macOS 26, iOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        #endif
    }

    /// An exact line height; before OS 26, extra line spacing over the font's natural
    /// line height (about 1.2× its size) comes close.
    @ViewBuilder func exactLineHeight(_ height: CGFloat, fontSize: CGFloat) -> some View {
        if #available(macOS 26, iOS 26, visionOS 26, *) {
            lineHeight(.exact(points: height))
        } else {
            lineSpacing(max(0, height - fontSize * 1.2))
        }
    }

    /// The main window's toolbar has no bar of its own on the Mac: no background, no line under it and no
    /// blur of the page scrolling behind it, so only its buttons float over the page (he asked for no bar).
    /// A right-click menu whose items show their icons, as the menus opened from a button do: on the Mac a
    /// context menu leaves them out unless it is asked for them (he said the context menus were missing them).
    func iconContextMenu<Items: View>(@ViewBuilder _ items: @escaping () -> Items) -> some View {
        contextMenu { items().labelStyle(.titleAndIcon) }
    }

    /// Runs `action` when the pointer is pressed anywhere inside the view, on text, a button or empty room alike.
    /// It only watches: the click still does its own work (he asked for a click in a pane, not just in its
    /// field, to make it the one in use).
    @ViewBuilder func onClickInside(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        background(ClickWatcher(action: action))
        #else
        self
        #endif
    }

    @ViewBuilder func bareWindowToolbar() -> some View {
        #if os(macOS)
        if #available(macOS 26, *) {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar).scrollEdgeEffectHidden(true, for: .top)
        } else {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        #else
        self
        #endif
    }

}

/// A web page at a URL: SwiftUI's WebView on OS 26, a WKWebView before it.
struct URLWebView: View {
    let url: URL

    var body: some View {
        if #available(macOS 26, iOS 26, visionOS 26, *) {
            WebView(url: url)
        } else {
            LegacyWebView(url: url)
        }
    }
}

private struct LegacyWebView: PlatformViewRepresentable {
    let url: URL

    /// The URL last asked for: after a redirect the view's own URL differs, and comparing with
    /// that would load the page again on every update.
    final class Coordinator { var requested: URL? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private func update(_ view: WKWebView, _ context: Context) {
        guard context.coordinator.requested != url else { return }
        context.coordinator.requested = url
        view.load(URLRequest(url: url))
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { WKWebView() }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
    #else
    func makeUIView(context: Context) -> WKWebView { WKWebView() }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context) }
    #endif
}

#if os(macOS)
/// Watches the app's mouse-down events and reports the ones that land inside its own frame.
private struct ClickWatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ view: WatcherView, context: Context) { view.action = action }

    final class WatcherView: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === self.window,
                   self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                    self.action()
                }
                return event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
#endif
