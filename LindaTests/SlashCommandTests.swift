import Foundation
import Testing
@testable import Linda

/// Slash commands: finding the `/word`, filtering prompts, reading them from the server, and filling
/// in system and input variables.
@MainActor
struct SlashCommandTests {
    private let prompts = [
        PromptCommand(command: "translate", name: "Translate to French", content: "Translate:"),
        PromptCommand(command: "summarize", name: "Summary", content: "Summarize:"),
        PromptCommand(command: "sum", name: "Add numbers", content: "Add:"),
        PromptCommand(command: "email", name: "Write a summary email", content: "Email:"),
    ]

    // MARK: Trigger

    @Test func tokenAtTheStartOrAfterWhitespace() {
        #expect(SlashCommands.query(in: "/") == "")
        #expect(SlashCommands.query(in: "/sum") == "sum")
        #expect(SlashCommands.query(in: "hello /sum") == "sum")
        #expect(SlashCommands.query(in: "line one\n/tr") == "tr")
        #expect(SlashCommands.token(in: "hello /sum") == "/sum")
    }

    @Test func noTokenOtherwise() {
        #expect(SlashCommands.query(in: "") == nil)
        #expect(SlashCommands.query(in: "hello") == nil)
        #expect(SlashCommands.query(in: "a/b") == nil)
        #expect(SlashCommands.query(in: "/sum ") == nil)
        #expect(SlashCommands.query(in: "/sum then more") == nil)
    }

    @Test func replacingTheToken() {
        #expect(SlashCommands.replacingToken(in: "/sum", with: "Add:") == "Add:")
        #expect(SlashCommands.replacingToken(in: "Please /su", with: "Add:") == "Please Add:")
        #expect(SlashCommands.replacingToken(in: "no token", with: "!") == "no token!")
    }

    // MARK: Filtering

    @Test func emptyQueryListsAllByCommand() {
        #expect(SlashCommands.filter(prompts, query: "").map(\.command) == ["email", "sum", "summarize", "translate"])
    }

    @Test func commandPrefixMatchesComeFirst() {
        // "sum" starts sum and summarize; email matches by name only.
        #expect(SlashCommands.filter(prompts, query: "SUM").map(\.command) == ["sum", "summarize", "email"])
    }

    @Test func matchesNameOrCommandAnywhere() {
        #expect(SlashCommands.filter(prompts, query: "french").map(\.command) == ["translate"])
        #expect(SlashCommands.filter(prompts, query: "late").map(\.command) == ["translate"])
        #expect(SlashCommands.filter(prompts, query: "zzz").isEmpty)
    }

    @Test func escapeHidesUntilTheTokenChanges() {
        func items(_ text: String, _ prompts: [PromptCommand], dismissed: String? = nil) -> [SlashItem] {
            SlashCommands.listing(text: text, prompts: prompts, skills: [], ready: true, dismissed: dismissed).items
        }
        #expect(items("/su", prompts).count == 3)
        #expect(items("/su", prompts, dismissed: "/su").isEmpty)
        #expect(!items("/sum", prompts, dismissed: "/su").isEmpty)
        #expect(items("/su", []).isEmpty)
    }

    // MARK: Decoding

    @Test func decodesLeniently() throws {
        let json = try JSONValue.parse(Data("""
        [
          {"command": "/old", "title": "Old style", "content": "A"},
          {"command": "new", "name": "New style", "content": "B", "id": "p1", "tags": ["x"]},
          {"command": "off", "name": "Off", "content": "C", "is_active": false},
          {"command": "on", "content": "D", "is_active": true},
          {"name": "No command", "content": "E"},
          {"command": "nocontent"},
          {"command": "/", "content": "F"},
          "garbage"
        ]
        """.utf8))
        let list = PromptCommand.list(from: json)
        #expect(list.map(\.command) == ["old", "new", "on"])
        #expect(list.map(\.name) == ["Old style", "New style", "on"])
        #expect(list.map(\.id) == ["old", "p1", "on"])
        #expect(list.map(\.content) == ["A", "B", "D"])
    }

    @Test func decodesAPage() throws {
        let json = try JSONValue.parse(Data(#"{"items": [{"command": "a", "content": "x"}], "total": 1}"#.utf8))
        #expect(PromptCommand.list(from: json).map(\.command) == ["a"])
        #expect(PromptCommand.list(from: .object([:])).isEmpty)
    }

    // MARK: System variables

    private var context: PromptContext {
        // 2026-03-02 13:04:05 UTC is 22:04:05 that Monday in Tokyo.
        PromptContext(date: Date(timeIntervalSince1970: 1_772_456_645), timeZone: TimeZone(identifier: "Asia/Tokyo")!,
                      clipboard: "copied", userName: "Ada", userEmail: "ada@example.com", userRole: "admin",
                      userLanguage: "en-GB", userBio: "Engineer", userGender: "female", userBirthDate: "1990-03-03")
    }

    @Test func fillsSystemVariables() {
        let text = "{{CURRENT_DATE}} {{CURRENT_TIME}} | {{CURRENT_DATETIME}} | {{CURRENT_WEEKDAY}} {{CURRENT_TIMEZONE}}"
        #expect(context.apply(to: text) == "2026-03-02 22:04:05 | 2026-03-02 22:04:05 | Monday Asia/Tokyo")
        #expect(context.apply(to: "{{CLIPBOARD}}!") == "copied!")
        #expect(context.apply(to: "{{USER_NAME}} {{USER_EMAIL}} {{USER_ROLE}} {{USER_LANGUAGE}}") == "Ada ada@example.com admin en-GB")
        #expect(context.apply(to: "{{USER_BIO}} {{USER_GENDER}} {{USER_BIRTH_DATE}}") == "Engineer female 1990-03-03")
    }

    @Test func ageCountsWholeYears() {
        // The birthday is the day after: still 35.
        #expect(context.apply(to: "{{USER_AGE}}") == "35")
        var later = context
        later.date = later.date.addingTimeInterval(86_400)
        #expect(later.apply(to: "{{USER_AGE}}") == "36")
    }

    @Test func unsetVariablesStayAsTyped() {
        let empty = PromptContext(date: context.date, timeZone: context.timeZone, clipboard: "")
        #expect(empty.apply(to: "{{CLIPBOARD}} {{USER_NAME}} {{USER_AGE}} {{USER_LOCATION}}")
                == "{{CLIPBOARD}} {{USER_NAME}} {{USER_AGE}} {{USER_LOCATION}}")
        #expect(context.apply(to: "{{ CURRENT_DATE }} {{other}}") == "{{ CURRENT_DATE }} {{other}}")
    }

    // MARK: Input variables

    @Test func plainVariablesInOrderOnce() {
        let variables = PromptVariable.parse("Hi {{name}}, from {{ city }} and {{name}}. {{CLIPBOARD}} {{USER_LOCATION}}")
        #expect(variables.map(\.name) == ["name", "city"])
        #expect(variables.allSatisfy { $0.type == "text" && $0.properties.isEmpty })
    }

    @Test func typedDefinitionWinsWherever() {
        let variables = PromptVariable.parse("{{tone}} then {{topic | textarea}} and {{tone | select:options=[\"a\",\"b\"]}}")
        #expect(variables.map(\.name) == ["tone", "topic"])
        #expect(variables[0].type == "select")
        #expect(variables[0].options == ["a", "b"])
        #expect(variables[1].type == "textarea")
    }

    @Test func parsesModifiers() throws {
        let text = """
        {{lang | select:options=["English","French, Canadian"]:default="English":required}}
        {{count | type=number:min=1:max=10:step=2:placeholder="How many?"}}
        {{agree | checkbox:label="I agree":required}}
        {{when|datetime-local}}
        {{note | text:placeholder="a:b=c"}}
        """
        let variables = PromptVariable.parse(text)
        #expect(variables.map(\.name) == ["lang", "count", "agree", "when", "note"])

        let lang = variables[0]
        #expect(lang.type == "select")
        #expect(lang.options == ["English", "French, Canadian"])
        #expect(lang.defaultValue == "English")
        #expect(lang.isRequired)

        let count = variables[1]
        #expect(count.type == "number")
        #expect(count.min == 1 && count.max == 10 && count.step == 2)
        #expect(count.placeholder == "How many?")
        #expect(!count.isRequired)

        let agree = variables[2]
        #expect(agree.type == "checkbox")
        #expect(agree.label == "I agree")
        #expect(agree.isRequired)

        #expect(variables[3].type == "datetime-local")
        #expect(variables[3].label == "when")
        #expect(variables[4].placeholder == "a:b=c")
    }

    @Test func splitRespectsQuotesAndBrackets() {
        #expect(PromptVariable.split(#"select:options=["a:b","c"]:x="1:2""#, on: ":")
                == ["select", #"options=["a:b","c"]"#, #"x="1:2""#])
        #expect(PromptVariable.split("a=b=c", on: "=") == ["a", "b", "c"])
        #expect(PromptVariable.value(#""quoted""#) == .string("quoted"))
        #expect(PromptVariable.value("[1, 2]") == .array([.number(1), .number(2)]))
        #expect(PromptVariable.value("[broken") == .string("[broken"))
    }

    @Test func initialValuesAndRequired() {
        let now = Date(timeIntervalSince1970: 1_772_456_645)
        #expect(PromptVariable(name: "a", type: "checkbox").initialValue() == "false")
        #expect(PromptVariable(name: "a", type: "range", properties: ["min": "5"]).initialValue() == "5")
        #expect(PromptVariable(name: "a", type: "color").initialValue() == "#000000")
        #expect(PromptVariable(name: "a", properties: ["default": "x"]).initialValue() == "x")
        #expect(PromptVariable(name: "a").initialValue() == "")
        let date = PromptVariable(name: "a", type: "date").initialValue(now: now)
        #expect(date.count == 10 && date.hasPrefix("2026-03-0"))

        let required = PromptVariable(name: "a", properties: ["required": true])
        #expect(!required.isFilled("  "))
        #expect(required.isFilled("x"))
        #expect(PromptVariable(name: "a").isFilled(nil))
        let box = PromptVariable(name: "a", type: "checkbox", properties: ["required": true])
        #expect(!box.isFilled("false"))
        #expect(box.isFilled("true"))
    }

    @Test func substitutesValues() {
        let text = "Write in {{lang | select:options=[\"A\",\"B\"]}} about {{ topic }}; {{lang}} again. {{other}} {{CURRENT_DATE}}"
        let result = PromptVariable.substitute(text, values: ["lang": "French", "topic": "cats"])
        #expect(result == "Write in French about cats; French again. {{other}} {{CURRENT_DATE}}")
    }

    @Test func fullInsertFlow() {
        let raw = "Today is {{CURRENT_WEEKDAY}}. Tell {{who | text:required}} about {{CLIPBOARD}}."
        let content = context.apply(to: raw)
        let variables = PromptVariable.parse(content)
        #expect(variables.map(\.name) == ["who"])
        let final = PromptVariable.substitute(content, values: ["who": "Bob"])
        #expect(SlashCommands.replacingToken(in: "Hey /tell", with: final) == "Hey Today is Monday. Tell Bob about copied.")
    }
}
