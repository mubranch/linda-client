import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Profile (name, bio, gender, birth date), password, API key and sign-out, as Open WebUI's Account tab has them.
struct AccountSettings: View {
    @Environment(AppModel.self) private var app
    @State private var profile: JSONValue?
    @State private var name = ""
    @State private var bio = ""
    @State private var gender = ""
    @State private var birthDate: Date?
    @State private var saveState: String?
    @State private var changingPassword = false
    @State private var keyHint: String?
    @State private var newKey: String?
    @State private var keyError: String?
    @State private var confirmDeleteKey = false

    var body: some View {
        SettingsPage {
            SettingsGroup("Profile") {
                SettingRow("Name") {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 220).labelsHidden()
                }
                SettingRow("Bio", detail: "Shown where your profile appears.") {
                    TextField("Bio", text: $bio, prompt: Text("Optional"), axis: .vertical)
                        .lineLimit(1...4).textFieldStyle(.roundedBorder).frame(width: 220).labelsHidden()
                }
                SettingRow("Gender") {
                    Picker("Gender", selection: $gender) {
                        Text("Not set").tag("")
                        Text("Female").tag("female")
                        Text("Male").tag("male")
                        if !["", "female", "male"].contains(gender) { Text(gender.capitalized).tag(gender) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Birth date") {
                    HStack(spacing: 8) {
                        if let birthDate {
                            DatePicker("Birth date", selection: Binding(get: { birthDate }, set: { self.birthDate = $0 }),
                                       in: ...Date.now, displayedComponents: .date)
                                .labelsHidden()
                            Button("Clear") { self.birthDate = nil }.buttonStyle(SettingButtonStyle())
                        } else {
                            Button("Add") { birthDate = Calendar.current.date(byAdding: .year, value: -30, to: .now) }
                                .buttonStyle(SettingButtonStyle())
                        }
                    }
                }
                SettingRow("Email") { value(app.user?.email) }
                SettingRow("Role") { value(app.user?.role.capitalized) }
                SettingRow("Save changes", detail: saveState) {
                    Button("Save") { Task { await save() } }
                        .buttonStyle(SettingButtonStyle())
                        .disabled(profile == nil || name.trimmingCharacters(in: .whitespaces).isEmpty || !changed)
                }
            }
            SettingsGroup("Password") {
                SettingRow("Change password", detail: "The password you sign in with on this server.") {
                    Button("Change…") { changingPassword = true }.buttonStyle(SettingButtonStyle())
                }
            }
            if app.allows("features.api_keys") {
            SettingsGroup("API key") {
                SettingRow("API key", detail: keyDetail) {
                    HStack(spacing: 6) {
                        if let newKey {
                            Button("Copy") { copy(newKey) }.buttonStyle(SettingButtonStyle())
                        }
                        Button(keyHint == nil && newKey == nil ? "Create" : "Replace") { Task { await createKey() } }
                            .buttonStyle(SettingButtonStyle())
                        if keyHint != nil || newKey != nil {
                            Button("Delete", role: .destructive) { confirmDeleteKey = true }.buttonStyle(SettingButtonStyle())
                        }
                    }
                }
            }
            }
            SettingsGroup {
                SettingRow("Log out", detail: app.sessionIsShared
                           ? "Sign out of this server on this device. Your other devices stay signed in."
                           : "Sign out of this server on this device.") {
                    Button("Log out", role: .destructive) { Task { await app.signOut() } }
                        .buttonStyle(SettingButtonStyle())
                }
                if app.sessionIsShared {
                    SettingRow("Log out everywhere", detail: "End this session on every device that shares it through iCloud Keychain.") {
                        Button("Log out everywhere", role: .destructive) { Task { await app.signOut(everywhere: true) } }
                            .buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
        .task { await load() }
        .sheet(isPresented: $changingPassword) { PasswordSheet() }
        .confirmationDialog("Delete your API key?", isPresented: $confirmDeleteKey) {
            Button("Delete API Key", role: .destructive) { Task { await deleteKey() } }
        } message: {
            Text("Anything using it stops working. You can create a new one at any time.")
        }
    }

    private var keyDetail: String {
        if let keyError { return keyError }
        if newKey != nil { return "Your new key. Copy it now: it won't be shown again." }
        if let keyHint { return "Signs in as you from scripts and other apps. Ends in \(keyHint.suffix(4))." }
        return "Lets scripts and other apps sign in as you."
    }

    private var changed: Bool {
        guard let profile else { return false }
        return name != (profile["name"]?.string ?? "") || bio != (profile["bio"]?.string ?? "")
            || gender != (profile["gender"]?.string ?? "") || birthString != profile["date_of_birth"]?.string
    }

    /// The day in the local time zone, as the DatePicker shows it (GMT would move it by a day).
    private static var dayFormat: Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
    }

    private var birthString: String? { birthDate.map { $0.formatted(Self.dayFormat) } }

    private func load() async {
        guard let api = app.api else { return }
        if let p = try? await api.profile() {
            profile = p
            name = p["name"]?.string ?? ""
            bio = p["bio"]?.string ?? ""
            gender = p["gender"]?.string ?? ""
            birthDate = p["date_of_birth"]?.string.flatMap { try? Date($0, strategy: Self.dayFormat) }
        }
        keyHint = try? await api.apiKeyHint()
    }

    private func save() async {
        guard let api = app.api, let profile else { return }
        saveState = "Saving…"
        let fields: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "profile_image_url": profile["profile_image_url"] ?? .string(""),
            "bio": bio.isEmpty ? .null : .string(bio),
            "gender": gender.isEmpty ? .null : .string(gender),
            "date_of_birth": birthString.map { .string($0) } ?? .null,
        ]
        do {
            try await api.updateProfile(.object(fields))
            await load()
            await app.reloadUser()
            saveState = "Saved."
        } catch {
            saveState = error.localizedDescription
        }
    }

    private func createKey() async {
        guard let api = app.api else { return }
        do {
            newKey = try await api.createAPIKey()
            keyHint = newKey
            keyError = nil
        } catch {
            keyError = error.localizedDescription
        }
    }

    private func deleteKey() async {
        guard let api = app.api else { return }
        do {
            try await api.deleteAPIKey()
            newKey = nil
            keyHint = nil
            keyError = nil
        } catch {
            keyError = error.localizedDescription
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// Current and new password, checked on the server.
private struct PasswordSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        SheetContainer("Change Password", width: .small, compact: true,
                       primary: SheetAction(title: "Change", isEnabled: !current.isEmpty && !new.isEmpty, isBusy: saving) {
                           Task { await save() }
                       },
                       error: error, id: "password") {
            SheetSection {
                SheetField("Current password") { SecureField("Current password", text: $current, prompt: Text("Required")) }
                SheetField("New password") { SecureField("New password", text: $new, prompt: Text("Required")) }
                SheetField("Confirm") { SecureField("Confirm new password", text: $confirm, prompt: Text("Repeat it")) }
            }
        }
    }

    private func save() async {
        guard new == confirm else { error = "The new passwords don't match."; return }
        guard let api = app.api else { return }
        saving = true
        defer { saving = false }
        do {
            try await api.updatePassword(current: current, new: new)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
