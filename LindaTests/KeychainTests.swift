import Foundation
import Testing
@testable import Linda

/// Keychain items Linda keeps, removed by prefix (1Password's looked-up secrets when the vault is disconnected).
@Suite(.serialized) struct KeychainTests {
    @Test func itemsWithAPrefixAreDeletedAndOthersKept() {
        let prefix = "linda-tests-\(UUID().uuidString):"
        let other = "linda-tests-other-\(UUID().uuidString)"
        // Also clears what an earlier, failed run left.
        defer { Keychain.deleteAll(prefix: "linda-tests-") }
        // Local items only: nothing from the tests reaches iCloud Keychain.
        #expect(Keychain.save("a", account: prefix + "op://V/A/password", sync: false))
        #expect(Keychain.save("b", account: prefix + "op://V/B/password", sync: false))
        #expect(Keychain.save("c", account: other, sync: false))
        Keychain.deleteAll(prefix: prefix)
        #expect(Keychain.load(account: prefix + "op://V/A/password") == nil)
        #expect(Keychain.load(account: prefix + "op://V/B/password") == nil)
        #expect(Keychain.load(account: other) == "c")
    }
}
