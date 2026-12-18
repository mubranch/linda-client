import Foundation
import Testing
@testable import Linda

/// Waiting for the socket never hangs: it returns at once when not connecting, and after the timeout
/// when the server can't be reached.
struct SocketTests {
    @Test func waitReturnsAtOnceBeforeConnect() async {
        let socket = SocketClient()
        let start = ContinuousClock.now
        await socket.waitUntilConnected(timeout: .milliseconds(200))
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(socket.sessionId == nil)
    }

    @Test func waitTimesOutWhenTheServerIsUnreachable() async {
        let socket = SocketClient()
        socket.connect(baseURL: URL(string: "http://127.0.0.1:9")!, token: "x")
        let start = ContinuousClock.now
        await socket.waitUntilConnected(timeout: .milliseconds(200))
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(socket.sessionId == nil)
        socket.disconnect()
    }

    @Test func waitReturnsOnDisconnect() async {
        let socket = SocketClient()
        socket.connect(baseURL: URL(string: "http://127.0.0.1:9")!, token: "x")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            socket.disconnect()
        }
        let start = ContinuousClock.now
        await socket.waitUntilConnected(timeout: .seconds(30))
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
