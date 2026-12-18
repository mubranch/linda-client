import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var email = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 24) {
            Image("Logo").resizable().scaledToFit().frame(width: 56, height: 56)
                .foregroundStyle(.primary).accessibilityHidden(true)
            Text("Welcome to Linda")
                .font(Theme.display(34))
            Form {
                Section {
                    TextField("Server", text: $app.serverURLString)
                        .textContentType(.URL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .onSubmit(signIn)
                } footer: {
                    Text("Uses your Open WebUI login. Your session is kept in the Keychain.")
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
            .frame(height: 260)
            #else
            .frame(height: 190)
            #endif

            Button(action: signIn) {
                if working { ProgressView().controlSize(.small) } else { Text("Sign In").frame(maxWidth: 200) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(email.isEmpty || password.isEmpty || working)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Shown here once; left set, MainView would show it again as an alert after signing in.
        .onAppear { error = app.lastError; app.lastError = nil }
    }

    private func signIn() {
        guard !email.isEmpty, !password.isEmpty else { return }
        working = true
        error = nil
        Task {
            do { try await app.signIn(email: email, password: password) } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}
