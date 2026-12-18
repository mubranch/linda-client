import Foundation
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What happens when a reply finishes, from Settings: copy it (Auto-copy replies) and, while Linda
/// isn't in front, post a notification that opens the chat (Settings › Notifications).
final class ReplyNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReplyNotifier()
    /// Opens a chat by id when its notification is clicked.
    var openChat: ((String) -> Void)?

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks for permission; false when the person said no (then System Settings is the only way back).
    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func authorizationDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    func replyFinished(chatId: String?, title: String, text: String, settings: UserSettings) {
        let plain = SpeechPlayer.plainText(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return }
        if settings.responseAutoCopy {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
        }
        guard settings.notificationEnabled, !Self.isFrontmost else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = String(plain.prefix(240))
        if settings.notificationSound { content.sound = .default }
        if let chatId { content.userInfo = ["chatId": chatId] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// An automation's run, told about; clicking it opens the chat it answered in.
    func post(_ notice: AutomationAnnouncer.Notice, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        if sound { content.sound = .default }
        if let chatId = notice.chatId { content.userInfo = ["chatId": chatId] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private static var isFrontmost: Bool {
        #if os(macOS)
        NSApp.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["chatId"] as? String else { return }
        await MainActor.run {
            #if os(macOS)
            NSApp.activate()
            // The window may have been closed (Linda stays in the menu bar): bring it back to show the chat.
            QuickAsk.shared.showMain()
            #endif
            openChat?(id)
        }
    }
}
