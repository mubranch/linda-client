import SwiftUI

/// The sidebar's Notifications page: Open WebUI's inbox (its bell), newest first. Showing the page opens the
/// inbox on the server, as a click on the bell does there, so the badge clears in both; a click on a notification
/// marks it read there and opens what it is about. The list follows the server while it shows.
///
/// Open WebUI 0.14.1's server can mark a notification read and nothing else (no unread again, no dismiss or
/// delete). A click opens a notification and marks it read; Clear, in its right-click menu (a swipe or a long
/// press on the iPhone), marks it read and takes it off the list in Linda on every device
/// (`ClearedNotifications`); Clear All is in the toolbar, and Undo Clear after a clear. There is no separate
/// Mark as Read: he found it the same as Clear.
struct NotificationsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.openURL) private var openURL
    /// The notification being opened: its answer from the server is awaited once, not once per click.
    @State private var opening: String?

    private var store: InboxStore { app.inbox }
    private var shown: [InboxItem] { app.shownNotifications }

    var body: some View {
        Group {
            if !store.loaded {
                ScrollView { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40) }
            } else if store.unavailable {
                ScrollView { empty("Notifications are turned off", "Your Open WebUI server has notifications switched off.") }
            } else if shown.isEmpty, store.error == nil {
                ScrollView { empty("No notifications", "Mentions, replies, failed automations and announcements show up here.") }
            } else {
                list
            }
        }
        .refreshable { await store.reload(api: app.api) }
        .background(Palette.canvas)
        .pageTitle("Notifications")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            // Only while something is unread: a toolbar button is never greyed out.
            if store.undo != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { app.undoClearNotifications() } label: {
                        Label("Undo Clear", systemImage: "arrow.uturn.backward")
                    }
                    .help("Bring back the notifications just cleared")
                    .uiTestID("notifications.undoClear")
                }
            }
            if !shown.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await app.clearAllNotifications() } } label: {
                        Label("Clear All", systemImage: "xmark.circle")
                    }
                    .help("Clear all notifications")
                    .uiTestID("notifications.clearAll")
                }
            }
        }
        .task {
            store.showing = true
            if let api = app.api { Task { await app.userSettings.load(api: api) } }
            await store.open(api: app.api)
        }
        // Cleared ones can leave a page short or empty: the next one is asked for until enough shows.
        .task(id: "\(store.items.count) \(shown.count)") {
            if app.notificationsNeedMore { await store.loadMore(api: app.api) }
        }
        .onDisappear { store.showing = false; store.undo = nil }
    }

    @ViewBuilder private var errorLine: some View {
        if let error = store.error {
            HStack(spacing: 10) {
                Text(error).font(look.captionFont).foregroundStyle(Color.red)
                Button("Retry") { Task { await store.open(api: app.api) } }
                    .uiTestID("notifications.retry")
            }
        }
    }

    @ViewBuilder private func menu(_ item: InboxItem) -> some View {
        if item.target != nil { Button("Open", systemImage: "arrow.up.forward") { open(item) } }
        Button("Clear", systemImage: "xmark") { clear(item) }
    }

    #if os(macOS)
    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                errorLine
                LazyVStack(spacing: 8) {
                    ForEach(shown) { item in
                        Button { open(item) } label: { NotificationRow(item: item) }
                            .buttonStyle(CardButtonStyle())
                            .iconContextMenu { menu(item) }
                            .uiTestID("notifications.row.\(item.id)")
                            // The last row coming into view asks for the next page.
                            .onAppear { if item.id == shown.last?.id { Task { await store.loadMore(api: app.api) } } }
                    }
                    if store.loading, store.nextCursor != nil { ProgressView().controlSize(.small).padding(.vertical, 8) }
                }
            }
            .frame(maxWidth: PageMetrics.maxWidth, alignment: .leading)
            .padding(.horizontal, PageMetrics.horizontalInset)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }
    #else
    /// The iPhone's own list, for its swipe: Clear from the trailing edge.
    private var list: some View {
        List {
            if store.error != nil { errorLine.listRowBackground(Color.clear) }
            ForEach(shown) { item in
                Button { open(item) } label: { NotificationRow(item: item) }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button { clear(item) } label: { Label("Clear", systemImage: "xmark") }
                    }
                    .iconContextMenu { menu(item) }
                    .listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2))
                    .listRowBackground(Palette.canvas)
                    .uiTestID("notifications.row.\(item.id)")
                    .onAppear { if item.id == shown.last?.id { Task { await store.loadMore(api: app.api) } } }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
    #endif

    private func open(_ item: InboxItem) {
        guard opening == nil else { return }
        opening = item.id
        Task {
            defer { opening = nil }
            if let url = await app.openNotification(item) { openURL(url) }
        }
    }

    private func clear(_ item: InboxItem) {
        Task { await app.clearNotification(item) }
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "bell").font(.system(size: 28, weight: .light)).foregroundStyle(Palette.secondaryText)
            Text(title).font(look.uiFont).foregroundStyle(Palette.text)
            Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 24)
        .uiTestID("notifications.empty")
    }
}

/// One notification: what happened, what it is about, the start of its text, and how long ago. An unread one
/// has a dot before it and its first line in bold, as unread mail; a read one is plain and gray.
struct NotificationRow: View {
    @Environment(Look.self) private var look
    let item: InboxItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(look.accent).frame(width: 8, height: 8)
                .opacity(item.isRead ? 0 : 1)
                .frame(height: 20)
                .accessibilityHidden(true)
            Image(systemName: item.symbol)
                .foregroundStyle(Palette.secondaryText)
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.headline).font(look.uiFont).fontWeight(item.isRead ? .regular : .semibold)
                        .foregroundStyle(item.isRead ? Palette.secondaryText : Palette.text)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(item.createdAt.relativeDescription.capitalizedFirst)
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1).fixedSize()
                }
                if !item.title.isEmpty {
                    Text(item.title).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                if !item.preview.isEmpty {
                    // An announcement has nowhere to open, so all of it shows here.
                    Text(item.preview).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        .lineLimit(item.resourceType == nil ? nil : 2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(item.isRead ? "Read" : "Unread")
    }
}
