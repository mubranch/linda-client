import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    /// What the server at the typed address offers on its sign-in page (LDAP, single sign-on); nil until it answers.
    @State private var config: ServerConfig?
    /// Whether the address in the field answered as an Open WebUI server; nil while it's being asked.
    @State private var reached: Bool?
    /// LDAP in place of email and password; the web app starts there when the server has LDAP on.
    @State private var ldap = false
    /// An API key in place of a name and password.
    @State private var usingKey = false
    @State private var key = ""
    /// The authenticator step the server asked for after the password.
    @State private var challenge: MFAChallenge?
    @State private var sso: SSOProvider?

    private var ldapOffered: Bool { config?.feature("enable_ldap") ?? false }
    private var formShown: Bool { config?.loginFormEnabled ?? true || ldapOffered }
    private var providers: [SSOProvider] {
        guard let url = app.serverURL else { return [] }
        return (config?.ssoProviders ?? []).map { SSOProvider(id: $0.id, name: $0.name, server: url) }
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 10) {
                Image("Logo").resizable().scaledToFit().frame(width: 56, height: 56)
                    .foregroundStyle(Palette.primaryStyle).accessibilityHidden(true)
                    .padding(.bottom, 6)
            }
            if let challenge {
                MFAStepView(challenge: challenge, account: email, issuer: config?.name ?? "Open WebUI") { self.challenge = nil }
                    .id(challenge)
            } else {
                signInForm
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Shown here once; left set, MainView would show it again as an alert after signing in.
        .onAppear {
            error = app.lastError; app.lastError = nil
            #if DEBUG
            if let kind = ProcessInfo.processInfo.environment["LINDA_SIGNIN"].flatMap(MFAChallenge.Kind.init) {
                challenge = MFAChallenge(kind: kind, token: "preview")
            }
            #endif
        }
        .task(id: app.serverURLString) { await loadConfig() }
        .sheet(item: $sso) { provider in
            SSOSignInSheet(provider: provider) { message in error = message }
        }
    }

    /// Whether the server takes API keys: it says so on newer versions, and older ones aren't ruled out.
    private var keysOffered: Bool {
        (config?.features?["enable_api_keys"]?.bool ?? config?.features?["enable_api_key"]?.bool) != false
    }

    private var canSubmit: Bool { !working && (usingKey ? !key.isEmpty : !email.isEmpty && !password.isEmpty) }

    private var signInForm: some View {
        @Bindable var app = app
        return VStack(spacing: 14) {
            VStack(spacing: 0) {
                row("Server") {
                    HStack(spacing: 8) {
                        TextField("Server", text: $app.serverURLString, prompt: Text("https://chat.example.com"))
                            .textContentType(.URL)
                            #if os(iOS)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                        serverStatus
                    }
                }
                if usingKey {
                    Divider().padding(.leading, 14)
                    row("API Key") {
                        SecureField("API Key", text: $key, prompt: Text("sk-…")).onSubmit(signIn)
                            .accessibilityIdentifier("signin.key")
                    }
                } else if formShown {
                    Divider().padding(.leading, 14)
                    row(ldap ? "Username" : "Email") {
                        TextField(ldap ? "Username" : "Email", text: $email, prompt: Text(ldap ? "Username" : "you@example.com"))
                            .textContentType(.username)
                            #if os(iOS)
                            .keyboardType(ldap ? .default : .emailAddress)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                    }
                    Divider().padding(.leading, 14)
                    row("Password") {
                        SecureField("Password", text: $password, prompt: Text("Required"))
                            .textContentType(.password)
                            .onSubmit(signIn)
                    }
                }
            }
            .textFieldStyle(.plain)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))

            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .textRole(.small).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if formShown || usingKey {
                Button(action: signIn) {
                    Group {
                        if working { ProgressView().controlSize(.small) } else { Text("Sign In") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .prominentButton()
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .accessibilityIdentifier("signin.submit")
            }

            if !otherWays.isEmpty {
                HStack(spacing: 10) {
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                    Text("or").textRole(.small).foregroundStyle(Palette.secondaryText)
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                }
                ForEach(otherWays) { way in
                    Button(action: way.action) { Label(way.title, systemImage: way.symbol).frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .accessibilityIdentifier(way.id)
                }
            }

            Text("Your session is kept in the Keychain.")
                .textRole(.small).foregroundStyle(Palette.secondaryText)
        }
        .frame(maxWidth: 380)
    }

    private struct Way: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let action: () -> Void
    }

    /// The ways in other than the one the form shows, and only those the server offers once it has answered.
    private var otherWays: [Way] {
        guard config != nil else { return [] }
        var ways = providers.map { provider in
            Way(id: "signin.sso." + provider.id, title: "Continue with \(provider.name)", symbol: "person.badge.key") { error = nil; sso = provider }
        }
        if usingKey, formShown {
            ways.append(Way(id: "signin.password", title: "Use a Password", symbol: "rectangle.and.pencil.and.ellipsis") { usingKey = false; error = nil })
        }
        if !usingKey {
            if ldapOffered, config?.loginFormEnabled ?? true {
                ways.append(Way(id: "signin.ldapToggle", title: ldap ? "Continue with Email" : "Continue with LDAP",
                                symbol: ldap ? "envelope" : "building.2") { ldap.toggle(); error = nil })
            }
            if keysOffered {
                ways.append(Way(id: "signin.apiKey", title: "Use an API Key", symbol: "key") { usingKey = true; error = nil })
            }
        }
        return ways
    }

    private func row<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 84, alignment: .leading).accessibilityHidden(true)
            field().frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
    }

    /// Beside the address: a check mark once an Open WebUI server answers there.
    @ViewBuilder private var serverStatus: some View {
        switch reached {
        case true?:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .help(config?.name.map { "Connected to \($0)" } ?? "Connected").accessibilityLabel("Server found")
        case false?:
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                .help("No Open WebUI server answers at this address").accessibilityLabel("No server at this address")
        case nil:
            if app.serverURL?.host() != nil { ProgressView().controlSize(.mini) }
        }
    }

    /// Reads the sign-in options of the server at the typed address, a moment after typing stops.
    private func loadConfig() async {
        reached = nil
        config = nil
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let url = app.serverURL, url.host() != nil else { return }
        let loaded = try? await APIClient(baseURL: url, token: nil).config()
        guard !Task.isCancelled else { return }
        config = loaded
        reached = loaded != nil
        ldap = loaded?.feature("enable_ldap") ?? false
    }

    private func signIn() {
        guard canSubmit else { return }
        working = true
        error = nil
        Task {
            do {
                if usingKey {
                    try await app.signIn(apiKey: key.trimmingCharacters(in: .whitespacesAndNewlines))
                    working = false
                    return
                }
                challenge = try await app.signIn(email: email, password: password, ldap: ldap)
                if challenge != nil { password = "" }
            } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}

/// The authenticator step of a sign-in: a code from the app (or a recovery code), setting an authenticator
/// up when the admin requires one and the account has none, or the operator's recovery token after a reset.
private struct MFAStepView: View {
    @Environment(AppModel.self) private var app
    @State var challenge: MFAChallenge
    var account: String
    var issuer: String
    var cancel: () -> Void

    @State private var code = ""
    @State private var recovery = false
    @State private var working = false
    @State private var error: String?
    /// The key to add to an authenticator app (enrolling).
    @State private var setupKey: String?
    /// A new enrollment's recovery codes, shown once before the session starts.
    @State private var saved: (codes: [String], session: SessionUser)?

    private var title: String {
        switch challenge.kind {
        case .enroll: "Set up an authenticator"
        case .recover: "Recover your authenticator"
        case .verify: "Two-step verification"
        }
    }

    private var hint: String {
        switch challenge.kind {
        case .enroll: "This server requires an authenticator app. Scan the code or enter the key in your app, then type the 6-digit code it shows."
        case .recover: "Enter the recovery token from your operator."
        case .verify: recovery ? "Enter one of your saved recovery codes." : "Enter the 6-digit code from your authenticator app."
        }
    }

    private var fieldLabel: String {
        challenge.kind == .recover ? "Operator recovery token" : recovery ? "Recovery code" : "Authentication code"
    }

    var body: some View {
        VStack(spacing: 14) {
            if let saved {
                Text("Save your recovery codes").textRole(.title)
                Text("Each code signs you in once if you lose your authenticator. They aren't shown again.")
                    .textRole(.small).foregroundStyle(Palette.secondaryStyle).multilineTextAlignment(.center)
                Text(saved.codes.joined(separator: "\n"))
                    .textRole(.code).textSelection(.enabled)
                    .accessibilityIdentifier("mfa.recoveryCodes")
                HStack {
                    Button("Copy") { Pasteboard.copy(saved.codes.joined(separator: "\n")) }
                    Button("Continue") { finish(saved.session) }
                        .prominentButton().keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            } else {
                Text(title).textRole(.title)
                Text(hint).textRole(.small).foregroundStyle(Palette.secondaryStyle).multilineTextAlignment(.center)
                if challenge.kind == .enroll {
                    if let setupKey {
                        if let image = QRCode.image(MFASetup.uri(key: setupKey, account: account, issuer: issuer)) {
                            image.interpolation(.none).resizable().frame(width: 150, height: 150)
                                .padding(8).background(.white, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                                .accessibilityLabel("Authenticator setup code")
                        }
                        HStack(spacing: 8) {
                            Text(setupKey).textRole(.code).textSelection(.enabled)
                                .accessibilityIdentifier("mfa.setupKey")
                            Button("Copy") { Pasteboard.copy(setupKey) }.controlSize(.small)
                        }
                    } else if error == nil {
                        ProgressView().controlSize(.small)
                    }
                }
                TextField(fieldLabel, text: $code)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(challenge.kind == .verify && !recovery ? .oneTimeCode : nil)
                    #if os(iOS)
                    .keyboardType(challenge.kind == .recover || recovery ? .default : .numberPad)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .frame(maxWidth: 260)
                    .onSubmit(submit)
                    .accessibilityIdentifier("mfa.code")
                if let error { Text(error).foregroundStyle(.red).textRole(.small).multilineTextAlignment(.center) }
                HStack {
                    Button("Cancel", action: cancel)
                    Button(action: submit) {
                        if working { ProgressView().controlSize(.small) } else { Text(challenge.kind == .recover ? "Continue" : "Verify") }
                    }
                    .prominentButton().keyboardShortcut(.defaultAction)
                    .disabled(working || code.trimmingCharacters(in: .whitespaces).isEmpty || (challenge.kind == .enroll && setupKey == nil))
                    .accessibilityIdentifier("mfa.submit")
                }
                .controlSize(.large)
                if challenge.kind == .verify {
                    Button(recovery ? "Use your authenticator app" : "Use a recovery code") { recovery.toggle(); code = ""; error = nil }
                        .buttonStyle(.borderless)
                }
            }
        }
        .frame(maxWidth: 440)
        .task(id: challenge) { await loadSetup() }
    }

    private func loadSetup() async {
        setupKey = nil
        guard challenge.kind == .enroll, let url = app.serverURL else { return }
        #if DEBUG
        if challenge.token == "preview" { setupKey = "JBSWY3DPEHPK3PXP"; return }
        #endif
        do { setupKey = try await APIClient(baseURL: url, token: nil).mfaSetup(challenge) } catch { self.error = error.localizedDescription }
    }

    private func submit() {
        let typed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !working else { return }
        working = true
        error = nil
        Task {
            do {
                let answer = try await app.answer(challenge, code: typed, recovery: recovery)
                code = ""
                if let session = answer.session { saved = (answer.recoveryCodes, session) }
                else if let next = answer.next { challenge = next; recovery = false }
            } catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func finish(_ session: SessionUser) {
        Task {
            do { try await app.finishSignIn(.session(session)) } catch { self.error = error.localizedDescription; saved = nil }
        }
    }
}

/// What an authenticator app is set up with.
enum MFASetup {
    /// The otpauth address for `key`, as Open WebUI's own QR code holds it (pyotp's provisioning URI).
    nonisolated static func uri(key: String, account: String, issuer: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func escaped(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        let label = account.isEmpty ? escaped(issuer) : escaped(issuer) + ":" + escaped(account)
        return "otpauth://totp/\(label)?secret=\(escaped(key))&issuer=\(escaped(issuer))"
    }
}
