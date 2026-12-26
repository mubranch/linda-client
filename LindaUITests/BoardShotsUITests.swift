#if os(iOS)
import XCTest

/// Pictures of the iPhone app's main screens, kept as the test's attachments; it changes nothing on the server.
/// It opens chats by title, so it needs a signed-in simulator with those chats; a screen it can't reach is skipped.
/// Run: xcodebuild test -scheme LindaUITests -destination 'platform=iOS Simulator,name=iPhone 17' \
///          -only-testing:LindaUITests/BoardShotsUITests
final class BoardShotsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Taps an element once it's there; says what was missing and goes on otherwise.
    @discardableResult private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> Bool {
        guard element.waitForExistence(timeout: timeout) else {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "missing-" + what.replacingOccurrences(of: " ", with: "-")
            tree.lifetime = .keepAlways
            add(tree)
            print("BOARD missing", what)
            return false
        }
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        return true
    }

    /// A fresh launch, on the chat list.
    private func home() {
        app = XCUIApplication()
        app.terminate()
        app.launch()
        let title = app.navigationBars["Linda"]
        if !title.waitForExistence(timeout: 12) { tap(app.navigationBars.buttons.firstMatch, "back to the list") }
        _ = title.waitForExistence(timeout: 10)
        _ = app.staticTexts["Folders"].waitForExistence(timeout: 20)
    }

    private func open(_ title: String) -> Bool {
        home()
        let row = app.staticTexts[title].firstMatch
        for _ in 0..<4 where !row.exists || !row.isHittable { app.swipeUp() }
        guard tap(row, "chat " + title) else { return false }
        _ = any("chat.field").waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 3)
        return true
    }

    private func toTop() { for _ in 0..<9 { app.swipeDown(velocity: .fast) } }
    private func toEnd() { for _ in 0..<9 { app.swipeUp(velocity: .fast) } }

    func testLists() {
        home()
        shot("p1")
        if tap(app.navigationBars.buttons["New Chat"], "New Chat") { Thread.sleep(forTimeInterval: 2); shot("p2") }
        home()
        if tap(app.buttons["Mustafa"].firstMatch, "account button") { shot("p4") }
        home()
        if tap(app.staticTexts["Travel"].firstMatch, "folder Travel") { Thread.sleep(forTimeInterval: 2.5); shot("p26") }
    }

    func testChat() {
        guard open("Markdown Pour-Over Guide") else { return }
        toTop(); shot("p5")
        if tap(any("chat.add"), "+ menu") { shot("p10") }
        guard open("Markdown Pour-Over Guide") else { return }
        toTop()
        if tap(any("model.picker"), "model picker") { shot("p11") }
        guard open("Markdown Pour-Over Guide") else { return }
        toTop()
        if tap(any("chat.machine"), "machine picker") { Thread.sleep(forTimeInterval: 2); shot("p12") }
        guard open("Markdown Pour-Over Guide") else { return }
        toTop()
        if tap(app.navigationBars.staticTexts["Markdown Pour-Over Guide"].firstMatch, "title menu") { shot("p13") }
        guard open("Markdown Pour-Over Guide") else { return }
        toEnd()
        app.swipeDown(velocity: .slow)
        shot("p6")
        let more = app.descendants(matching: .any).matching(identifier: "reply.more")
        if more.count > 0, tap(more.element(boundBy: more.count - 1), "reply more") { shot("p27") }
    }

    func testResearch() {
        guard open("Walking Health Benefits") else { return }
        toTop(); shot("p7")
        if tap(any("chain.summary"), "steps") { Thread.sleep(forTimeInterval: 1); shot("p8") }
        guard open("Walking Health Benefits") else { return }
        toEnd(); shot("p9")
    }

    func testAutomations() {
        home()
        guard tap(app.staticTexts["Automations"].firstMatch, "Automations") else { return }
        Thread.sleep(forTimeInterval: 3)
        shot("p20")
        guard tap(app.staticTexts["Weekly reading list"].firstMatch, "an automation") else { return }
        Thread.sleep(forTimeInterval: 1.5)
        shot("p21")
        if tap(app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit'")).firstMatch, "Edit") {
            Thread.sleep(forTimeInterval: 1)
            shot("p22")
        }
    }

    func testSettings() {
        home()
        guard tap(app.buttons["Mustafa"].firstMatch, "account button"), tap(app.buttons["Settings"].firstMatch, "Settings") else { return }
        Thread.sleep(forTimeInterval: 1.5)
        shot("p23")
        if tap(app.staticTexts["Appearance"].firstMatch, "Appearance") {
            shot("p24")
            tap(app.navigationBars.buttons.firstMatch, "back to Settings")
        }
        if tap(app.staticTexts["General"].firstMatch, "General") {
            shot("p25-top")
            app.swipeUp()
            shot("p25")
        }
    }
}
#endif
