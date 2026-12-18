#if os(macOS)
import Foundation
import Testing
@testable import Linda

/// `Secrets.execute` runs `op`; these use /bin/sh instead so no 1Password tool is involved.
struct SecretsProcessTests {
    private let sh = URL(fileURLWithPath: "/bin/sh")

    @Test func readsBothPipesWithoutStallingOnALargeStderr() async throws {
        // Far more than a pipe buffer on stderr: reading stdout to the end first would deadlock.
        let result = try await Secrets.execute(sh, ["-c", "head -c 300000 /dev/zero | tr '\\0' x >&2; printf ok"], timeout: 10)
        #expect(result.status == 0)
        #expect(String(decoding: result.out, as: UTF8.self) == "ok")
        #expect(result.err.count == 300_000)
    }

    @Test func reportsANonZeroStatus() async throws {
        let result = try await Secrets.execute(sh, ["-c", "echo nope >&2; exit 3"], timeout: 10)
        #expect(result.status == 3)
        #expect(String(decoding: result.err, as: UTF8.self) == "nope\n")
    }

    @Test func terminatesARunPastTheTimeout() async {
        let started = Date.now
        await #expect(throws: APIError.self) {
            _ = try await Secrets.execute(sh, ["-c", "sleep 10"], timeout: 0.5)
        }
        #expect(Date.now.timeIntervalSince(started) < 5)
    }

    @Test func failsWhenTheProgramCantStart() async {
        await #expect(throws: (any Error).self) {
            _ = try await Secrets.execute(URL(fileURLWithPath: "/nonexistent/tool"), [], timeout: 5)
        }
    }
}
#endif
