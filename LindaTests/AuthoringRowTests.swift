import Foundation
import Testing
@testable import Linda

/// Model row updates carry the whole saved row, so servers that replace it on update keep the rest.
@MainActor
struct AuthoringRowTests {
    private let row: JSONValue = [
        "id": "gpt-x",
        "name": "GPT X",
        "base_model_id": nil,
        "is_active": false,
        "access_grants": [["principal_type": "group", "principal_id": "g1", "permission": "read"]],
        "meta": ["profile_image_url": "data:image/png;base64,AAAA", "description": "Fast", "builtinTools": ["tools": true]],
        "params": ["temperature": .number(0.5), "model_controls": ["x": true]],
    ]

    @Test func updateKeepsEverythingButTheChangedFields() {
        var meta = row["meta"]?.object ?? [:]
        meta["builtinTools"] = ["tools": false]
        let body = Authoring.updatedRow(row, meta: meta, commit: "c")
        #expect(body["id"]?.string == "gpt-x")
        #expect(body["name"]?.string == "GPT X")
        #expect(body["is_active"]?.bool == false)
        #expect(body["access_grants"]?[0]?["principal_id"]?.string == "g1")
        #expect(body["meta"]?["profile_image_url"] == nil)  // the server keeps it when left out
        #expect(body["meta"]?["description"]?.string == "Fast")
        #expect(body["meta"]?["builtinTools"]?["tools"]?.bool == false)
        #expect(body["params"]?["temperature"]?.double == 0.5)
        #expect(body["params"]?["model_controls"] == nil)
        #expect(body["base_model_id"]?.isNull == true)
        #expect(body["commit_message"]?.string == "c")
    }

    @Test func renameChangesOnlyTheName() {
        let body = Authoring.updatedRow(row, name: "Renamed", meta: row["meta"]?.object ?? [:], commit: "r")
        #expect(body["name"]?.string == "Renamed")
        #expect(body["is_active"]?.bool == false)
        #expect(body["meta"]?["builtinTools"]?["tools"]?.bool == true)
    }
}
