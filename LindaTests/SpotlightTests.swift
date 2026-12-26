import Foundation
import Testing
@testable import Linda

/// What Linda puts in the system's Spotlight index, which replaced its own search: a chat's entry (its text on
/// the visible branch), which result opens what, and which chats are
/// read again.
@MainActor
struct SpotlightTests {
    private func record(_ messages: [String: Any], currentId: String, title: String = "Trip") -> ChatRecord {
        let chat = try! JSONValue.parse(try! JSONSerialization.data(withJSONObject: ["history": ["messages": messages, "currentId": currentId]]))
        return ChatRecord(id: "c1", title: title, chat: chat, pinned: nil, archived: false, runIds: nil)
    }

    private let summary = ChatSummary(id: "c1", title: "Trip", updatedAt: 1_700_000_500, createdAt: 1_700_000_000)

    @Test func chatTextIsTheVisibleBranchWithoutThinking() {
        let reply = "<details type=\"reasoning\" done=\"true\"><summary>Thought</summary>\nsecretplanning\n</details>\n"
            + "Here is the **plan** for Lisbon.\n\n<document id=\"plan\" kind=\"document\" title=\"Lisbon plan\">\n# Lisbon plan\n\nTake tram 28.\n</document>\n\nWant changes?"
        let entries = ChatSpotlight.entries(summary, record: record([
            "u1": ["id": "u1", "role": "user", "content": "Plan a weekend in Lisbon", "childrenIds": ["a1", "a1b"], "timestamp": 100],
            "a1": ["id": "a1", "parentId": "u1", "role": "assistant", "childrenIds": [], "timestamp": 110, "content": reply],
            "a1b": ["id": "a1b", "parentId": "u1", "role": "assistant", "childrenIds": [], "timestamp": 120, "content": "Porto instead."],
        ], currentId: "a1"))
        #expect(entries.map(\.identifier) == ["chat:c1"])
        let chat = entries[0]
        #expect(chat.title == "Trip" && chat.kind == "Chat")
        #expect(chat.text.contains("Plan a weekend in Lisbon") && chat.text.contains("plan** for Lisbon") && chat.text.contains("Want changes?"))
        // Not the other branch or the thinking. A document from when Linda had them is part of the reply's text.
        #expect(!chat.text.contains("Porto") && !chat.text.contains("secretplanning"))
        #expect(chat.text.contains("**Lisbon plan**") && chat.text.contains("tram 28") && !chat.text.contains("<document"))
        #expect(chat.summary.hasPrefix("Here is the plan for Lisbon."))
    }

    @Test func anEmptyChatStillHasItsTitle() {
        let entries = ChatSpotlight.entries(summary, record: record([:], currentId: "", title: ""))
        #expect(entries.count == 1)
        #expect(entries[0].title == "Trip" && entries[0].summary == "Chat in Linda" && entries[0].text.isEmpty)
    }

    @Test func aResultOpensWhatItStandsFor() {
        let targets: [ChatSpotlight.Target] = [.chat("c1"), .automation("a9")]
        for target in targets {
            #expect(ChatSpotlight.target(identifier: ChatSpotlight.identifier(target)) == target)
        }
        // A document's item from an older Linda opens nothing.
        #expect(ChatSpotlight.target(identifier: "artifact:c1/plan") == nil)
        #expect(ChatSpotlight.target(identifier: "file:x") == nil)
        // A chat's items share a domain under the chats' one, so they go out together.
        #expect(ChatSpotlight.chatDomain("c1") == "chats.c1")
    }

    @Test func onlyNewAndChangedChatsAreRead() {
        func chat(_ id: String, _ updated: Int, archived: Bool? = nil, active: Bool? = nil) -> ChatSummary {
            ChatSummary(id: id, title: id, updatedAt: updated, createdAt: 1, archived: archived, active: active)
        }
        let lists = [chat("same", 5), chat("changed", 9), chat("new", 3), chat("new", 3), chat("archived", 4, archived: true),
                     chat("replying", 7, active: true)]
        let stale = ChatSpotlight.stale(lists, indexed: ["same": 5, "changed": 8])
        #expect(stale.map(\.id) == ["changed", "new"])
    }
}
