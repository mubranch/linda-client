import Foundation
import Testing
@testable import Linda

/// Asking before a reply uses this Mac's screen (Settings › Computer Use): one card per reply, every call of
/// the reply answered the same way, and the chat's allowance.
@MainActor
@Suite(.serialized)
struct ScreenApprovalTests {
    private func chat() -> ChatController { ChatController(app: AppModel()) }

    @Test func nothingRunsUntilThePersonAnswers() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        #expect(answers.isEmpty)
        #expect(chat.pendingQuestion?.toolName == CuaTool.screenPermission)
        chat.answer(.bool(true))
        #expect(answers == [true] && chat.pendingQuestion == nil)
    }

    @Test func allowOnceCoversTheReplyAndNotTheNext() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.answer(.bool(true))
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        #expect(answers == [true, true] && chat.pendingQuestion == nil)
        chat.askForScreen(messageId: "a2", forChat: true) { answers.append($0) }
        #expect(answers == [true, true] && chat.pendingQuestion != nil)
    }

    @Test func allowForThisChatCoversLaterReplies() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.allowForChat(CuaTool.screenPermission)
        chat.askForScreen(messageId: "a2", forChat: true) { answers.append($0) }
        #expect(answers == [true, true] && chat.pendingQuestion == nil)
    }

    /// Set to ask for every reply, the card has no "for this chat" and an earlier allowance of the chat doesn't count.
    @Test func everyReplyAsksAgainEvenInAnAllowedChat() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.allowForChat(CuaTool.screenPermission)
        chat.askForScreen(messageId: "a2", forChat: false) { answers.append($0) }
        #expect(answers == [true])
        #expect(chat.pendingQuestion != nil && chat.pendingQuestion?.toolName == nil)
    }

    @Test func denyAnswersTheRestOfTheReplyWithoutAskingAgain() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.answer(.bool(false))
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        #expect(answers == [false, false] && chat.pendingQuestion == nil)
    }

    @Test func callsThatArriveTogetherShareOneCard() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.answer(.bool(true))
        #expect(answers == [true, true] && chat.pendingQuestion == nil)
    }

    /// Stop takes the card away and the calls waiting on it are refused.
    @Test func aCancelledCardDenies() {
        let chat = chat()
        var answers: [Bool] = []
        chat.askForScreen(messageId: "a1", forChat: true) { answers.append($0) }
        chat.cancelQuestions { $0.messageId == "a1" }
        #expect(answers == [false] && chat.pendingQuestion == nil)
    }

    @Test func theChoiceIsOncePerChatUntilPicked() {
        let saved = UserDefaults.standard.string(forKey: ScreenApproval.key)
        defer { UserDefaults.standard.set(saved, forKey: ScreenApproval.key) }
        UserDefaults.standard.removeObject(forKey: ScreenApproval.key)
        #expect(ScreenApproval.saved == .oncePerChat)
        UserDefaults.standard.set("never", forKey: ScreenApproval.key)
        #expect(ScreenApproval.saved == .never)
    }
}
