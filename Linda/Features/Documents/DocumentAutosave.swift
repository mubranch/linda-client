import Foundation

/// Saves the person's edits to a document a moment after they stop, as one version per burst of editing: each
/// change restarts a short wait, and when it runs out (or something needs the saved text now, like closing the
/// panel or exporting) the save runs once. A change made while a save runs is saved by the next one.
@MainActor @Observable final class DocumentAutosave {
    enum Status: Equatable {
        /// Nothing to save, and nothing saved yet.
        case idle
        /// A change is waiting for the editing to settle.
        case pending
        case saving
        case saved
        case failed(String)
    }

    private(set) var status: Status = .idle

    /// Saves what's there now; returns whether a version was made (false when nothing changed since the last).
    @ObservationIgnored var perform: (() async throws -> Bool)?
    /// While this says so (a text field is open), the wait's save holds off; `resume()` starts the wait again.
    @ObservationIgnored var isBusy: (() -> Bool)?

    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    /// Counts changes, so a save knows whether another came in while it ran.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?

    init(delay: Duration = .seconds(2), sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.delay = delay
        self.sleep = sleep
    }

    /// Whether there's a change not saved yet (waiting, or a save that failed).
    var hasUnsaved: Bool {
        switch status {
        case .pending, .failed: true
        default: false
        }
    }

    var error: String? {
        if case .failed(let message) = status { return message }
        return nil
    }

    /// Something changed: the save waits until the changes stop for a moment.
    func changed() {
        generation += 1
        if status != .saving { status = .pending }
        schedule()
    }

    /// Saves now what's waiting, and returns once it's saved (or failed); nothing happens when nothing waits.
    func flush() async {
        timer?.cancel()
        timer = nil
        await save()
    }

    /// The editor is free again (its field closed): what's waiting is saved after the usual wait.
    func resume() {
        if status == .pending { schedule() }
    }

    /// Tries a failed save again.
    func retry() {
        Task { await flush() }
    }

    /// Drops the wait without saving, for an editor that's going away with nothing worth keeping.
    func cancel() {
        timer?.cancel()
        timer = nil
    }

    private func schedule() {
        timer?.cancel()
        timer = Task { [weak self, delay, sleep] in
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            // A field is open: its text isn't kept yet, so the save waits for it to close.
            if self.isBusy?() == true { return }
            await self.save()
        }
    }

    private func save() async {
        // One save at a time: a second waits for the first, then saves whatever is still waiting.
        while let running { await running.value }
        guard hasUnsaved, perform != nil else { return }
        let task = Task { await self.run() }
        running = task
        await task.value
    }

    private func run() async {
        defer { running = nil }
        guard let perform else { return }
        let started = generation
        status = .saving
        do {
            let made = try await perform()
            if generation != started {
                // Changed while it saved: the rest goes in the next save.
                status = .pending
                schedule()
            } else {
                status = made ? .saved : .idle
            }
        } catch {
            if generation != started {
                status = .pending
                schedule()
            } else {
                status = .failed(error.localizedDescription)
            }
        }
    }
}
