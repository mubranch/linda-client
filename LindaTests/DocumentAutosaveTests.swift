import Foundation
import Testing
@testable import Linda

/// A sleep the test wakes by hand, so the autosave's wait runs out exactly when the test says.
@MainActor private final class ManualSleep {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var waiting: Int { waiters.count }

    func sleep() async { await withCheckedContinuation { waiters.append($0) } }

    /// Every wait so far runs out.
    func fire() {
        let all = waiters
        waiters = []
        all.forEach { $0.resume() }
    }
}

/// A save the test lets finish by hand.
@MainActor private final class Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { await withCheckedContinuation { waiters.append($0) } }
    func open() {
        let all = waiters
        waiters = []
        all.forEach { $0.resume() }
    }
}

/// Lets the tasks the autosave started run.
@MainActor private func settle() async {
    for _ in 0..<30 { await Task.yield() }
}

/// Edits in the panel save themselves: one version for each burst of changes, a moment after the last, and at
/// once when something needs the saved text.
@MainActor
struct DocumentAutosaveTests {
    private func autosave(_ clock: ManualSleep) -> DocumentAutosave {
        DocumentAutosave(delay: .seconds(2), sleep: { _ in await clock.sleep() })
    }

    @Test func aBurstOfChangesSavesOnceAfterTheWait() async {
        let clock = ManualSleep()
        let save = autosave(clock)
        var saves = 0
        save.perform = { saves += 1; return true }
        save.changed()
        save.changed()
        save.changed()
        await settle()
        #expect(saves == 0 && save.status == .pending && save.hasUnsaved)
        clock.fire()
        await settle()
        #expect(saves == 1 && save.status == .saved && !save.hasUnsaved)
    }

    @Test func flushSavesAtOnceAndTheWaitThenDoesNothing() async {
        let clock = ManualSleep()
        let save = autosave(clock)
        var saves = 0
        save.perform = { saves += 1; return true }
        save.changed()
        await save.flush()
        #expect(saves == 1 && save.status == .saved)
        clock.fire()
        await settle()
        #expect(saves == 1)
        // Nothing waiting: a flush makes no version.
        await save.flush()
        #expect(saves == 1)
    }

    @Test func aChangeThatEndsWhereItStartedMakesNoVersion() async {
        let clock = ManualSleep()
        let save = autosave(clock)
        save.perform = { false }
        save.changed()
        await save.flush()
        #expect(save.status == .idle && !save.hasUnsaved)
    }

    @Test func aChangeWhileSavingGoesInTheNextSave() async {
        let clock = ManualSleep()
        let gate = Gate()
        let save = autosave(clock)
        var saves = 0
        save.perform = {
            await gate.wait()
            saves += 1
            return true
        }
        save.changed()
        await settle()
        clock.fire()
        await settle()
        #expect(save.status == .saving)
        save.changed()
        #expect(save.status == .saving)
        gate.open()
        await settle()
        #expect(saves == 1 && save.status == .pending)
        clock.fire()
        await settle()
        gate.open()
        await settle()
        #expect(saves == 2 && save.status == .saved)
    }

    @Test func aFailedSaveSaysSoAndRetries() async {
        struct Offline: LocalizedError { var errorDescription: String? { "The server can't be reached." } }
        let clock = ManualSleep()
        let save = autosave(clock)
        var fail = true
        var saves = 0
        save.perform = {
            if fail { throw Offline() }
            saves += 1
            return true
        }
        save.changed()
        await save.flush()
        #expect(save.error == "The server can't be reached." && save.hasUnsaved)
        fail = false
        save.retry()
        await settle()
        #expect(saves == 1 && save.status == .saved && save.error == nil)
    }

    @Test func anOpenFieldHoldsTheWaitsSaveUntilItCloses() async {
        let clock = ManualSleep()
        let save = autosave(clock)
        var busy = true
        var saves = 0
        save.perform = { saves += 1; return true }
        save.isBusy = { busy }
        save.changed()
        await settle()
        clock.fire()
        await settle()
        #expect(saves == 0 && save.status == .pending)
        busy = false
        save.resume()
        await settle()
        #expect(clock.waiting == 1)
        clock.fire()
        await settle()
        #expect(saves == 1)
        // A flush doesn't wait for the field (the panel keeps its text first).
        busy = true
        save.changed()
        await save.flush()
        #expect(saves == 2)
    }

    // MARK: The panel's editing session

    private func version(_ id: String, _ content: String, title: String = "Wheels") -> DocumentVersion {
        DocumentVersion(id: id, number: 1, title: title, content: content, source: .model(.create), messageId: "r1",
                        streaming: false, failure: nil, date: nil)
    }

    private struct Saved: Equatable {
        var id: String
        var basedOn: String
        var title: String
        var content: String
    }

    /// An older Markdown deck isn't edited in the panel until it's been made an HTML deck (ChatController
    /// convertMarkdownDecks); an HTML deck is.
    @Test func onlyHTMLDecksAreEdited() {
        let markdown = DocumentLiveEdit(documentId: "d", kind: .slides, version: version("v1", "# Wheels\n\n---\n\n# Two"),
                                        currentTitle: { "Wheels" }, save: { _, _, _, _ in })
        #expect(markdown.html == nil && markdown.page == nil)
        let html = DocumentLiveEdit(documentId: "d", kind: .slides,
                                    version: version("v1", "<section class=\"slide\"><h1>Wheels</h1></section>\n"),
                                    currentTitle: { "Wheels" }, save: { _, _, _, _ in })
        #expect(html.html != nil)
    }

    @Test func flushKeepsAnOpenFieldsTextOnAPage() async throws {
        let clock = ManualSleep()
        var saved: [Saved] = []
        let live = DocumentLiveEdit(documentId: "d", kind: .document, version: version("v1", "# Plan\n\nText", title: "Plan"),
                                    autosave: autosave(clock), currentTitle: { "Plan" },
                                    save: { id, base, title, content in saved.append(Saved(id: id, basedOn: base, title: title, content: content)) })
        let page = try #require(live.page)
        page.begin(.block(1))
        page.draft = "More text"
        await live.flush()
        #expect(saved.map(\.content) == ["# Plan\n\nMore text"])
        #expect(!live.fieldOpen)
    }

    @Test func aFailedSaveLeavesTheEditToSaveAgain() async throws {
        struct Offline: Error {}
        let clock = ManualSleep()
        var fail = true
        var saved: [String] = []
        let live = DocumentLiveEdit(documentId: "d", kind: .document, version: version("v1", "Text"),
                                    autosave: autosave(clock), currentTitle: { "Wheels" },
                                    save: { id, _, _, _ in
                                        if fail { throw Offline() }
                                        saved.append(id)
                                    })
        let page = try #require(live.page)
        page.begin(.block(0))
        page.draft = "Changed"
        page.commit()
        await live.flush()
        #expect(live.autosave.error != nil && page.hasUnsavedChanges && !live.follows("x"))
        fail = false
        await live.flush()
        #expect(saved.count == 1 && live.follows(saved[0]) && !page.hasUnsavedChanges)
    }
}
