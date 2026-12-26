import Foundation
import Observation

/// The person's notifications, from Open WebUI's inbox: the number on the sidebar's bell and the page's list.
/// Everything is the server's: opening the page marks the inbox seen there, a click marks one read there, and
/// the server's `notifications:changed` event (sent to every window and device of the account) brings both back
/// in line when something changes anywhere, Open WebUI's own bell included.
@MainActor @Observable
final class InboxStore {
    /// Notifications not seen yet: the sidebar's badge.
    private(set) var count = 0
    private(set) var items: [InboxItem] = []
    /// The ones that were new when the page was last opened, or arrived while it showed: they carry a dot.
    private(set) var newIds: Set<String> = []
    private(set) var loaded = false
    private(set) var loading = false
    private(set) var nextCursor: String?
    var error: String?
    /// The server has notifications turned off (404): the sidebar leaves the row out.
    private(set) var unavailable = false
    /// The page is on screen: a change on the server reloads its list as well as the number.
    var showing = false
    /// Cleared a moment ago: left out at once, before the saved list of cleared ones has them.
    var hidden: Set<String> = []
    /// The last clear, for Undo: the cleared list as it was before it, and what it took off the page.
    var undo: (previous: ClearedNotifications, ids: Set<String>)?

    @ObservationIgnored private var generation = 0
    /// Each count asked for; only the newest one's answer is kept.
    @ObservationIgnored private var countRequest = 0
    /// Each list asked for; an answer to an older one is dropped.
    @ObservationIgnored private var listRequest = 0
    @ObservationIgnored private var acknowledgedAt: String?
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var pending: Task<Void, Never>?

    func reset() {
        generation += 1
        pending?.cancel(); pending = nil
        count = 0; items = []; newIds = []; loaded = false; loading = false; nextCursor = nil; error = nil
        unavailable = false; acknowledgedAt = nil; opened = false
        hidden = []; undo = nil
    }

    func isNew(_ item: InboxItem) -> Bool { newIds.contains(item.id) }

    /// The number on the bell, from the server.
    func refreshCount(api: APIClient?) async {
        guard let api else { return }
        let generation = generation
        countRequest += 1
        let request = countRequest
        do {
            let fresh = try await api.inboxCount()
            guard generation == self.generation, request == countRequest else { return }
            count = fresh
            unavailable = false
        } catch let failure as APIError where failure.status == 404 {
            guard generation == self.generation else { return }
            unavailable = true
            count = 0
        } catch {
            // Offline: the last known number stays.
        }
    }

    /// The page came on screen: the inbox is opened on the server, as a click on Open WebUI's bell. Everything
    /// in it counts as seen from now on, so the badge goes away here and there.
    func open(api: APIClient?) async {
        guard let api else { return }
        opened = false
        await load(api: api)
    }

    /// The first page again, for a change on the server while the page shows. Nothing is marked.
    func reload(api: APIClient?) async {
        guard let api, opened else { return }
        await load(api: api)
    }

    /// The next page, when the list's end comes into view.
    func loadMore(api: APIClient?) async {
        guard let api, opened, !loading, let cursor = nextCursor, error == nil else { return }
        await load(api: api, cursor: cursor)
    }

    private func load(api: APIClient, cursor: String? = nil) async {
        let generation = generation
        listRequest += 1
        let request = listRequest
        let opening = !opened
        loading = true
        defer { if generation == self.generation, request == listRequest { loading = false } }
        do {
            let page = opening ? try await api.openInbox() : try await api.inbox(cursor: cursor)
            guard generation == self.generation, request == listRequest else { return }
            acknowledgedAt = page.acknowledgedAt ?? acknowledgedAt
            // New: the server said so, or it hasn't been seen, or it was seen by this very opening, or it was
            // new a moment ago in this list.
            let fresh = page.items.filter { item in
                item.serverNew ?? (item.seenAt == nil || item.seenAt == acknowledgedAt || newIds.contains(item.id))
            }
            if cursor == nil {
                items = page.items
                newIds = Set(fresh.map(\.id))
            } else {
                let known = Set(items.map(\.id))
                items += page.items.filter { !known.contains($0.id) }
                newIds.formUnion(fresh.map(\.id))
            }
            nextCursor = page.nextCursor
            if opening {
                // This answer's number is newer than any count still on its way.
                countRequest += 1
                count = page.count ?? 0
            }
            opened = true
            loaded = true
            error = nil
            unavailable = false
        } catch let failure as APIError where failure.status == 404 {
            guard generation == self.generation, request == listRequest else { return }
            unavailable = true
            items = []; count = 0; loaded = true
        } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
        } catch {
            guard generation == self.generation, request == listRequest else { return }
            self.error = error.localizedDescription
            loaded = true
        }
    }

    /// A click on a notification: it is read on the server from now on. Answers it as the server has it now,
    /// for opening what it points to.
    @discardableResult
    func read(_ item: InboxItem, api: APIClient?) async -> InboxItem? {
        guard let api else { return nil }
        let generation = generation
        do {
            guard let fresh = try await api.readInboxItem(item.id), generation == self.generation else { return nil }
            if let index = items.firstIndex(where: { $0.id == fresh.id }) { items[index] = fresh }
            // One that hadn't been seen is seen now too.
            await refreshCount(api: api)
            return fresh
        } catch {
            guard generation == self.generation else { return nil }
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Whether the server's whole list is loaded: only then is a notification missing from it known to be gone.
    var complete: Bool { opened && nextCursor == nil && error == nil }

    /// Notifications in the list that haven't been read: Mark All as Read shows only while there are some.
    var unreadCount: Int { items.count { !$0.isRead } }
    private(set) var markingAll = false

    /// Every unread notification is marked read on the server, one after another: Open WebUI has no single
    /// request for it, only the one a click on a notification makes. Pages not shown yet are read through first
    /// (up to 200 notifications).
    func readAll(api: APIClient?) async {
        guard let api, opened, !markingAll else { return }
        let generation = generation
        markingAll = true
        defer { if generation == self.generation { markingAll = false } }
        for _ in 0..<9 where nextCursor != nil && error == nil && generation == self.generation { await loadMore(api: api) }
        for item in items where !item.isRead {
            guard generation == self.generation else { return }
            do {
                guard let fresh = try await api.readInboxItem(item.id), generation == self.generation else { continue }
                if let index = items.firstIndex(where: { $0.id == fresh.id }) { items[index] = fresh }
            } catch let failure as APIError where failure.status == 404 {
                // Gone meanwhile (its comment or automation was deleted): the next reload drops it.
            } catch {
                guard generation == self.generation else { return }
                self.error = error.localizedDescription
                break
            }
        }
        await refreshCount(api: api)
    }

    /// The server said the inbox changed (`notifications:changed`), the socket came back, or the app did: the
    /// number, and the list while it shows. A burst of events asks once.
    func changed(api: APIClient?, delay: Duration = .milliseconds(150)) {
        pending?.cancel()
        let generation = generation
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, generation == self.generation else { return }
            await self.refreshCount(api: api)
            if self.showing { await self.reload(api: api) }
        }
    }

    // MARK: Clearing

    /// The page's list: the server's, less the cleared ones.
    func shown(_ cleared: ClearedNotifications) -> [InboxItem] {
        items.filter { !hidden.contains($0.id) && !cleared.hides($0) }
    }

    /// Whether the next page is worth asking for when little shows (cleared ones can leave a page short or
    /// empty): not once the list has reached what Clear All covers, since everything older is cleared as well.
    func needsMore(_ cleared: ClearedNotifications) -> Bool {
        guard nextCursor != nil, error == nil, let last = items.last, shown(cleared).count < 12 else { return false }
        return !cleared.covers(last)
    }

    /// Clears notifications: they leave the page at once, are marked read on the server (all it can do, and
    /// the badge then agrees everywhere), and are kept as cleared in the person's Open WebUI settings, for
    /// every device with Linda. With `all`, the newest one's time is kept instead of each id, which covers
    /// the pages not loaded too; a notification that comes later shows as usual.
    func clear(_ cleared: [InboxItem], all: Bool, settings: UserSettings, api: APIClient?) async {
        guard let api, !cleared.isEmpty else { return }
        let generation = generation
        hidden.formUnion(cleared.map(\.id))
        // The settings as they are on the server now, so that what another device cleared meanwhile is kept.
        await settings.load(api: api)
        guard generation == self.generation else { return }
        let previous = ClearedNotifications(json: settings.ui[ClearedNotifications.key])
        var list = previous
        if all { list.clearAll(cleared) } else { cleared.forEach { list.clear($0) } }
        list.prune(known: items, complete: complete)
        settings.set(ClearedNotifications.key, list.json)
        undo = (previous, Set(cleared.map(\.id)))
        if all {
            await readAll(api: api)
        } else {
            for item in cleared where !item.isRead { await read(item, api: api) }
        }
    }

    /// Takes the last clear back: its notifications are on the page again. They stay read, since Open WebUI
    /// has no way to mark one unread.
    func undoClear(settings: UserSettings) {
        guard let undo else { return }
        self.undo = nil
        hidden.subtract(undo.ids)
        settings.set(ClearedNotifications.key, undo.previous.json)
    }
}
