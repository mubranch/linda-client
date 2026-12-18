import SwiftUI

/// Notify when a reply finishes while Linda is in the background (Open WebUI's Notifications tab).
struct NotificationSettings: View {
    @Environment(AppModel.self) private var app
    @State private var denied = false
    @State private var automationsOn = AutomationWatcher.enabled

    var body: some View {
        @Bindable var prefs = app.userSettings
        SettingsPage {
            SettingsGroup("Replies") {
                SettingRow("Notify when a reply is ready", tag: "Server",
                           detail: denied && prefs.notificationEnabled ? "Notifications are off for Linda. Turn them on in System Settings › Notifications."
                                          : "Only while Linda isn't in front. Click the notification to open the chat.") {
                    Toggle("Notify when a reply is ready", isOn: Binding(get: { prefs.notificationEnabled }, set: { on in
                        prefs.notificationEnabled = on
                        if on { Task { denied = !(await ReplyNotifier.shared.requestPermission()) } }
                    }))
                    .labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Sound", tag: "Server", detail: "Play a sound with the notification.") {
                    Toggle("Sound", isOn: $prefs.notificationSound).labelsHidden().toggleStyle(.switch)
                }
                .disabled(!prefs.notificationEnabled)
            }
            if !app.automations.unavailable {
                SettingsGroup("Automations") {
                    SettingRow("Notify when an automation runs",
                               detail: denied && automationsOn ? "Turned off in System Settings › Notifications."
                                   : "Finished or failed, with its first line, while Linda isn't in front; checked in the background too. Click it to open the chat.") {
                        Toggle("Notify when an automation runs", isOn: Binding(get: { automationsOn }, set: { on in
                            automationsOn = on
                            AutomationWatcher.enabled = on
                            AutomationWatcher.shared.scheduleBackgroundCheck()
                            if on { Task { denied = !(await AutomationWatcher.askPermission()) } }
                        }))
                        .labelsHidden().toggleStyle(.switch)
                        .uiTestID("settings.automationNotifications")
                    }
                }
            }
        }
        .task {
            let off = await ReplyNotifier.shared.authorizationDenied()
            denied = off
        }
    }
}
