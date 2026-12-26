#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Linda

/// Pictures of the Notifications page and of the sidebar's row with its badge, from sample notifications answered
/// by the stub server, in light and dark. Off unless LINDA_NOTIFICATION_RENDERS is set; the PNGs are attachments.
extension StubServerTests {
    @MainActor
    private static func picture<Content: View>(_ size: CGSize, dark: Bool, app: AppModel, @ViewBuilder content: () -> Content) -> Data? {
        let look = Look().transient()
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var data: Data?
        let content = content()
        appearance.performAsCurrentDrawingAppearance {
            let view = content
                .frame(width: size.width, height: size.height)
                .environment(look)
                .environment(app)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            host.appearance = appearance
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = appearance
            window.backgroundColor = .windowBackgroundColor
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        return data
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_NOTIFICATION_RENDERS"] != nil))
    func notificationPictures() async throws {
        func stamp(minutesAgo: Double) -> String { String(format: "%.0f", (Date().timeIntervalSince1970 - minutesAgo * 60) * 1e9) }
        let rows = [
            InboxTests.row("1", "automation.run_failed", resource: ("automation", "a1"), object: ("automation_run", "r1"),
                           title: "Friday wrap-up", created: stamp(minutesAgo: 4), seen: "9", isNew: true),
            InboxTests.row("2", "chat.mentioned", resource: ("chat", "c1"), object: ("chat_message", "c1-m1"), title: "Lisbon Weekend Plan",
                           preview: "@Mustafa the itinerary is ready: two days in Alfama and a day trip to Sintra.",
                           data: #"{"model_name":"NemoChonk","message_id":"m1"}"#, created: stamp(minutesAgo: 52), seen: "9", isNew: true),
            InboxTests.row("3", "comment.replied", resource: ("chat", "c2"), object: ("comment", "k1"), actor: "Julie", title: "Markdown Pour-Over Guide",
                           preview: "Agreed, 94 degrees is better for a light roast.", created: stamp(minutesAgo: 60 * 5), seen: "8", read: "8", isNew: false),
            InboxTests.row("4", "system.announcement", data: #"{"message":"The server restarts tonight at 11 PM for an update. Chats that are still answering then will stop."}"#,
                           created: stamp(minutesAgo: 60 * 26), seen: "8", read: "8", isNew: false),
            InboxTests.row("5", "calendar.alert_triggered", resource: ("calendar", "cal"), object: ("calendar_event", "e1"), title: "Dentist",
                           data: #"{"start_at":1}"#, created: stamp(minutesAgo: 60 * 24 * 3), seen: "8", read: "8", isNew: false),
        ]
        let app = AppModel()
        StubServer.routes = ["POST /api/v1/notifications/inbox/open":
                                (200, "{\"items\":[\(rows.joined(separator: ","))],\"next_cursor\":null,\"count\":0,\"acknowledged_at\":\"9\"}")]
        URLProtocol.registerClass(StubServer.self)
        await app.inbox.open(api: APIClient(baseURL: URL(string: "https://stub.linda.test")!, token: "t"))
        URLProtocol.unregisterClass(StubServer.self)
        #expect(app.inbox.items.count == 5)

        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            let page = Self.picture(CGSize(width: 860, height: 520), dark: dark, app: app) { NotificationsView() }
            Attachment.record(try #require(page), named: "notifications-page-\(mode).png")
            for (name, selected) in [("badge", SidebarItem?.none)] {
                let sidebar = Self.picture(CGSize(width: 280, height: 150), dark: dark, app: app) {
                    List(selection: .constant(selected)) {
                        Section {
                            SidebarDestinationRow(item: .automations)
                            SidebarDestinationRow(item: .notifications, badge: 3)
                        }
                    }
                    .listStyle(.sidebar)
                    .font(Look().transient().sidebarFont)
                    .tint(Look.neutralTint)
                }
                Attachment.record(try #require(sidebar), named: "notifications-sidebar-\(name)-\(mode).png")
            }
        }
    }
}
#endif
