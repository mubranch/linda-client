import Foundation
import Testing
@testable import Linda

/// Which socket events mark a sidebar chat as working, and which end it.
struct WorkingChatTests {
    @Test func activeEventsSayItOutright() {
        #expect(AppModel.activityChange(type: "chat:active", data: ["active": true]) == .started)
        #expect(AppModel.activityChange(type: "chat:active", data: ["active": false]) == .ended)
        #expect(AppModel.activityChange(type: "chat:active", data: .null) == nil)
    }

    @Test func streamedContentAndToolProgressMeanWorking() {
        #expect(AppModel.activityChange(type: "chat:completion", data: ["content": "Hel"]) == .started)
        #expect(AppModel.activityChange(type: "chat:message:delta", data: ["content": "lo"]) == .started)
        #expect(AppModel.activityChange(type: "status", data: ["action": "web_search", "done": false]) == .started)
        // A finished step doesn't start anything on its own.
        #expect(AppModel.activityChange(type: "status", data: ["action": "web_search", "done": true]) == nil)
    }

    @Test func doneOrAnErrorEndsIt() {
        #expect(AppModel.activityChange(type: "chat:completion", data: ["done": true]) == .ended)
        #expect(AppModel.activityChange(type: "chat:completion", data: ["error": ["content": "Boom"]]) == .ended)
        #expect(AppModel.activityChange(type: "chat:message:error", data: .null) == .ended)
    }

    @Test func titlesAndFollowUpsChangeNothing() {
        #expect(AppModel.activityChange(type: "chat:title", data: "Trip plan") == nil)
        #expect(AppModel.activityChange(type: "chat:message:follow_ups", data: ["follow_ups": []]) == nil)
    }
}
