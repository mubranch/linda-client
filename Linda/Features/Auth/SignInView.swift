import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    /// What the server at the typed address offers on its sign-in page (LDAP, single sign-on); nil until it answers.
    @State private var config: ServerConfig?
    /// LDAP in place of email and password; the web app starts there when the server has LDAP on.
    @State private var ldap = false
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
            Image("Logo").resizable().scaledToFit().frame(width: 56, height: 56)
                .foregroundStyle(.primary).accessibilityHidden(true)
            Text("Welcome to Linda")
                .font(Theme.display(34))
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

    @ViewBuilder private var signInForm: some View {
        @Bindable var app = app
        Form {
            Section {
                TextField("Server", text: $app.serverURLString)
                    .textContentType(.URL)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                if formShown {
                    TextField(ldap ? "Username" : "Email", text: $email)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(ldap ? .default : .emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .onSubmit(signIn)
                }
            } footer: {
                Text(ldap ? "Uses your directory (LDAP) login. Your session is kept in the Keychain."
                          : "Uses your Open WebUI login. Your session is kept in the Keychain.")
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 440)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        #if os(iOS)
        .frame(height: formShown ? 260 : 150)
        #else
        .frame(height: formShown ? 190 : 110)
        #endif

        VStack(spacing: 10) {
            if formShown {
                Button(action: signIn) {
                    if working { ProgressView().controlSize(.small) } else { Text(ldap ? "Sign In with LDAP" : "Sign In").frame(maxWidth: 200) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(email.isEmpty || password.isEmpty || working)
                .accessibilityIdentifier("signin.submit")
            }
            ForEach(providers) { provider in
                Button { error = nil; sso = provider } label: { Text("Continue with \(provider.name)").frame(maxWidth: 200) }
                    .controlSize(.large)
                    .accessibilityIdentifier("signin.sso." + provider.id)
            }
            // Both ways in are on: switch between them, as the web app's link does.
            if ldapOffered, config?.loginFormEnabled ?? true {
                Button(ldap ? "Continue with Email" : "Continue with LDAP") { ldap.toggle(); error = nil }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("signin.ldapToggle")
            }
        }
    }

    /// Reads the sign-in options of the server at the typed address, a moment after typing stops.
    private func loadConfig() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let url = app.serverURL, url.host() != nil else { return }
        let loaded = try? await APIClient(baseURL: url, token: nil).config()
        guard !Task.isCancelled else { return }
        config = loaded
        ldap = loaded?.feature("enable_ldap") ?? false
    }

    private func signIn() {
        guard !email.isEmpty, !password.isEmpty else { return }
        working = true
        error = nil
        Task {
            do {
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
                Text("Save your recovery codes").font(.headline)
                Text("Each code signs you in once if you lose your authenticator. They aren't shown again.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text(saved.codes.joined(separator: "\n"))
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .accessibilityIdentifier("mfa.recoveryCodes")
                HStack {
                    Button("Copy") { Pasteboard.copy(saved.codes.joined(separator: "\n")) }
                    Button("Continue") { finish(saved.session) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            } else {
                Text(title).font(.headline)
                Text(hint).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if challenge.kind == .enroll {
                    if let setupKey {
                        if let image = QRCode.image(MFASetup.uri(key: setupKey, account: account, issuer: issuer)) {
                            image.interpolation(.none).resizable().frame(width: 150, height: 150)
                                .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel("Authenticator setup code")
                        }
                        HStack(spacing: 8) {
                            Text(setupKey).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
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
                if let error { Text(error).foregroundStyle(.red).font(.callout).multilineTextAlignment(.center) }
                HStack {
                    Button("Cancel", action: cancel)
                    Button(action: submit) {
                        if working { ProgressView().controlSize(.small) } else { Text(challenge.kind == .recover ? "Continue" : "Verify") }
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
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
