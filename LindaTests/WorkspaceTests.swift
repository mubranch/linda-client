import Foundation
import Testing
@testable import Linda

/// Workspace › Skills and Prompts as the Plugins page manages them: ids and commands, the bodies sent to
/// Open WebUI, reading list and detail responses, and SKILL.md import.
@MainActor
struct WorkspaceTests {
    // MARK: Skill ids

    @Test func idFromNameIsASlug() {
        #expect(WorkspaceSkill.id(fromName: "Code Review") == "code-review")
        #expect(WorkspaceSkill.id(fromName: "  Writing   Coach ") == "writing-coach")
        #expect(WorkspaceSkill.id(fromName: "Café Notes") == "cafe-notes")
        #expect(WorkspaceSkill.id(fromName: "PR: review & merge!") == "pr-review--merge")
        #expect(WorkspaceSkill.id(fromName: "snake_case-ok") == "snake_case-ok")
        #expect(WorkspaceSkill.id(fromName: "日本語") == "")
    }

    @Test func idValidation() {
        #expect(WorkspaceSkill.isValidID("code-review"))
        #expect(WorkspaceSkill.isValidID("a_1"))
        #expect(!WorkspaceSkill.isValidID(""))
        #expect(!WorkspaceSkill.isValidID("Code"))
        #expect(!WorkspaceSkill.isValidID("a b"))
        #expect(!WorkspaceSkill.isValidID("a/b"))
        #expect(!WorkspaceSkill.isValidID("é"))
        // What the server does to a typed id before checking it.
        #expect(WorkspaceSkill.normalizedID(" My Skill ") == "my-skill")
        #expect(WorkspaceSkill.isValidID(WorkspaceSkill.normalizedID("My Skill")))
    }

    // MARK: Bodies

    @Test func createBody() {
        let body = WorkspaceSkill.createBody(id: "Code Review", name: " Code Review ", description: " Finds bugs ", content: "# Review\nLook closely.")
        #expect(body == [
            "id": "code-review",
            "name": "Code Review",
            "description": "Finds bugs",
            "content": "# Review\nLook closely.",
            "meta": [:],
            "is_active": true,
        ])
    }

    @Test func updateBodyKeepsStateAndLeavesMetaOut() {
        let body = WorkspaceSkill.updateBody(id: "code-review", name: "Code Review", description: "", content: "x", isActive: false)
        #expect(body["is_active"] == .bool(false))
        #expect(body["id"] == "code-review")
        #expect(body["meta"] == nil)
        #expect(body["content"] == "x")
    }

    @Test func promptBody() {
        let body = WorkspacePrompt.body(command: "/sum up", name: " Summary ", content: "Summarize {{text}}")
        #expect(body == ["command": "sum-up", "name": "Summary", "content": "Summarize {{text}}"])
        #expect(WorkspacePrompt.isValidCommand("Sum_up-2"))
        #expect(!WorkspacePrompt.isValidCommand(""))
        #expect(!WorkspacePrompt.isValidCommand("sum.up"))
        #expect(!WorkspacePrompt.isValidCommand("é"))
    }

    // MARK: Decoding

    @Test func detailWithContent() throws {
        let json = try JSONValue.parse(Data("""
        {"id":"code-review","user_id":"u1","name":"Code Review","description":"Finds bugs","content":"---\\nname: x\\n---\\nDo it.",
         "meta":{"tags":[]},"is_active":false,"write_access":true,"updated_at":1,"created_at":1,
         "user":{"id":"u1","name":"Ada","email":"ada@example.com"}}
        """.utf8))
        let skill = try #require(WorkspaceSkill(json: json))
        #expect(skill.id == "code-review")
        #expect(skill.name == "Code Review")
        #expect(skill.description == "Finds bugs")
        #expect(skill.content == "---\nname: x\n---\nDo it.")
        #expect(!skill.isActive)
        #expect(skill.author == "Ada")
        #expect(skill.writeAccess == true)
    }

    @Test func listKeepsSwitchedOffSkills() throws {
        let json = try JSONValue.parse(Data("""
        [{"id":"a","name":"A","is_active":false},{"id":"b","name":"","user":{"email":"b@example.com"}},{"name":"no id"}]
        """.utf8))
        let skills = WorkspaceSkill.list(from: json)
        #expect(skills.map(\.id) == ["a", "b"])
        #expect(skills[0].isActive == false)
        #expect(skills[0].content == nil)
        #expect(skills[1].name == "b")
        #expect(skills[1].author == "b@example.com")
        // The composer's list still leaves switched-off skills out.
        #expect(SkillItem.list(from: json).map(\.id) == ["b"])
    }

    @Test func promptsWithAndWithoutServerIDs() throws {
        let json = try JSONValue.parse(Data("""
        [{"id":"p1","command":"summarize","name":"Summary","content":"Sum"},{"command":"/old","title":"Old","content":""}]
        """.utf8))
        let prompts = WorkspacePrompt.list(from: json)
        #expect(prompts.count == 2)
        #expect(prompts[0].id == "p1" && prompts[0].hasServerID && prompts[0].command == "summarize")
        #expect(!prompts[1].hasServerID && prompts[1].command == "old" && prompts[1].storedCommand == "/old")
        #expect(prompts[1].name == "Old")
    }

    // MARK: SKILL.md

    @Test func frontmatterIsRead() {
        let file = SkillFile("""
        ---
        name: "Code Review"
        description: 'Reviews a diff for bugs'
        license: MIT
        ---

        # Code Review
        Look for bugs.
        """)
        #expect(file.name == "Code Review")
        #expect(file.description == "Reviews a diff for bugs")
        #expect(file.content == "# Code Review\nLook for bugs.")
    }

    @Test func noFrontmatterIsAllContent() {
        let plain = SkillFile("# Just instructions\nDo it.")
        #expect(plain.name == nil && plain.description == nil)
        #expect(plain.content == "# Just instructions\nDo it.")
        // Opened but never closed: all content.
        let open = SkillFile("---\nname: x\nbody")
        #expect(open.name == nil)
        #expect(open.content == "---\nname: x\nbody")
    }

    @Test func crlfAndNestedKeys() {
        let file = SkillFile("---\r\nname: A\r\nmetadata:\r\n  description: nested\r\n---\r\nBody\r\n")
        #expect(file.name == "A")
        #expect(file.description == nil)
        #expect(file.content == "Body")
    }
}
