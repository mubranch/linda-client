#if os(macOS)
import Foundation
import Testing
@testable import Linda

/// Settings › Quick Ask: its own model when the server lists it, else the default for new chats; and the
/// pane is on the Mac's settings list.
@MainActor struct QuickAskSettingsTests {
    @Test func quickAskAsksItsOwnModelWhileItIsListed() {
        let saved = UserDefaults.standard.object(forKey: QuickAsk.modelKey)
        defer { UserDefaults.standard.set(saved, forKey: QuickAsk.modelKey) }
        let app = AppModel()
        UserDefaults.standard.set("", forKey: QuickAsk.modelKey)
        #expect(QuickAsk.model(in: app) == app.selectedModelId)
        UserDefaults.standard.set("not-on-this-server", forKey: QuickAsk.modelKey)
        #expect(QuickAsk.model(in: app) == app.selectedModelId)
    }

    @Test func thePaneIsListedOnTheMac() {
        #expect(SettingsPane.groups(isAdmin: false).flatMap { $0 }.contains(.quickAsk))
    }
}
#endif
