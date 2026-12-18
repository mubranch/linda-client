import Foundation
import Testing
@testable import Linda

/// Plugins hardening: `execute` always answers, valves forms can't trap or silently reset numbers,
/// and images only get the session token from the server itself.
@MainActor
struct PluginStabilityTests {
    /// A script whose promise never settles still gets an answer (an error) once the timeout passes.
    @Test func executeTimesOut() async {
        let runner = ScriptRunner()
        let value = await runner.run("await new Promise(() => {}); return 1", timeout: .milliseconds(300))
        #expect(value["error"]?.string?.contains("Timed out") == true, "\(value)")
        // The runner still works afterwards.
        #expect(await runner.run("return 2") == .number(2))
    }

    /// Scripts can't move the runner to another page for later calls.
    @Test func executeCantNavigate() async {
        let runner = ScriptRunner()
        _ = await runner.run("location.href = 'https://example.com/'; return null")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await runner.run("return location.protocol") == "about:")
    }

    @Test func rangeWithOnlyALowerBoundIsValid() {
        let spec: JSONValue = ["properties": [
            "a": ["type": "number", "minimum": 200, "input": ["type": "range"]],
            "b": ["type": "number", "minimum": 0, "maximum": 10, "input": ["type": "range", "step": 0]],
        ]]
        let fields = ValveField.fields(from: spec)
        guard case .range(let min, let max, let step) = fields.first(where: { $0.key == "a" })?.control else {
            Issue.record("a isn't a range"); return
        }
        #expect(min == 200 && max > min && step > 0)
        guard case .range(_, _, let step2) = fields.first(where: { $0.key == "b" })?.control else {
            Issue.record("b isn't a range"); return
        }
        #expect(step2 > 0)
    }

    @Test func unparsableNumberIsRejected() {
        let field = ValveField.fields(from: ["properties": ["n": ["type": "integer"]]]).first!
        #expect(!field.accepts(.string("12a")))
        #expect(field.accepts(.string("12")))
        #expect(field.accepts(.string("")))
        #expect(field.accepts(.number(3)))
        #expect(field.outgoing(.string(" 12 ")) == .number(12))
    }

    @Test func tokenOnlyGoesToTheSameOrigin() {
        let server = URL(string: "https://chat.example.com")!
        #expect(AuthorizedImage.sameOrigin(URL(string: "https://chat.example.com/api/v1/files/x")!, server))
        #expect(AuthorizedImage.sameOrigin(URL(string: "https://chat.example.com:443/a")!, server))
        #expect(!AuthorizedImage.sameOrigin(URL(string: "http://chat.example.com/a")!, server))
        #expect(!AuthorizedImage.sameOrigin(URL(string: "https://chat.example.com:8443/a")!, server))
        #expect(!AuthorizedImage.sameOrigin(URL(string: "https://evil.example.com/a")!, server))
    }
}
