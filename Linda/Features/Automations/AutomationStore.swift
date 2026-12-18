import Foundation
import Observation

/// The person's automations, kept for the sidebar's Automations page: the list, each one's runs once
/// opened, and the actions on them (run now, pause or resume, delete).
@MainActor @Observable
final class AutomationStore {
    private(set) var items: [AutomationItem] = []
    private(set) var loaded = false
    private(set) var refreshing = false
    var error: String?
    /// The server turned automations off for this person (403): the sidebar leaves the row out.
    private(set) var unavailable = false
    /// Runs by automation, newest first, once its page has asked.
    private(set) var runs: [String: [AutomationRun]] = [:]
    /// Automations started with Run Now whose run hasn't ended yet.
    private(set) var running: Set<String> = []
    /// The automation Delete was chosen for, waiting for its confirmation.
    var pendingDelete: String?
    /// The editor sheet, for a new automation or one to change.
    var editing: AutomationEditing?

    /// Bumped by `reset` (sign-out), so a load from before it can't put the old account's automations back.
    @ObservationIgnored private var generation = 0

    func reset() {
        generation += 1
        items = []; loaded = false; error = nil; unavailable = false; runs = [:]; running = []; refreshing = false
    }

    func item(_ id: String) -> AutomationItem? { items.first { $0.id == id } }

    func refresh(api: APIClient?) async {
        guard let api, !refreshing else { return }
        let generation = generation
        refreshing = true
        defer { if generation == self.generation { refreshing = false } }
        do {
            var all: [AutomationItem] = []
            for page in 1...20 {
                let batch = try await api.automations(page: page)
                all += batch.filter { item in !all.contains { $0.id == item.id } }
                if batch.count < 30 { break }
            }
            guard generation == self.generation else { return }
            // A run seen from its own record (the run that just ended) can be newer than the list's latest run,
            // which the server may not have caught up on yet: keep the newer one.
            let known = Dictionary(items.compactMap { item in item.lastRun.map { (item.id, $0) } }, uniquingKeysWith: { a, _ in a })
            items = all.map { item in
                var item = item
                if let seen = known[item.id], item.lastRun.map({ $0.createdAt < seen.createdAt }) ?? true {
                    item.lastRun = seen
                    item.lastRunAt = seen.createdAt
                }
                return item
            }
            error = nil
            unavailable = false
        } catch let failure as APIError where failure.status == 403 {
            guard generation == self.generation else { return }
            items = []
            unavailable = true
        } catch {
            guard generation == self.generation else { return }
            self.error = error.localizedDescription
        }
        loaded = true
    }

    /// The automation as the detail returns it (with its next runs), and its runs.
    func load(_ id: String, api: APIClient?) async {
        guard let api else { return }
        let generation = generation
        do {
            let fresh = try await api.automation(id)
            guard generation == self.generation else { return }
            if let fresh { replace(fresh) }
            let loadedRuns = try await api.automationRuns(id)
            guard generation == self.generation else { return }
            runs[id] = loadedRuns
        } catch {
            guard generation == self.generation else { return }
            self.error = error.localizedDescription
        }
    }

    func replace(_ item: AutomationItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            // The list and the detail differ in what they carry: keep the next runs and the latest run.
            var merged = item
            if merged.nextRuns.isEmpty { merged.nextRuns = items[index].nextRuns }
            if merged.lastRun == nil { merged.lastRun = items[index].lastRun }
            items[index] = merged
        } else {
            items.insert(item, at: 0)
        }
    }

    /// Makes it; the server answers with it as saved.
    func create(_ form: AutomationForm, api: APIClient?) async throws -> AutomationItem? {
        guard let api else { return nil }
        let item = try await api.createAutomation(form)
        if let item { AutomationWatcher.shared.noteNew(item.id); replace(item); await load(item.id, api: api) }
        if item?.isActive == true { await AutomationWatcher.askPermission() }
        return item
    }

    func update(_ id: String, _ form: AutomationForm, api: APIClient?) async throws -> AutomationItem? {
        guard let api else { return nil }
        let item = try await api.updateAutomation(id, form)
        if let item { replace(item); await load(item.id, api: api) }
        return item
    }

    func toggle(_ id: String, api: APIClient?) async {
        guard let api else { return }
        do {
            if let item = try await api.toggleAutomation(id) {
                replace(item)
                if item.isActive { await AutomationWatcher.askPermission() }
            }
        } catch { self.error = error.localizedDescription }
    }

    func run(_ id: String, api: APIClient?) async {
        guard let api else { return }
        do {
            try await api.runAutomation(id)
            running.insert(id)
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ id: String, api: APIClient?) async {
        guard let api else { return }
        do {
            try await api.deleteAutomation(id)
            items.removeAll { $0.id == id }
            runs[id] = nil
        } catch { self.error = error.localizedDescription }
    }

    /// The socket's `automation:result`: a run ended. Its automation and runs are read again.
    func runEnded(_ id: String, api: APIClient?) async {
        running.remove(id)
        let before = item(id)?.lastRun?.id
        // The event can come before the server lists the run: read again for a few seconds until it does.
        for attempt in 0..<6 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(500 * attempt)) }
            await load(id, api: api)
            if let latest = runs[id]?.first?.id, latest != before { break }
        }
        if let latest = runs[id]?.first, let index = items.firstIndex(where: { $0.id == id }) {
            items[index].lastRun = latest
            items[index].lastRunAt = latest.createdAt
        }
    }
}
