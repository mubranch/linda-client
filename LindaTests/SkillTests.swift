import Foundation
import Testing
@testable import Linda

/// Skills: the `$` trigger, prompts and skills in one `/` list, the empty states, reading skills from the
/// server, mention tokens going out and coming back, and `skill_ids` in the completion body.
@MainActor
struct SkillTests {
    private let prompts = [
        PromptCommand(command: "summarize", name: "Summary", content: "Summarize:"),
        PromptCommand(command: "translate", name: "Translate", content: "Translate:"),
    ]
    private let skills = [
        SkillItem(id: "code-review", name: "Code Review", description: "Reviews a diff for bugs"),
        SkillItem(id: "summarizer", name: "Summarizer", description: "Short summaries"),
        SkillItem(id: "writer", name: "Writing Coach", description: "Helps you summarize and edit"),
    ]

    // MARK: $ trigger

    @Test func dollarTokenAtTheStartOrAfterWhitespace() {
        #expect(SlashCommands.token(in: "$") == "$")
        #expect(SlashCommands.token(in: "$code") == "$code")
        #expect(SlashCommands.token(in: "please $wr") == "$wr")
        #expect(SlashCommands.trigger(in: "please $wr") == .dollar)
        #expect(SlashCommands.trigger(in: "/sum") == .slash)
        #expect(SlashCommands.query(in: "line\n$co") == "co")
    }

    @Test func noDollarTokenOtherwise() {
        #expect(SlashCommands.token(in: "a$b") == nil)
        #expect(SlashCommands.token(in: "$code ") == nil)
        #expect(SlashCommands.trigger(in: "hello") == nil)
        // A price, not a skill.
        #expect(SlashCommands.token(in: "costs $5") == nil)
        #expect(SlashCommands.token(in: "$12.50") == nil)
    }

    @Test func pickingASkillTakesTheWordAway() {
        #expect(SlashCommands.replacingToken(in: "please $co", with: "") == "please ")
        #expect(SlashCommands.replacingToken(in: "/code", with: "") == "")
    }

    // MARK: One list

    @Test func slashListsPromptsAndSkillsPrefixMatchesFirst() {
        let items = SlashCommands.items(prompts: prompts, skills: skills, query: "sum")
        // Prefix: the summarize prompt and the summarizer skill (by name); then the writer, whose description matches.
        #expect(items == [.prompt(prompts[0]), .skill(skills[1]), .skill(skills[2])])
    }

    @Test func emptyQueryListsEverythingByName() {
        let items = SlashCommands.items(prompts: prompts, skills: skills, query: "")
        #expect(items.map(\.id) == ["skill:code-review", "prompt:summarize", "skill:summarizer", "prompt:translate", "skill:writer"])
    }

    @Test func skillsMatchByIdNameOrDescription() {
        #expect(SlashCommands.filter(skills, query: "code-r").map(\.id) == ["code-review"])
        #expect(SlashCommands.filter(skills, query: "COACH").map(\.id) == ["writer"])
        #expect(SlashCommands.filter(skills, query: "bugs").map(\.id) == ["code-review"])
        #expect(SlashCommands.filter(skills, query: "zzz").isEmpty)
    }

    @Test func dollarListsSkillsOnly() {
        let listing = SlashCommands.listing(text: "$sum", prompts: prompts, skills: skills, ready: true)
        #expect(listing == .items([.skill(skills[1]), .skill(skills[2])]))
    }

    // MARK: Empty states

    @Test func nothingMatchingSaysSoAndOffersNoRows() {
        let slash = SlashCommands.listing(text: "/zzz", prompts: prompts, skills: skills, ready: true)
        #expect(slash == .message("No matching prompts or skills"))
        #expect(slash.items.isEmpty)
        #expect(SlashCommands.listing(text: "$zzz", prompts: prompts, skills: skills, ready: true)
            == .message("No matching skills"))
    }

    @Test func nothingSavedPointsToTheWorkspace() {
        let slash = SlashCommands.listing(text: "/", prompts: [], skills: [], ready: true)
        #expect(slash == .message("No prompts or skills yet. Add them in Plugins › Prompts and Skills."))
        // Prompts but no skills: $ still says there are none.
        let dollar = SlashCommands.listing(text: "$", prompts: prompts, skills: [], ready: true)
        #expect(dollar == .message("No skills yet. Add them in Plugins › Skills."))
    }

    @Test func loadingBeforeTheFirstLoadEnds() {
        #expect(SlashCommands.listing(text: "/", prompts: [], skills: [], ready: false) == .message("Loading…"))
        // What's there already shows.
        #expect(SlashCommands.listing(text: "/", prompts: prompts, skills: [], ready: false).items.count == 2)
    }

    @Test func hiddenWithoutAWordOrOnceDismissed() {
        #expect(SlashCommands.listing(text: "hello", prompts: prompts, skills: skills, ready: true) == .hidden)
        #expect(SlashCommands.listing(text: "/zzz", prompts: prompts, skills: skills, ready: true, dismissed: "/zzz") == .hidden)
        #expect(SlashCommands.listing(text: "/zz", prompts: prompts, skills: skills, ready: true, dismissed: "/zzz") != .hidden)
    }

    // MARK: Reading skills

    @Test func skillsReadLeniently() throws {
        let json = try JSONValue.parse(Data("""
        [
          {"id": "code-review", "user_id": "u", "name": "Code Review", "description": "Reviews diffs",
           "meta": {"tags": []}, "is_active": true, "access_grants": [], "updated_at": 1, "created_at": 1},
          {"id": "off", "name": "Off", "is_active": false},
          {"id": "meta-desc", "name": "", "meta": {"description": "From meta"}},
          {"name": "No id"},
          "not an object",
          {"id": "  ", "name": "Blank id"}
        ]
        """.utf8))
        let list = SkillItem.list(from: json)
        #expect(list.map(\.id) == ["code-review", "meta-desc"])
        #expect(list[0].name == "Code Review")
        #expect(list[0].description == "Reviews diffs")
        // No name: the id stands in.
        #expect(list[1].name == "meta-desc")
        #expect(list[1].description == "From meta")
    }

    @Test func skillsFromAPage() throws {
        let json = try JSONValue.parse(Data(#"{"items": [{"id": "a", "name": "A"}], "total": 1}"#.utf8))
        #expect(SkillItem.list(from: json).map(\.id) == ["a"])
        #expect(SkillItem.list(from: try JSONValue.parse(Data(#"{"detail": "Not Found"}"#.utf8))).isEmpty)
    }

    // MARK: Mentions going out

    @Test func mentionTokens() {
        #expect(SkillMentions.token(for: SkillMention(id: "code-review", name: "Code Review")) == "<$code-review|Code Review>")
        // A > would end the token early.
        #expect(SkillMentions.token(for: SkillMention(id: "a", name: "A > B")) == "<$a|A  B>")
        #expect(SkillMentions.token(for: SkillMention(id: "a", name: " ")) == "<$a|a>")
    }

    @Test func outgoingTextWithMentions() {
        let mentions = [SkillMention(id: "a", name: "Alpha"), SkillMention(id: "b", name: "Beta")]
        #expect(SkillMentions.outgoing("Hello", mentions: mentions) == "<$a|Alpha> <$b|Beta> Hello")
        #expect(SkillMentions.outgoing("  ", mentions: mentions) == "<$a|Alpha> <$b|Beta>")
        #expect(SkillMentions.outgoing("Hello", mentions: []) == "Hello")
    }

    @Test func composerPutsTheQuoteAboveTheMentions() {
        let composer = ComposerState()
        composer.text = "What does this mean?"
        composer.quote = "Line one\nLine two"
        composer.mentions = [SkillMention(id: "a", name: "Alpha")]
        #expect(composer.outgoingText == "> Line one\n> Line two\n\n<$a|Alpha> What does this mean?")
        #expect(composer.hasContent)

        composer.text = ""
        composer.quote = nil
        #expect(composer.outgoingText == "<$a|Alpha>")
        // Mentions alone are enough to send.
        #expect(composer.hasContent)
        composer.mentions = []
        #expect(!composer.hasContent)
    }

    // MARK: Mentions coming back

    @Test func mentionsReadAsNames() {
        let text = "<$code-review|Code Review> look at </summarizer|Summarizer> and <$terminal:box-1|Box> now"
        let found = SkillMentions.matches(in: text)
        #expect(found.map(\.id) == ["code-review", "summarizer", "terminal:box-1"])
        #expect(found.map(\.label) == ["Code Review", "Summarizer", "Box"])
        #expect(SkillMentions.readable(text) == "$Code Review look at $Summarizer and $Box now")
    }

    @Test func bareMentionOnlyForAKnownSkill() {
        // A known id shows the skill's name.
        #expect(SkillMentions.readable("<$writer> please", skills: skills) == "$Writing Coach please")
        // Perl's <$fh>, and any other unknown bare id, stays as written.
        #expect(SkillMentions.readable("while (<$fh>) { print }", skills: skills) == "while (<$fh>) { print }")
        #expect(SkillMentions.matches(in: "<$fh>").isEmpty)
        // An empty label falls back to the skill's name, then the id.
        #expect(SkillMentions.readable("<$writer|>", skills: skills) == "$Writing Coach")
        #expect(SkillMentions.readable("<$other|>") == "$other")
    }

    @Test func notMentions() {
        #expect(SkillMentions.matches(in: "<$Upper|X>").isEmpty)
        #expect(SkillMentions.matches(in: "</a>").isEmpty)          // the slash form needs a label
        #expect(SkillMentions.matches(in: "<b>bold</b>").isEmpty)
        #expect(SkillMentions.matches(in: "a < b and $c > d").isEmpty)
        #expect(SkillMentions.readable("plain") == "plain")
    }

    @Test func extractingMentionsForEditing() {
        let parts = SkillMentions.extract("<$a|Alpha> <$b|Beta> Hello <$a|Alpha> there")
        #expect(parts.text == "Hello there")
        #expect(parts.mentions == [SkillMention(id: "a", name: "Alpha"), SkillMention(id: "b", name: "Beta")])

        let only = SkillMentions.extract("<$a|Alpha>")
        #expect(only.text.isEmpty)
        #expect(only.mentions.count == 1)

        // Round trip through the composer.
        let composer = ComposerState()
        composer.load("<$code-review|Code Review> Check this", skills: skills)
        #expect(composer.text == "Check this")
        #expect(composer.mentions == [SkillMention(id: "code-review", name: "Code Review")])
        #expect(composer.outgoingText == "<$code-review|Code Review> Check this")

        let untouched = SkillMentions.extract("while (<$fh>) {}")
        #expect(untouched.text == "while (<$fh>) {}")
        #expect(untouched.mentions.isEmpty)
    }

    // MARK: Completion body

    @Test func skillIdsInTheCompletionBody() {
        var body: [String: JSONValue] = ["model": "m"]
        ChatController.addSkillIds([], to: &body)
        #expect(body["skill_ids"] == nil)
        ChatController.addSkillIds(["writer", "code-review"], to: &body)
        #expect(body["skill_ids"] == .array([.string("code-review"), .string("writer")]))
    }

    @Test func skillSwitchesPerChat() {
        let chat = ChatController(app: AppModel())
        chat.setSkill("writer", on: true)
        chat.setSkill("code-review", on: true)
        chat.setSkill("writer", on: false)
        #expect(chat.skillIds == ["code-review"])
    }
}
