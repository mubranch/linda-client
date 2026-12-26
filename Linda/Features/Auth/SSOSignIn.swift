import CoreImage.CIFilterBuiltins
import SwiftUI
import WebKit

/// A single sign-on provider the server's sign-in page offers.
struct SSOProvider: Identifiable, Hashable {
    var id: String
    var name: String
    var server: URL

    /// Where Open WebUI starts the provider's sign-in, as the web app's buttons go.
    var loginURL: URL { server.appending(path: "oauth/\(id)/login") }
}

/// Single sign-on in a web view of its own: the provider's pages, then Open WebUI's own (an authenticator
/// step when the admin requires one). Open WebUI ends a single sign-on by setting the session as its
/// `token` cookie, which is read here and checked with the server; nothing the pages store outlives the sheet.
struct SSOSignInSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var provider: SSOProvider
    var failed: (String) -> Void
    @State private var host = ""
    @State private var checking = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in with \(provider.name)").textRole(.title)
                    // Which site is asking, since a web view has no address bar.
                    Text(host).textRole(.small).foregroundStyle(Palette.secondaryStyle).lineLimit(1)
                        .accessibilityIdentifier("sso.host")
                }
                Spacer()
                if checking { ProgressView().controlSize(.small) }
                // Not while a session is being checked: it would sign in behind the closed sheet.
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(checking)
            }
            .padding(12)
            Divider()
            SSOWebView(url: provider.loginURL, server: provider.server, host: $host, token: { token in await take(token) }) {
                // Open WebUI's own page says the account waits for approval: say it on the sign-in page.
                failed(AppModel.pendingMessage)
                dismiss()
            }
        }
        #if os(macOS)
        .frame(width: 520, height: 680)
        #endif
    }

    /// Whether `token` is the server's session: signs in with it and closes, or leaves the pages to go on.
    private func take(_ token: String) async -> Bool {
        checking = true
        defer { checking = false }
        do {
            try await app.signIn(token: token)
            dismiss()
            return true
        } catch let error as APIError where error.status == 401 {
            // Not this server's session: the pages go on.
            return false
        } catch {
            // The account may not come in (waiting for approval), or the server couldn't be asked: say so
            // on the sign-in page, where signing in can be tried again.
            failed((error as? APIError)?.message ?? error.localizedDescription)
            dismiss()
            return true
        }
    }
}

/// Which cookie values to try as the session: Open WebUI's `token` cookie, once each.
struct SSOCookieWatch {
    private var tried: Set<String> = []

    /// The session token among `cookies` that hasn't been tried yet. Open WebUI's token is a JWT; a
    /// provider's own cookie that happens to be named `token` and isn't one is left alone.
    /// Only the server's own cookie: a provider's `token` is its own secret and is never sent to the server.
    mutating func candidate(in cookies: [(name: String, value: String, domain: String)], host: String) -> String? {
        for cookie in cookies where cookie.name == "token" && cookie.value.split(separator: ".").count == 3
            && Self.domain(cookie.domain, covers: host) {
            if tried.insert(cookie.value).inserted { return cookie.value }
        }
        return nil
    }

    static func domain(_ domain: String, covers host: String) -> Bool {
        let domain = domain.lowercased().drop { $0 == "." }, host = host.lowercased()
        return !domain.isEmpty && (host == domain || host.hasSuffix("." + domain))
    }
}

/// Which of Open WebUI's pages a single sign-on ended on (utils/oauth.py: /auth?mfa=1, /auth?pending=1).
enum SSOPage {
    /// The authenticator step: the session cookie can arrive while this page still shows the one-time
    /// recovery codes, so the session is taken once the page moves on.
    case authenticator
    /// The account waits for an admin's approval; no session comes.
    case pending
    case other

    init(_ url: URL?, server: URL) {
        guard let url, url.host() == server.host(),
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { self = .other; return }
        if query.contains(where: { $0.name == "mfa" }) { self = .authenticator }
        else if query.contains(where: { $0.name == "pending" }) { self = .pending }
        else { self = .other }
    }
}

private struct SSOWebView {
    var url: URL
    var server: URL
    @Binding var host: String
    var token: (String) async -> Bool
    var pending: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private func make(_ context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()   // the provider's and server's cookies go with the sheet
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        config.websiteDataStore.httpCookieStore.add(context.coordinator)
        context.coordinator.view = view
        // Open WebUI's pages move on without a load (a single-page app), so the address itself is watched.
        context.coordinator.address = view.observe(\.url) { [weak coordinator = context.coordinator] _, _ in
            Task { @MainActor in coordinator?.moved() }
        }
        view.load(URLRequest(url: url))
        return view
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        var parent: SSOWebView
        weak var view: WKWebView?
        var address: NSKeyValueObservation?
        private var watch = SSOCookieWatch()
        private var checking = false
        private var again = false
        private var done = false

        init(_ parent: SSOWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            parent.host = webView.url?.host() ?? ""
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.host = webView.url?.host() ?? ""
            check(webView.configuration.websiteDataStore.httpCookieStore)
        }

        // A provider page that opens a window (a pop-up consent page) goes on in this one.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }

        func moved() {
            guard let view, !done else { return }
            parent.host = view.url?.host() ?? ""
            if case .pending = SSOPage(view.url, server: parent.server) { done = true; parent.pending(); return }
            check(view.configuration.websiteDataStore.httpCookieStore)
        }

        nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            Task { @MainActor in self.check(cookieStore) }
        }

        private func check(_ store: WKHTTPCookieStore) {
            guard !done else { return }
            // A cookie set while the last ones were being read or checked: look again after.
            guard !checking else { again = true; return }
            if case .authenticator = SSOPage(view?.url, server: parent.server) { return }
            checking = true
            again = false
            Task {
                let cookies = await store.allCookies().map { (name: $0.name, value: $0.value, domain: $0.domain) }
                let host = parent.server.host() ?? ""
                while !done, let token = watch.candidate(in: cookies, host: host) {
                    if await parent.token(token) { done = true }
                }
                checking = false
                if again, !done { check(store) }
            }
        }
    }
}

#if os(macOS)
extension SSOWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context) }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.parent = self }
}
#else
extension SSOWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context) }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.parent = self }
}
#endif

enum QRCode {
    /// `text` as a QR code, one point per module (draw it without interpolation).
    static func image(_ text: String) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return Image(decorative: cg, scale: 1)
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
