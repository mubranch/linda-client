import Foundation
import Testing
@testable import Linda

/// Messages Open WebUI writes into a chat itself are stored with role `user`; they show as rows of
/// their own, never as the person's bubble.
struct ServerMessageTests {
    private let processContent = """
    [BACKGROUND PROCESS COMPLETE - 20261217-054902-78068b]
    A command you started earlier has finished.
    Command: ls ~/.claude/skills | wc -l
    Status: done   Exit code: 0
    Log: /home/user/.local/state/open-terminal/logs/processes/20261217-054902-78068b.jsonl
    --- OUTPUT ---
    20

    [BACKGROUND PROCESS COMPLETE - 20261217-054903-aaaaaa]
    The connection to the machine was lost before this command finished. It may still be running; check it with get_process_status.
    Command: make test
    Status: unknown
    Log: /tmp/x.jsonl
    --- OUTPUT ---

    """

    private func message(_ content: String, meta: JSONValue?) -> ChatMessage {
        var json: [String: JSONValue] = ["id": "m", "parentId": "r", "role": "user", "content": .string(content)]
        if let meta { json["meta"] = meta }
        return ChatMessage(json: .object(json))!
    }

    @Test func kindsFollowOpenWebUIsMeta() {
        #expect(message(processContent, meta: ["internal": true, "type": "process", "process_id": "x"]).serverKind == .process)
        #expect(message("Stretch", meta: ["internal": true, "type": "timer"]).serverKind == .timer)
        #expect(message("<message from=\"c\" title=\"T\">\nHi\n</message>", meta: ["internal": true, "type": "message"]).serverKind == .chatNote)
        #expect(message("[ASYNC SUBAGENT COMPLETE - d]\nTitle: X", meta: ["internal": true, "type": "subagent"]).serverKind == .subAgent)
        // The person's own words, even when held while a reply ran.
        #expect(message("Hello", meta: ["status": "pending"]).serverKind == nil)
        #expect(message("Hello", meta: nil).serverKind == nil)
    }

    @Test func aProcessReportWithoutItsMetaIsStillOne() {
        #expect(message(processContent, meta: nil).serverKind == .process)
        #expect(message(processContent, meta: nil).isSubAgentReport == false)
        // Only a message stored as the person's: a reply quoting the header is still a reply.
        let reply = ChatMessage(id: "a", parentId: "m", role: "assistant", content: processContent)
        #expect(reply.serverKind == nil)
    }

    @Test func processReportsAreParsed() {
        let reports = ServerMessage.processReports(in: processContent)
        #expect(reports.count == 2)
        #expect(reports[0].command == "ls ~/.claude/skills | wc -l")
        #expect(reports[0].status == "done")
        #expect(reports[0].exitCode == "0")
        #expect(reports[0].output == "20")
        #expect(reports[0].label == "Command finished")
        #expect(!reports[0].failed)
        #expect(reports[1].label == "Command lost")
        #expect(reports[1].output.isEmpty)

        let failed = ServerMessage.processReports(in: "[BACKGROUND PROCESS COMPLETE - p]\nCommand: false\nStatus: done   Exit code: 1\n--- OUTPUT ---\n")
        #expect(failed.first?.label == "Command failed")
        #expect(failed.first?.failed == true)
    }

    @Test func chatNotesAreParsed() {
        let content = "<message from=\"c1\" title=\"Build &amp; test\">\nAll green\n</message>\n\n<message from=\"c2\" title=\"Docs\">\nLine one\nLine two\n</message>"
        let notes = ServerMessage.chatNotes(in: content)
        #expect(notes.map(\.title) == ["Build & test", "Docs"])
        #expect(notes.map(\.text) == ["All green", "Line one\nLine two"])
    }

    @Test @MainActor func aLoadedChatShowsTheProcessReportInItsPlace() {
        // As Open WebUI saves it: the report after the reply that started the command, answered by a new reply.
        let messages: [String: JSONValue] = [
            "u1": ["id": "u1", "parentId": .null, "childrenIds": ["r1"], "role": "user", "content": "Install skills", "timestamp": 100],
            "r1": ["id": "r1", "parentId": "u1", "childrenIds": ["p"], "role": "assistant", "content": "Started.", "timestamp": 101],
            "p": ["id": "p", "parentId": "r1", "childrenIds": ["r2"], "role": "user", "content": .string(processContent),
                  "meta": ["internal": true, "type": "process", "process_id": "20261217-054902-78068b"], "timestamp": 200],
            "r2": ["id": "r2", "parentId": "p", "childrenIds": [], "role": "assistant", "content": "All done.", "timestamp": 201],
        ]
        let app = AppModel()
        let chat = ChatController(app: app)
        chat.applyForTesting(ChatRecord(id: "c", title: "Chat", chat: ["history": ["messages": .object(messages), "currentId": "r2"]],
                                        pinned: nil, archived: false, runIds: nil))
        #expect(chat.path.map(\.id) == ["u1", "r1", "p", "r2"])
        #expect(chat.path.map(\.serverKind) == [nil, nil, .process, nil])
    }
}
