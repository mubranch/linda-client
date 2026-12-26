#if os(macOS)
import XCTest

/// XCUITest route for the Mac app. Needs Automation Mode, which this Mac asks a person to authorize
/// (`automationmodetool`); until then `Tools/ui_tests.py` drives the app through its Debug automation hook.
/// Run: xcodebuild test -scheme LindaUITests -destination 'platform=macOS' -derivedDataPath build/dd
final class SmokeUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testNewChatSendAndReply() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "no main window")

        let newChat = app.descendants(matching: .any)["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 30), "no New Chat in the sidebar (signed in?)")
        newChat.click()

        let field = app.descendants(matching: .any)["chat.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no chat bar")
        field.click()
        field.typeText("UITest. Reply with one short line.")
        field.typeKey(.return, modifierFlags: [])

        let reply = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'message.assistant.'")).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 120), "no reply appeared")
        let copy = app.descendants(matching: .any)["reply.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 120), "the reply never finished (no Copy under it)")
    }
}
#endif
