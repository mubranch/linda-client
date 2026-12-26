#if os(macOS)
import SwiftUI
import AppKit

/// Settings › Computer Use: what the model controls a desktop with, Tether or Cua Driver, and whether the chosen
/// one is ready. Nothing here installs or changes either program; Cua Driver's server tool is added only by
/// its button.
struct DesktopSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var cuaInstalled = CuaInstall.executable != nil
    @State private var tetherRunning = false
    @State private var checking = false
    /// Cua Driver's version, as it says itself.
    @State private var version: String?
    /// CuaDriver's own permissions and whether its background service runs; nil until asked, or when it can't say.
    @State private var permissions: (accessibility: Bool, screenRecording: Bool, running: Bool)?
    @State private var permissionsAsked = false
    /// What the connection check found: the tools Cua Driver offers, or why it couldn't be reached.
    @State private var checked: Result<[String], CuaDriverLink.Failure>?
    @State private var installing = false
    @State private var installError: String?

    var body: some View {
        @Bindable var app = app
        SettingsPage {
            SettingsGroup("Computer Use") {
                SettingRow("Control desktops with", detail: "What the model uses to see and operate a Mac's screen. One or the other, for every chat sent from this Mac.") {
                    Picker("Control desktops with", selection: $app.desktopDriver) {
                        ForEach(DesktopDriver.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.desktop.driver")
                }
            }
            switch app.desktopDriver {
            case .tether: tether
            case .cua: cua
            }
        }
        .task(id: app.desktopDriver) {
            refresh()
            if app.tools.isEmpty { await app.reloadTools() }
            if app.desktopDriver == .cua { await check() }
        }
        // Back from System Settings or from installing Cua Driver: look again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
            if app.desktopDriver == .cua, !checking { Task { await check() } }
        }
    }

    private func refresh() {
        cuaInstalled = CuaInstall.executable != nil
        tetherRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == DesktopHost.tetherBundleId }
    }

    // MARK: Tether

    private var tether: some View {
        SettingsGroup("Tether") {
            SettingRow("Tether on this Mac", detail: tetherRunning
                       ? "Running. Pick this Mac as a chat's machine to let the model use its screen."
                       : "Not running. Open Tether to offer this Mac as a machine.") {
                status(tetherRunning ? "Running" : "Not running", good: tetherRunning)
            }
            SettingRow("How it works", detail: "The model controls the screen of the machine a chat works on, this Mac or another one that runs Tether. Another Mac's screen is shown live in the reply.") { EmptyView() }
            SettingRow("Asking first", detail: app.toolPermissionsEnabled
                       ? "Tether's actions run on the server and the machine, not through Linda, so the server holds them. Set a chat's Tool Permissions to Ask for approval (in the chat's settings) and every tool call waits for you, the screen's too."
                       : "Tether's actions run on the server and the machine, not through Linda, so only the server can hold them. Tool Permissions are off on this server. An admin turns them on in Settings › Interface; a chat set to Ask for approval then waits for you before every tool call, the screen's too.") { EmptyView() }
            SettingRow("Model", detail: "With Tether the chat's own model controls the screen. A model of its own for desktop control needs Cua Driver.") { EmptyView() }
        }
    }

    // MARK: Cua Driver

    /// The steps of setting Cua Driver up, in the order they are done; each says what is wrong and offers the fix.
    private var cua: some View {
        @Bindable var app = app
        return Group {
            SettingsGroup("Cua Driver") {
                SettingRow("Setup", detail: summary) {
                    Button(checking ? "Checking…" : "Check Again") { Task { await check() } }
                        .buttonStyle(SettingButtonStyle())
                        .disabled(checking)
                        .accessibilityIdentifier("settings.desktop.check")
                }
                SettingRow("1. Cua Driver on this Mac", detail: cuaInstalled
                           ? "Installed\(version.map { ", version \($0)" } ?? "")."
                           : "Not installed. Cua Driver is a free program from trycua that operates a Mac's apps. Install it, then come back here.") {
                    if cuaInstalled {
                        status("Installed", good: true)
                    } else {
                        Link("How to Install", destination: CuaInstall.docs).buttonStyle(SettingButtonStyle())
                    }
                }
                if cuaInstalled {
                    SettingRow("2. Accessibility", detail: permissionDetail(permissions?.accessibility, what: "click and type in apps")) {
                        permissionControl(permissions?.accessibility, pane: "Privacy_Accessibility")
                    }
                    SettingRow("3. Screen Recording", detail: permissionDetail(permissions?.screenRecording, what: "see the screen")) {
                        permissionControl(permissions?.screenRecording, pane: "Privacy_ScreenCapture")
                    }
                    SettingRow("4. Connection", detail: connectionDetail) {
                        if case .success = checked {
                            status("Connected", good: true)
                        } else if !checking, let url = CuaInstall.app {
                            Button("Open CuaDriver") { NSWorkspace.shared.open(url) }.buttonStyle(SettingButtonStyle())
                        }
                    }
                }
                SettingRow(cuaInstalled ? "5. Linda Computer Use tool" : "2. Linda Computer Use tool", detail: toolDetail) {
                    if app.cuaTool == nil || app.cuaToolOutdated {
                        Button(installing ? "Installing…" : app.cuaTool == nil ? "Install on Server" : "Update") { install() }
                            .buttonStyle(SettingButtonStyle())
                            .disabled(installing)
                            .accessibilityIdentifier("settings.desktop.install")
                    } else {
                        status("Installed", good: true)
                    }
                }
            }
            SettingsGroup("Model") {
                SettingRow("Model for desktop control", detail: modelDetail) {
                    Picker("Model for desktop control", selection: Binding(get: { app.desktopModelId }, set: { app.desktopModelId = $0 })) {
                        Text("Same as chat").tag("")
                        // A pick the server no longer lists stays visible rather than showing a blank picker.
                        if !app.desktopModelId.isEmpty, app.desktopModel == nil {
                            Text("\(app.desktopModelId) (not available)").tag(app.desktopModelId)
                        }
                        ForEach(app.models) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.desktop.model")
                }
                if !app.desktopModelId.isEmpty {
                    SettingRow("Let the chat's model plan and guide it", detail: app.desktopPlans
                               ? "The chat's model chooses the app and gives this model one small step at a time. After each step it reads what the window shows and decides the next step, another try, or to stop. Best for a small model."
                               : "The chat's model hands over the whole job at once and waits for the report. For a model that can hold a whole task.") {
                        Toggle("Let the chat's model plan and guide it", isOn: Binding(get: { app.desktopPlans }, set: { app.desktopPlans = $0 }))
                            .labelsHidden()
                            .accessibilityIdentifier("settings.desktop.plan")
                    }
                    SettingRow("How it works the screen", detail: worksDetail) {
                        Picker("How it works the screen", selection: Binding(get: { app.desktopModelMode }, set: { app.desktopModelMode = $0 })) {
                            ForEach(DesktopModelMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("settings.desktop.modelMode")
                    }
                }
            }
            SettingsGroup("Where it works") {
                SettingRow("Cua Driver works", detail: app.cuaForeground
                           ? "Always in the foreground. Choosing an app brings it to the front, so you can watch, and menu commands, key combinations and clicks go to that front window, which can move your pointer and take your keyboard while a reply works."
                           : "Always in the background. The app stays where it is and your pointer and keyboard stay yours. Menu commands and key combinations are tried there too. What macOS won't do for an app behind your windows is not done: the reply says that it needs Foreground, and nothing switches by itself.") {
                    Picker("Cua Driver works", selection: Binding(get: { app.cuaForeground }, set: { app.cuaForeground = $0 })) {
                        Text("In the background").tag(false)
                        Text("In the foreground").tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.desktop.foreground")
                }
            }
            SettingsGroup("Asking first") {
                SettingRow("Ask before using the screen", detail: askDetail) {
                    Picker("Ask before using the screen", selection: $app.screenApproval) {
                        ForEach(ScreenApproval.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.desktop.ask")
                }
            }
            SettingsGroup {
                SettingRow("How it works", detail: "The model operates this Mac, in chats sent from Linda here while Linda is open. It doesn't work in chats sent from the iPhone or the web app. A chat picks this Mac as its screen in its settings, under Runs On; a new chat has none.") { EmptyView() }
                SettingRow("With a Tether machine", detail: "A chat that works on a Tether machine still gets Tether's own desktop tool from the server. Linda tells the model to use Cua Driver instead, but can't take the other tool away.") { EmptyView() }
                SettingRow("Usage data", detail: "Cua Driver sends anonymous usage data to its makers unless you turn that off. Linda doesn't change it. To turn it off, run this in Terminal: cua-driver telemetry disable") {
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("cua-driver telemetry disable", forType: .string)
                    }
                    .buttonStyle(SettingButtonStyle())
                }
            }
        }
    }

    private var askDetail: String {
        guard app.screenApproval != .never, app.serverAsksForEveryTool else { return app.screenApproval.detail }
        return app.screenApproval.detail + " While a chat's Tool Permissions are set to Ask for approval, the server already asks before each action, so Linda doesn't ask again."
    }

    private var worksDetail: String {
        let works = app.desktopModelWorks
        let how = works == .uiTars
            ? "It gets a screenshot of the app's window before every action and answers with one click, key or text to type, as UI-TARS models do."
            : "It calls Cua Driver's tools itself, as most chat models do."
        guard app.desktopModelMode == .automatic else { return how }
        return (works == .uiTars ? "Linda took this model for a UI-TARS model by its name. " : "Linda found nothing in this model's name that says it works from screenshots. ") + how
    }

    private var modelDetail: String {
        if app.desktopModelId.isEmpty { return "Each chat's own model operates the Mac. Pick a model to have it do that for every chat: the chat's model hands it the job and goes on with its report." }
        guard let model = app.desktopModel else {
            return "This model is no longer on the server, so each chat's own model operates the Mac and says so in its reply. Pick another model."
        }
        var text = "\(model.name) operates the Mac for every chat. If it doesn't answer, the chat's model does the job and says so."
        if !model.vision, app.desktopModelWorks == .tools { text += " \(model.name) can't look at pictures, so it works from the list of an app's controls and gets no screenshots." }
        if !model.vision, app.desktopModelWorks == .uiTars { text += " The server says \(model.name) can't look at pictures, and working from screenshots needs that. Linda sends them anyway." }
        if app.cuaTool != nil, !app.desktopDelegates { text += " Update the Linda Computer Use tool below to use it." }
        if app.desktopModelWorks == .tools { text += " Linda can't tell which models can use tools: pick one that can." }
        return text
    }

    /// What is left to do, in one line.
    private var summary: String {
        if checking && checked == nil { return "Checking Cua Driver…" }
        var left: [String] = []
        if !cuaInstalled { left.append("install Cua Driver") }
        if permissions?.accessibility == false { left.append("allow Accessibility") }
        if permissions?.screenRecording == false { left.append("allow Screen Recording") }
        if cuaInstalled, case .failure = checked { left.append("get Cua Driver to answer") }
        if app.cuaTool == nil { left.append("install the Linda Computer Use tool") }
        else if app.cuaToolOutdated { left.append("update the Linda Computer Use tool") }
        if left.isEmpty { return "Ready. Ask in a chat on this Mac for something to be done in one of its apps." }
        return "Not ready yet. Still to do: " + left.joined(separator: ", ") + "."
    }

    private func permissionDetail(_ granted: Bool?, what: String) -> String {
        switch granted {
        case true?: "Allowed. CuaDriver can \(what)."
        case false?: "Not allowed. Open System Settings, switch CuaDriver on in the list, then come back here. Add CuaDriver with the + button if it isn't listed."
        case nil: permissionsAsked ? "Cua Driver couldn't say. Open CuaDriver once, then press Check Again." : "Not checked yet."
        }
    }

    @ViewBuilder
    private func permissionControl(_ granted: Bool?, pane: String) -> some View {
        if granted == true {
            status("Allowed", good: true)
        } else if granted == false, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            Button("Open System Settings") { NSWorkspace.shared.open(url) }.buttonStyle(SettingButtonStyle())
        }
    }

    private var connectionDetail: String {
        switch checked {
        case .success: "Linda reached Cua Driver and it offers the tools Linda uses."
        case .failure(let failure):
            permissions?.running == false
                ? "Cua Driver's background service isn't running. Open CuaDriver, then press Check Again."
                : failure.message + " Open CuaDriver, then press Check Again."
        case nil: checking ? "Checking…" : "Not checked yet."
        }
    }

    private var toolDetail: String {
        if let installError {
            return installError + " Adding a tool needs an account that may create tools on the server: ask its admin, or sign in as one."
        }
        if app.cuaTool == nil {
            return "Not on the server. It is a small tool that hands the model's desktop requests to Linda on this Mac, and chats can't use Cua Driver without it. Linda adds it only when you press Install."
        }
        return app.cuaToolOutdated ? "This Linda has a newer copy than the server. Update it so the model gets the current instructions."
            : "On the server, and sent with chats from this Mac."
    }

    private func status(_ text: String, good: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(good ? Color.green : Palette.secondaryText.opacity(0.5)).frame(width: 8, height: 8)
            Text(text).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
        }
    }

    /// Asks Cua Driver, read-only: its version, its own permissions, and whether it answers with the tools Linda uses.
    private func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        refresh()
        guard cuaInstalled else {
            version = nil; permissions = nil; checked = nil
            return
        }
        version = await CuaInstall.ask(["--version"]).flatMap(CuaWire.version)
        permissions = await CuaInstall.ask(["permissions", "status", "--json"]).flatMap(CuaWire.permissions)
        permissionsAsked = true
        checked = await CuaDriverLink.shared.check()
    }

    private func install() {
        installing = true
        installError = nil
        Task {
            installError = await app.installCuaTool()
            installing = false
        }
    }
}
#endif
