import SwiftUI
import Testing
@testable import Linda

/// Return in the composer and the `/` list's keys, as the iPhone and iPad text field uses them.
@MainActor
struct ComposerReturnTests {
    @Test func returnSendsWhenNothingElseTakesIt() {
        #expect(ComposerReturn.action(hasMarkedText: false, listHasRows: false, sendWithReturn: true) == .send)
    }

    @Test func returnIsANewLineWhenSendWithReturnIsOff() {
        #expect(ComposerReturn.action(hasMarkedText: false, listHasRows: false, sendWithReturn: false) == .newline)
    }

    @Test func theListTakesReturnBeforeSend() {
        #expect(ComposerReturn.action(hasMarkedText: false, listHasRows: true, sendWithReturn: true) == .pick)
        #expect(ComposerReturn.action(hasMarkedText: false, listHasRows: true, sendWithReturn: false) == .pick)
    }

    @Test func markedTextKeepsReturnForTheInputMethod() {
        #expect(ComposerReturn.action(hasMarkedText: true, listHasRows: true, sendWithReturn: true) == .newline)
        #expect(ComposerReturn.action(hasMarkedText: true, listHasRows: false, sendWithReturn: true) == .newline)
    }

    @Test func keysPassThroughWhileTheListIsHidden() {
        let app = AppModel()
        let menu = SlashCommandMenu()
        var text = "hello"
        var mentions: [SkillMention] = []
        let textBinding = Binding(get: { text }, set: { text = $0 })
        let mentionsBinding = Binding(get: { mentions }, set: { mentions = $0 })
        for key in [SlashCommandMenu.Key.up, .down, .pick, .escape] {
            #expect(!menu.handle(key, text: textBinding, mentions: mentionsBinding, app: app))
        }
        #expect(text == "hello")
        #expect(menu.dismissed == nil)
    }

    @Test func escapeClosesTheListWhileItShowsOnlyAMessage() {
        // Prompts and skills haven't loaded: the list shows a line, not rows, so only Escape is its to take.
        let app = AppModel()
        let menu = SlashCommandMenu()
        var text = "/sum"
        var mentions: [SkillMention] = []
        let textBinding = Binding(get: { text }, set: { text = $0 })
        let mentionsBinding = Binding(get: { mentions }, set: { mentions = $0 })
        #expect(menu.listing(text, app: app) != .hidden)
        #expect(!menu.handle(.down, text: textBinding, mentions: mentionsBinding, app: app))
        #expect(!menu.handle(.pick, text: textBinding, mentions: mentionsBinding, app: app))
        #expect(menu.handle(.escape, text: textBinding, mentions: mentionsBinding, app: app))
        #expect(menu.dismissed == "/sum")
        #expect(menu.listing(text, app: app) == .hidden)
    }

    /// A message handed back to the composer (a first message the server didn't take) goes after what is
    /// being typed, as Open WebUI's draftPrompt puts it, rather than replacing it.
    @Test func aMessageHandedBackGoesAfterTheDraft() {
        let state = ComposerState()
        state.restore("Sent before", skills: [])
        #expect(state.text == "Sent before")
        state.text = "Typing now  "
        state.restore("Sent before", skills: [])
        #expect(state.text == "Typing now\n\nSent before")
    }
}

