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

    /// A bar pinned to an edge with the scroll edge effect behind it; a plain inset before OS 26.
    @ViewBuilder func edgeBar<Bar: View>(_ edge: VerticalEdge, @ViewBuilder content: () -> Bar) -> some View {
        if #available(macOS 26, iOS 26, visionOS 26, *) {
            safeAreaBar(edge: edge, content: content)
        } else {
            safeAreaInset(edge: edge, content: content)
        }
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
