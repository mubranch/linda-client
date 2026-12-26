import Foundation
import Testing
@testable import Linda

/// The server panes with lists of their own: connections, users, groups and the database's imports.
struct ServerAdminTests {
    // MARK: Connections

    @Test func removingAConnectionMovesTheOthersOptionsUp() {
        let group: JSONValue = ["ENABLE_OPENAI_API": true,
                                "OPENAI_API_BASE_URLS": ["https://a.linda.test/v1", "https://b.linda.test/v1"],
                                "OPENAI_API_KEYS": ["key-a", "key-b"],
                                "OPENAI_API_CONFIGS": ["0": ["prefix_id": "a"], "1": ["prefix_id": "b"]]]
        let list = ServerConnections.connections(in: group, kind: .openAI)
        #expect(list.count == 2 && list[1]["key"]?.string == "key-b" && list[1]["config"]?["prefix_id"]?.string == "b")

        let left = ServerConnections.removing(0, from: group, kind: .openAI)
        #expect(left["OPENAI_API_BASE_URLS"] == ["https://b.linda.test/v1"])
        #expect(left["OPENAI_API_KEYS"] == ["key-b"])
        // The server keeps options by place in the list and never moves them itself.
        #expect(left["OPENAI_API_CONFIGS"]?["0"]?["prefix_id"]?.string == "b" && left["OPENAI_API_CONFIGS"]?["1"] == nil)
        #expect(left["ENABLE_OPENAI_API"]?.bool == true)
        #expect(ServerConnections.removing(5, from: group, kind: .openAI) == group)
    }

    @Test func anOllamaConnectionKeepsItsKeyInItsOptions() {
        let group: JSONValue = ["OLLAMA_BASE_URLS": ["http://ollama.linda.test:11434"], "OLLAMA_API_CONFIGS": ["0": ["key": "k", "tags": []]]]
        let list = ServerConnections.connections(in: group, kind: .ollama)
        #expect(list.first?["key"]?.string == "k")
        let fields = ServerConnections.fields(for: list, kind: .ollama)
        #expect(fields["OLLAMA_API_CONFIGS"]?["0"]?["key"]?.string == "k")
        #expect(fields["OLLAMA_BASE_URLS"] == ["http://ollama.linda.test:11434"])
    }

    // MARK: Users

    @Test func onlyWhatAnAdminChangedOfAnAccountIsSent() {
        let row: JSONValue = ["id": "u1", "name": "Ada", "email": "ada@linda.test", "role": "user", "profile_image_url": "/generated.png"]
        #expect(ServerUsers.updateBody(row: row, change: .init(role: "user", name: "Ada", email: " ADA@linda.test ")) == nil)
        #expect(ServerUsers.updateBody(row: row, change: .init(role: "admin")) == ["role": "admin"])
        // A generated picture is never sent back, or it would be stored as the account's own.
        #expect(ServerUsers.updateBody(row: row, change: .init(name: "Ada L."))?["profile_image_url"] == nil)
    }

    @Test func thePrimaryAdminAndYourOwnAccountAreProtected() {
        let first: JSONValue = ["id": "a", "role": "admin", "created_at": 1]
        let me: JSONValue = ["id": "me", "role": "admin", "created_at": 2]
        let other: JSONValue = ["id": "o", "role": "user", "created_at": 3]
        #expect(ServerUsers.primaryAdminID(oldest: [other, me, first]) == "a")
        #expect(ServerUsers.actions(for: first, me: "me", primaryAdmin: "a").isEmpty)
        #expect(ServerUsers.actions(for: me, me: "me", primaryAdmin: "a") == [.edit])
        #expect(ServerUsers.actions(for: other, me: "me", primaryAdmin: "a") == [.edit, .changeRole, .revokeSessions, .delete, .archive])
    }

    // MARK: Groups

    @Test func aGroupSaveNeverMovesTheGroupOrDropsItsSharing() {
        let group: JSONValue = ["id": "g", "name": "Team", "description": "", "permissions": ["chat": ["export": true]],
                                "parent_group_id": "p", "data": ["x": 1]]
        let same = ServerGroups.updateBody(group: group, name: "Team ", description: "", permissions: ["chat": ["export": true]])
        #expect(same == ["name": "Team", "description": ""])
        let changed = ServerGroups.updateBody(group: group, name: "Team", description: "", permissions: ["chat": ["export": false]])
        #expect(changed["permissions"] == ["chat": ["export": false]])
        #expect(changed["parent_group_id"] == nil && changed["data"] == nil)
    }

    // MARK: Permissions

    @Test func aPermissionAnObjectDoesNotStoreReadsAsOff() {
        let shape: JSONValue = ["chat": ["export": true, "share": true]]
        let sections = PermissionCatalog.sections(of: ["chat": ["export": true]], shape: shape)
        #expect(sections.flatMap(\.rows).map(\.path).contains(["chat", "share"]))
        #expect(PermissionCatalog.isOn(["chat": ["export": true]], ["chat", "export"]))
        #expect(!PermissionCatalog.isOn(["chat": ["export": true]], ["chat", "share"]))
    }

    // MARK: Database

    @Test func aConfigImportSendsTheFilesOwnBytes() throws {
        let file = Data(#"{"ui.big":12345678901234567890}"#.utf8)
        let body = try #require(ServerDatabase.importBody(file: file))
        #expect(String(decoding: body, as: UTF8.self) == #"{"config":{"ui.big":12345678901234567890}}"#)
        // An older nested config file isn't this server's export.
        #expect(ServerDatabase.importBody(file: Data(#"{"ui":{"x":1}}"#.utf8)) == nil)
        #expect(ServerDatabase.importBody(file: Data("[1]".utf8)) == nil)
        #expect(ServerDatabase.importBody(file: Data("{}".utf8)) == nil)
        #expect(ServerDatabase.importBody(file: Data("not json".utf8)) == nil)
    }

    @Test func everythingThatDeletesAsksFirst() {
        for action in ServerDatabase.Action.allCases where action.isDestructive {
            #expect(!action.question.isEmpty && !action.consequence.isEmpty)
        }
        #expect(ServerDatabase.Action.resetVectors.isDestructive && ServerDatabase.Action.deleteFiles.isDestructive)
    }
}
