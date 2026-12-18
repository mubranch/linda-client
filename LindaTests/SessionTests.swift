import Foundation
import Testing
@testable import Linda

/// Launch and expiry decisions for the saved session.
struct SessionTests {
    @Test func onlyA401AtLaunchEndsTheSession() {
        #expect(AppModel.launchFailure(status: 401) == (.signedOut, true))
        // A proxy in front of the server can answer 403: keep the token and retry later.
        #expect(AppModel.launchFailure(status: 403) == (.offline, false))
        #expect(AppModel.launchFailure(status: 500) == (.offline, false))
        // No status: no network, a timeout, a bad response.
        #expect(AppModel.launchFailure(status: nil) == (.offline, false))
    }

    @Test func a401EndsOnlyTheCurrentSession() {
        let current = APIClient(baseURL: URL(string: "https://a.example")!, token: "t")
        let old = APIClient(baseURL: URL(string: "https://a.example")!, token: "old")
        let id = ObjectIdentifier(current)
        #expect(AppModel.unauthorizedEndsSession(sender: id, current: id, phase: .signedIn))
        #expect(!AppModel.unauthorizedEndsSession(sender: ObjectIdentifier(old), current: id, phase: .signedIn))
        #expect(!AppModel.unauthorizedEndsSession(sender: nil, current: id, phase: .signedIn))
        #expect(!AppModel.unauthorizedEndsSession(sender: id, current: nil, phase: .signedIn))
        #expect(!AppModel.unauthorizedEndsSession(sender: id, current: id, phase: .signedOut))
        #expect(!AppModel.unauthorizedEndsSession(sender: id, current: id, phase: .offline))
    }

    @Test func rejectedSessionIsDeletedButANewerOneFromAnotherDeviceStays() {
        #expect(!AppModel.storedSessionIsNewer(rejected: "a", stored: "a"))
        #expect(!AppModel.storedSessionIsNewer(rejected: "a", stored: nil))
        #expect(AppModel.storedSessionIsNewer(rejected: "a", stored: "b"))
        #expect(AppModel.storedSessionIsNewer(rejected: nil, stored: "b"))
    }
}
