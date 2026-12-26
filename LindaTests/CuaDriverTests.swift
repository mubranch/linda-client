import Foundation
#if os(macOS)
import AppKit
#endif
import Testing
@testable import Linda

/// Cua Driver as the other way to control a desktop: which tool a reply's steps belong to, what they say,
/// the messages Linda exchanges with the helper, and the tool Linda puts on the server.
@MainActor
struct CuaDriverTests {
    private func call(_ name: String, _ arguments: String) -> JSONValue {
        ["type": "function_call", "name": .string(name), "arguments": .string(arguments), "call_id": "c1"]
    }

    @Test func aCallBelongsToTetherOrToCuaDriver() {
        #expect(DesktopTool.driver(of: call("manage_desktop", "{}")) == .tether)
        #expect(DesktopTool.driver(of: call("tether_manage_desktop", "{}")) == .tether)
        #expect(DesktopTool.driver(of: call("cua_computer", "{}")) == .cua)
        #expect(DesktopTool.driver(of: call("linda_desktop_cua_apps", "{}")) == .cua)
        #expect(DesktopTool.driver(of: call("linda_desktop/cua_apps", "{}")) == .cua)
        #expect(DesktopTool.driver(of: call("computer", "{}")) == nil)
        #expect(DesktopTool.driver(of: call("search_web", "{}")) == nil)
        #expect(CuaTool.driverTool("cua_computer") == "computer")
        #expect(CuaTool.driverTool("cua_apps") == "apps")
        // A reply's last use of a screen says whose bar or picture it gets.
        #expect(DesktopTool.driver(in: [call("manage_desktop", "{}"), call("cua_computer", "{}")]) == .cua)
        #expect(DesktopTool.driver(in: [call("search_web", "{}")]) == nil)
    }

    @Test func cuaStepsSayWhatWasDone() {
        func texts(_ name: String, _ arguments: String) -> [String] { DesktopTool.actions(of: call(name, arguments)).map(\.text) }
        #expect(texts("cua_apps", "{}") == ["Listed the apps"])
        #expect(texts("cua_apps", #"{"launch":"Notes"}"#) == ["Opened Notes"])
        #expect(texts("cua_apps", #"{"select":412}"#) == ["Chose an app"])
        #expect(texts("cua_computer", "{}") == ["Looked at the app"])
        #expect(texts("cua_computer", #"{"screenshot":true}"#) == ["Took a screenshot"])
        #expect(texts("cua_computer", #"{"stop":true}"#) == ["Let go of the app"])
        let steps = texts("cua_computer", #"{"view":3,"actions":[{"click":{"name":"Save"}},{"type":{"row":4,"value":"hello"}},{"key":"enter"},{"menu":["File","Export"]},{"drag":[1,2,30,40]}]}"#)
        #expect(steps.count == 5)
        #expect(steps[0].hasPrefix("Clicked") && steps[0].contains("Save"))
        #expect(steps[1] == "Typed “hello”")
        #expect(steps[2] == "Pressed enter")
        #expect(steps[3] == "Chose File › Export")
        #expect(steps[4] == "Dragged from 1, 2 to 30, 40")
    }

    @Test func cuaAnswersShowOnlyErrors() {
        let item = call("cua_computer", "{}")
        func output(_ text: String) -> JSONValue { ["type": "function_call_output", "call_id": "c1", "output": .string(text)] }
        #expect(DesktopTool.note(of: item, in: [item, output("view 3\n1 button Save")]) == nil)
        #expect(DesktopTool.note(of: item, in: [item, output("Error: Cua Driver isn't installed on this Mac.")])?.hasPrefix("Error") == true)
    }

    @Test func messagesToTheHelperAreOneJSONLineEach() throws {
        let hello = CuaWire.hello(id: 1, version: "0.2")
        #expect(hello.last == 0x0A)
        #expect(hello.dropLast().firstIndex(of: 0x0A) == nil)
        let sent = try #require(CuaWire.parse(String(decoding: hello.dropLast(), as: UTF8.self)))
        #expect(sent.id == 1)
        #expect(sent.message["method"]?.string == "initialize")
        #expect(sent.message["params"]?["protocolVersion"]?.string == CuaWire.protocolVersion)
        #expect(sent.message["params"]?["clientInfo"]?["name"]?.string == "Linda")
        let call = try #require(CuaWire.parse(String(decoding: CuaWire.request(id: 7, method: "tools/call", params: ["name": "apps", "arguments": [:]]).dropLast(), as: UTF8.self)))
        #expect(call.id == 7 && call.message["params"]?["name"]?.string == "apps")
        #expect(CuaWire.parse("not json") == nil)
        #expect(CuaWire.parse(#"{"jsonrpc":"2.0","method":"notifications/message"}"#)?.id == nil)
    }

    @Test func anAnswerBecomesTextAndPictures() {
        let good: JSONValue = ["id": 2, "result": ["content": [["type": "text", "text": "view 1"], ["type": "image", "data": "QUJD", "mimeType": "image/jpeg"], ["type": "text", "text": "2 rows"]]]]
        let answer = CuaWire.answer(good)
        #expect(answer["text"]?.string == "view 1\n2 rows")
        #expect(answer["images"]?.array?.compactMap(\.string) == ["data:image/jpeg;base64,QUJD"])
        #expect(answer["error"] == nil)
        let refused: JSONValue = ["id": 2, "result": ["isError": true, "content": [["type": "text", "text": "No app is selected."]]]]
        #expect(CuaWire.answer(refused)["error"]?.string == "No app is selected.")
        #expect(CuaWire.answer(["id": 2, "error": ["code": -32601, "message": "Unknown tool"]])["error"]?.string == "Unknown tool")
        #expect(CuaWire.toolNames(["result": ["tools": [["name": "apps"], ["name": "computer"], ["name": "browser"]]]]) == ["apps", "computer", "browser"])
    }

    @Test func cuaDriversOwnAnswersAboutItselfAreRead() throws {
        #expect(CuaWire.version("cua-driver 0.85.0\n") == "0.85.0")
        #expect(CuaWire.version("nothing") == nil)
        let status = try #require(CuaWire.permissions(#"{"accessibility": true, "daemon_running": false, "screen_recording": false, "source": {"pid": 1}}"#))
        #expect(status.accessibility && !status.screenRecording && !status.running)
        #expect(CuaWire.permissions("Cua Driver isn't running") == nil)
        #expect(CuaWire.isPermissionError("Screen Recording is not granted to CuaDriver"))
        #expect(!CuaWire.isPermissionError("No app is selected."))
    }

    @Test func theServerToolCarriesItsRevisionAndBothFunctions() {
        #expect(CuaTool.source.contains("revision: \(CuaTool.revision)\n"))
        #expect(CuaTool.source.hasPrefix("\"\"\"\ntitle: Linda Computer Use"))
        for function in CuaTool.functions.values { #expect(CuaTool.source.contains("async def \(function)(")) }
        #expect(CuaTool.source.contains("\"type\": \"\(CuaTool.eventType)\""))
        // A picture is sent only when asked for, and then with a note that the server's "Please analyze them" is not the user's.
        #expect(CuaTool.source.contains("pictures=bool(screenshot or image_only)") && CuaTool.source.contains("That message is not from"))
        #expect(CuaTool.guide(withMachine: false).contains("Keep going until the user's task is done"))
        #expect(CuaTool.body["id"]?.string == CuaTool.id)
        // The server keeps the front matter's revision as a string.
        #expect(CuaTool.revision(of: ["meta": ["manifest": ["revision": "1"]]]) == 1)
        #expect(CuaTool.revision(of: ["meta": ["manifest": ["revision": 2]]]) == 2)
        #expect(CuaTool.revision(of: ["meta": .null]) == 0)
    }

    @Test func theModelIsToldToLeaveTethersToolAloneOnlyWhenTheChatHasAMachine() {
        #expect(!CuaTool.guide(withMachine: false).contains("manage_desktop"))
        #expect(CuaTool.guide(withMachine: true).contains("Do not use manage_desktop"))
    }

    @Test func tetherIsTheChoiceUntilCuaDriverIsPicked() {
        #expect(DesktopDriver(rawValue: "") == nil)
        #expect(DesktopDriver.allCases == [.tether, .cua])
        #expect(DesktopDriver.cua.title == "Cua Driver")
    }

    #if os(macOS)
    @Test func theGreenLineIsOnEveryDisplayAndLetsClicksThrough() {
        let border = DesktopBorder()
        #expect(!border.isShown)
        border.set(true)
        let panels = NSApp.windows.filter { $0.ignoresMouseEvents && $0.contentView?.layer?.sublayers?.contains { $0.name == DesktopBorder.layerName } == true }
        #expect(border.isShown && panels.count == NSScreen.screens.count)
        for panel in panels {
            #expect(!panel.canBecomeKey && panel.level == .statusBar && panel.sharingType == DesktopStopBar.sharing)
            #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
            #expect(NSScreen.screens.contains { $0.frame == panel.frame })
        }
        border.set(false)
        #expect(!border.isShown)
        #expect(!NSApp.windows.contains { $0.isVisible && $0.contentView?.layer?.sublayers?.contains { $0.name == DesktopBorder.layerName } == true })
        // Round at the top only on a built-in display with a camera housing; square anywhere else.
        #expect(DesktopBorder.topRadius(builtIn: true, safeTop: 32) == DesktopBorder.notchedTopRadius)
        #expect(DesktopBorder.topRadius(builtIn: true, safeTop: 0) == 0)
        #expect(DesktopBorder.topRadius(builtIn: false, safeTop: 32) == 0)
        let size = CGSize(width: 1512, height: 982), inset = DesktopBorder.width / 2
        #expect(DesktopBorder.path(size: size, topRadius: 0).boundingBoxOfPath == CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
        let round = DesktopBorder.path(size: size, topRadius: 10)
        #expect(!round.contains(CGPoint(x: inset + 0.5, y: size.height - inset - 0.5)) && round.contains(CGPoint(x: inset + 0.5, y: inset + 0.5)))
    }

    /// Against the Cua Driver installed on this Mac, from inside Linda's sandbox; it only asks which tools there are.
    /// Run with TEST_RUNNER_LINDA_CUA_LIVE=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_CUA_LIVE"] != nil))
    func theInstalledCuaDriverAnswersFromTheSandbox() async throws {
        let names = try await CuaDriverLink.shared.check().get()
        await CuaDriverLink.shared.stop()
        #expect(names.contains("apps") && names.contains("computer"))
        // Its read-only questions about itself, asked from the sandbox as Settings › Computer Use asks them.
        #expect(await CuaInstall.ask(["--version"]).flatMap(CuaWire.version) != nil)
        #expect(await CuaInstall.ask(["permissions", "status", "--json"]).flatMap(CuaWire.permissions) != nil)
    }
    #endif

    @Test func desktopModelWire() throws {
        // Cua Driver's own tools go to the chosen model as they are; anything else it has is left out.
        let list: JSONValue = ["result": ["tools": [
            ["name": "apps", "description": "List apps", "inputSchema": ["type": "object"]],
            ["name": "computer", "description": "Act", "inputSchema": ["type": "object"]],
            ["name": "recording", "description": "Record", "inputSchema": ["type": "object"]]]]]
        let tools = DesktopAgentWire.tools(from: list)
        #expect(tools.compactMap { $0["function"]?["name"]?.string } == ["apps", "computer"])
        let request = DesktopAgentWire.request(model: "m", messages: DesktopAgentWire.messages(task: "Open example.com", context: "In Safari"), tools: tools)
        #expect(request["model"]?.string == "m" && request["stream"]?.bool == false)
        #expect(request["messages"]?.array?.last?["content"]?.string == "Open example.com\n\nContext:\nIn Safari")
        // The same screen should get the same answer. A model that reads screenshots gets no tools, and room for
        // one thought and one action.
        #expect(request["temperature"]?.int == 0 && request["tools"]?.array?.count == 2 && request["max_tokens"] == nil)
        let screen = DesktopAgentWire.request(model: "m", messages: [], tools: nil)
        #expect(screen["temperature"]?.int == 0 && screen["tools"] == nil && screen["max_tokens"]?.int == DesktopAgentWire.screenTokens)
        #expect(DesktopAgentWire.answerTime == 180 && DesktopAgentWire.maxTime == .seconds(240))
        // Only a request the server never answered is worth another try.
        #expect(DesktopAgentWire.retries(URLError(.timedOut)) && DesktopAgentWire.retries(URLError(.cannotConnectToHost)))
        #expect(!DesktopAgentWire.retries(URLError(.cancelled)) && !DesktopAgentWire.retries(APIError(status: 500, message: "No such model")))
        // A failed action's error goes on without the window's list of controls, and short.
        #expect(DesktopAgentWire.shortError("Row 4 is not in view 2.\nCurrent view 3 · window 9\n- [0] AXWindow \"Open\"") == "Row 4 is not in view 2.")
        #expect(DesktopAgentWire.shortError(String(repeating: "x", count: 500)) == String(repeating: "x", count: 300) + "…")
        // An older answer of computer keeps how its actions went, once.
        let older = DesktopAgentWire.older("1. click sent\nCurrent view 3 · window 9\n- [0] AXWindow \"Open\"")
        #expect(older == "1. click sent\n" + DesktopAgentWire.olderView && DesktopAgentWire.older(older) == older)
        #expect(DesktopAgentWire.older("Current view 3 · window 9\n- [0] AXWindow \"Open\"") == DesktopAgentWire.olderView)
        // What counts as having done something: an action, a launch, a choice. A look doesn't.
        #expect(DesktopAgentWire.acts(tool: "computer", arguments: ["actions": [["key": "enter"]]]) && DesktopAgentWire.acts(tool: "apps", arguments: ["launch": "Safari"]))
        #expect(!DesktopAgentWire.acts(tool: "computer", arguments: ["format": "jpeg"]) && !DesktopAgentWire.acts(tool: "apps", arguments: [:]))

        // A turn with a tool call: arguments arrive as a JSON string.
        let called: JSONValue = ["choices": [["message": ["role": "assistant", "content": .null,
            "tool_calls": [["id": "c1", "type": "function", "function": ["name": "computer", "arguments": #"{"view":3}"#]]]]]]]
        let turn = try #require(DesktopAgentWire.turn(called))
        #expect(turn.calls == [.init(id: "c1", name: "computer", arguments: ["view": 3])])
        #expect(turn.message["tool_calls"]?.array?.count == 1)
        // The last turn: words only.
        let done = try #require(DesktopAgentWire.turn(["choices": [["message": ["role": "assistant", "content": "Opened it."]]]]))
        #expect(done.calls.isEmpty && done.text == "Opened it.")
        #expect(DesktopAgentWire.turn(["detail": "Model not found"]) == nil)

        let report = DesktopAgentWire.report("Opened it.", log: ["Chose an app", "Looked at the app"], model: "Big")
        #expect(report.contains("Report from Big") && report.contains("2. Looked at the app"))
        #expect(DesktopAgentWire.unavailable("Big", reason: "it gave no answer.").contains("tell the user in your reply that Big was not available"))
        // The chat's model is told to hand the job over, and the tool has the function for it.
        #expect(CuaTool.delegateGuide(model: "Big", withMachine: true).contains("call cua_task once") )
        #expect(CuaTool.source.contains("async def cua_task(") && CuaTool.functions["task"] == "cua_task")
        #expect(DesktopTool.cuaActions(tool: "task", arguments: ["task": "Open example.com"]).map(\.text).first?.hasPrefix("Worked on the Mac") == true)
    }

    /// UI-TARS's answers as its own repository documents them (README.md, README_coordinates.md, prompt.py).
    @Test func uiTarsAnswers() throws {
        let documented = try #require(UITars.parse("Thought: Click the button\nAction: click(start_box='(100,200)')"))
        #expect(documented.thought == "Click the button" && documented.action == .click(CGPoint(x: 100, y: 200)))
        #expect(UITars.parse("Thought: xxx\nAction: click(start_box='(197,525)')")?.action == .click(CGPoint(x: 197, y: 525)))
        // The forms of the current prompt and of the older ones.
        #expect(UITars.parse("Action: click(point='<point>640 360</point>')")?.action == .click(CGPoint(x: 640, y: 360)))
        #expect(UITars.parse("Action: left_double(start_box='<|box_start|>(12,34)<|box_end|>')")?.action == .doubleClick(CGPoint(x: 12, y: 34)))
        #expect(UITars.parse("Action: right_single(start_box='[100, 200, 300, 400]')")?.action == .rightClick(CGPoint(x: 200, y: 300)))
        #expect(UITars.parse("Action: drag(start_point='<point>10 20</point>', end_point='<point>30 40</point>')")?.action
                == .drag(CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)))
        #expect(UITars.parse("Action: hotkey(key='ctrl c')")?.action == .hotkey(["ctrl", "c"]))
        #expect(UITars.parse(#"Action: type(content='It\'s here\n')"#)?.action == .type("It's here\n"))
        #expect(UITars.parse("Action: scroll(point='<point>500 400</point>', direction='down')")?.action == .scroll(CGPoint(x: 500, y: 400), "down"))
        #expect(UITars.parse("Thought: wait for it\nAction: wait()")?.action == .wait)
        #expect(UITars.parse("Action: finished(content='The page is open.')")?.action == .finished("The page is open."))
        // Not an answer in this form: a chat model's words, with or without a bracket in them.
        #expect(UITars.parse("I opened the page for you.") == nil)
        #expect(UITars.parse("Action: I will click (the button)") == nil)
        // An action Linda can't send is an answer in this form all the same: the model is told, and picks another.
        #expect(UITars.parse("Action: fly(to='moon')")?.action == .unknown("fly"))
        #expect(UITars.parse("Thought: Show the tooltip.\nAction: hover(point='<point>10 20</point>')")?.action == .unknown("hover"))
        #expect(UITars.parse("Action: press(key='shift')")?.action == .unknown("press"))
        // It asks for the person when it can't go on.
        #expect(UITars.parse("Thought: A password is needed.\nAction: call_user()")?.action == .callUser)
        // Of several actions in one answer the first is done, whether each has a line of its own or a blank line
        // is between them.
        let several = try #require(UITars.parse("Thought: Click the field, then type.\nAction: click(point='<point>10 20</point>')\nAction: type(content='hello')"))
        #expect(several.thought == "Click the field, then type." && several.action == .click(CGPoint(x: 10, y: 20)))
        #expect(UITars.parse("Action: click(point='<point>10 20</point>')\n\ntype(content='hello')")?.action == .click(CGPoint(x: 10, y: 20)))

        // The size the model sees (smart_resize of its code): sides in multiples of 28, pixels within its range.
        #expect(UITars.seenSize(CGSize(width: 1288, height: 805)) == CGSize(width: 1288, height: 812))
        #expect(UITars.seenSize(CGSize(width: 3024, height: 1964)) == CGSize(width: 3024, height: 1960))
        #expect(UITars.seenSize(CGSize(width: 100, height: 100)) == CGSize(width: 280, height: 280))
        #expect(UITars.seenSize(CGSize(width: 6000, height: 4000)) == CGSize(width: 4368, height: 2912))
        // Its points are in that size; Cua Driver takes points of the picture Linda sent.
        let picture = CGSize(width: 1288, height: 805)
        #expect(UITars.picturePoint(CGPoint(x: 644, y: 406), picture: picture) == [644, 403])
        #expect(UITars.picturePoint(CGPoint(x: 1288, y: 812), picture: picture) == [1287, 804])
        #expect(UITars.picturePoint(CGPoint(x: 140, y: 140), picture: CGSize(width: 100, height: 100)) == [50, 50])

        // To Cua Driver's actions.
        #expect(UITars.step(.click(CGPoint(x: 644, y: 406)), picture: picture) == .actions([["click": ["point": [644, 403]]]]))
        #expect(UITars.step(.drag(CGPoint(x: 0, y: 0), CGPoint(x: 644, y: 406)), picture: picture) == .actions([["drag": [0, 0, 644, 403]]]))
        #expect(UITars.step(.type("example.com\n"), picture: picture) == .actions([["type": ["value": "example.com"]], ["key": "enter"]]))
        #expect(UITars.step(.hotkey(["enter"]), picture: picture) == .actions([["key": "enter"]]))
        #expect(UITars.step(.hotkey(["cmd", "a"]), picture: picture) == .actions([["shortcut": "select_all"]]))
        // Any other combination goes to the CuaDriver app's service as keys; what names no key is refused.
        #expect(UITars.step(.hotkey(["cmd", "c"]), picture: picture) == .actions([["keys": ["cmd", "c"]]]))
        if case .unsupported = UITars.step(.hotkey(["cmd", "shift"]), picture: picture) {} else { Issue.record("cmd shift names no key") }
        // Its shortcuts are those of Windows and Linux: ctrl before a letter is the Mac's cmd, with shift kept
        // beside it. Control-C itself copies nothing on a Mac.
        #expect(UITars.step(.hotkey(["ctrl", "c"]), picture: picture) == .actions([["keys": ["cmd", "c"]]]))
        #expect(UITars.step(.hotkey(["ctrl", "v"]), picture: picture) == .actions([["keys": ["cmd", "v"]]]))
        #expect(UITars.step(.hotkey(["ctrl", "a"]), picture: picture) == .actions([["shortcut": "select_all"]]))
        #expect(UITars.step(.hotkey(["ctrl", "shift", "t"]), picture: picture) == .actions([["keys": ["cmd", "shift", "t"]]]))
        // ctrl with a key that is no letter is the same on both, and what names cmd (above) is the Mac's already.
        #expect(UITars.step(.hotkey(["ctrl", "tab"]), picture: picture) == .actions([["keys": ["ctrl", "tab"]]]))
        #expect(UITars.onMac(["ctrl", "cmd", "f"]) == ["ctrl", "cmd", "f"])
        #expect(UITars.prompt("Open the page").contains("The computer is a Mac"))
        // It asked for the person, or named something Linda can't send: it is told what to use instead.
        #expect(UITars.step(.callUser, picture: picture) == .askedUser)
        if case .unsupported(let why) = UITars.step(.unknown("hover"), picture: picture) { #expect(why.contains("hover can't be done")) } else { Issue.record("hover is answered") }
        if case .unsupported(let why) = UITars.step(.unknown("press"), picture: picture) { #expect(why.contains("use hotkey")) } else { Issue.record("press is answered") }
        #expect(UITars.step(.scroll(CGPoint(x: 644, y: 406), "down"), picture: picture)
                == .actions([["scroll": ["x": 644, "y": 403, "direction": "down", "amount": 5]]]))
        #expect(UITars.step(.finished("Done"), picture: picture) == .finished("Done"))

        // Which models work this way, by name, and the manual choice.
        #expect(DesktopModelMode.detected(id: "ByteDance-Seed/UI-TARS-1.5-7B", name: "") == .uiTars)
        #expect(DesktopModelMode.detected(id: "ui_tars_1.5_7b-4bit", name: "") == .uiTars)
        #expect(DesktopModelMode.detected(id: "Qwen3.6-35B-A3B-4bit", name: "Qwen") == .tools)
        #expect(DesktopModelMode.tools.resolved(id: "UI-TARS-1.5-7B", name: "") == .tools)
        #expect(DesktopModelMode.uiTars.resolved(id: "Qwen", name: "") == .uiTars)
        #expect(UITars.prompt("Open the page").hasSuffix("## User Instruction\nOpen the page"))
    }

    @Test func plannedSteps() {
        // The same step three times, then no more; a different step counts anew.
        var budget = DesktopAgentWire.Budget()
        #expect(budget.take("Click Save") == nil && budget.take("click save ") == nil && budget.take("Click Save") == nil)
        #expect(budget.take("Click Save")?.contains("already tried 3 times") == true)
        #expect(budget.take("Click Cancel") == nil)
        var long = DesktopAgentWire.Budget()
        for step in 0..<DesktopAgentWire.maxPlannedSteps { #expect(long.take("Step \(step)") == nil) }
        #expect(long.take("One more")?.contains("used its") == true)
        // Two steps sent in turn are a circle too: three rounds of them, then no more.
        var turning = DesktopAgentWire.Budget()
        for _ in 0..<3 { #expect(turning.take("Open the menu") == nil && turning.take("Close the menu") == nil) }
        #expect(turning.take("Open the menu")?.contains("same two steps") == true)
        #expect(turning.take("Click Save") == nil)

        #expect(DesktopAgentWire.view(in: "Windows: {}\nCurrent view 12 · window 43295\nHeadings") == 12)
        #expect(DesktopAgentWire.view(in: "No app is selected.") == nil)
        #expect(DesktopAgentWire.job(task: "Click Save", context: "", expect: "A sheet asks for a name").contains("the screen should show: A sheet asks for a name"))
        // Only the last pictures stay in a long step's conversation.
        let shots = (0..<5).map { DesktopAgentWire.screenshot("data:image/jpeg;base64,\($0)") }
        let kept = DesktopAgentWire.keepingPictures([["role": "user", "content": "job"]] + shots, keep: 3)
        #expect(kept.count == 4 && kept[1] == shots[2] && kept[0]["content"]?.string == "job")
        #expect(DesktopAgentWire.outcome("Report", window: "Current view 2").contains("The window now"))
        // The chat's model is told to guide one step at a time, and the tool takes what the screen should show.
        let guide = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true)
        #expect(guide.contains("one small instruction") && guide.contains("Never send the same instruction a third time"))
        #expect(CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: false, screenOnly: true).contains("sees only the window of the chosen app"))
        #expect(CuaTool.source.contains("expect: Optional[str] = None") && CuaTool.revision >= CuaTool.taskRevision)
    }

    /// Foreground or background is asked of the CuaDriver app with each action. Linda's helpers only pass calls
    /// on to it: `cua-driver mcp --foreground` runs the driver inside the helper, in Linda's sandbox.
    @Test func foregroundOrBackground() {
        #expect(CuaWire.toolArguments == ["mcp"] && CuaWire.serviceArguments == ["mcp", "--legacy-mcp"])
        #expect(!(CuaWire.toolArguments + CuaWire.serviceArguments).contains { ["--foreground", "--live", "--direct"].contains($0) })
        // `focus` belongs to that other driver: an app comes to the front through the service.
        #expect(CuaWire.prepared(tool: "apps", arguments: ["select": 12, "focus": true]) == ["select": 12])
        #expect(CuaWire.prepared(tool: "apps", arguments: [:]).isEmpty)
        #expect(CuaWire.prepared(tool: "computer", arguments: [:]) == ["format": "jpeg"])
        #expect(CuaWire.needsForeground("background_unavailable: popup_menu_would_raise_window"))
        #expect(!CuaWire.needsForeground("Row 4 is not in view 2."))
        #expect(CuaTool.guide(withMachine: false, foreground: true).contains("in the foreground"))
        #expect(CuaTool.guide(withMachine: false).contains("in the background, without taking their pointer or keyboard"))
    }

    #if os(macOS)
    // MARK: The QuickTime chats of 2026-12-24, with Cua Driver and the models played back

    /// Cua Driver showing QuickTime Player's Open dialog, as in those chats. A click by position changes nothing
    /// unless `clicksWork`.
    final class OpenDialog: @unchecked Sendable {
        private let lock = NSLock()
        private var view = 0, open = true
        private(set) var sent: [JSONValue] = []
        /// Every call, the looks included.
        private(set) var calls = 0
        let clicksWork: Bool
        let picture: String

        init(clicksWork: Bool) {
            self.clicksWork = clicksWork
            let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1288, pixelsHigh: 656, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            picture = "data:image/jpeg;base64," + image.representation(using: .jpeg, properties: [:])!.base64EncodedString()
        }

        func call(_ tool: String, _ arguments: JSONValue) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            calls += 1
            guard tool == "computer" else { return ["text": "Selected QuickTime Player (pid 26990). Observe it with computer({})."] }
            var head = ""
            if let actions = arguments["actions"]?.array {
                sent.append(.array(actions))
                if clicksWork { open = false }
                head = "Sent = outcome unconfirmed. Check the attached view. Do not repeat one-time actions.\n1. click sent\n"
            }
            guard open else { return ["error": "authorized app has no visible windows. Use apps to select an app."] }
            view += 1
            return ["text": .string(head + "Current view \(view) · window 47440\n- [0] AXWindow \"Open\" [id=open-panel actions=[raise]]\n  - [75] AXButton \"Cancel\" [id=CancelButton actions=[press]]"),
                    "images": [.string(picture)]]
        }
    }

    /// UI-TARS as it answered there: the same click on Cancel, and then that it succeeded.
    final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String]
        private var count = 0
        /// How often the model was asked so far.
        var asked: Int {
            lock.lock(); defer { lock.unlock() }
            return count
        }
        init(_ answers: [String]) { self.answers = answers }
        func next() -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            count += 1
            let said = answers.count > 1 ? answers.removeFirst() : answers[0]
            return ["choices": [["message": ["role": "assistant", "content": .string(said)]]]]
        }
    }

    private func hands(_ dialog: OpenDialog, _ script: Script, pause: Duration = .zero) -> DesktopAgent.Hands {
        DesktopAgent.Hands(cua: { dialog.call($0, $1) }, complete: { _, _ in script.next() }, toolList: { nil }, pause: pause)
    }

    private func job(planned: Bool = true) -> DesktopAgent.Job {
        DesktopAgent.Job(task: "Click the Cancel button in the QuickTime Player Open dialog to close it.", expect: "The Open dialog is closed.",
                         planned: planned, mode: .uiTars, model: AIModel(id: "ui-tars", name: "UI-TARS (local)"))
    }

    /// 9:37 AM: it clicked 1087, 607, the dialog stayed, and it said the dialog was gone.
    @Test func clickThatChangesNothingIsAFailure() async throws {
        let cancel = "Thought: Click Cancel.\nAction: click(point='<point>1087 607</point>')"
        let dialog = OpenDialog(clicksWork: false)
        let answer = await DesktopAgent.work(job(), hands: hands(dialog, Script([cancel, "Thought: Done.\nAction: finished(content='I just clicked the Cancel button. The QuickTime dialog is gone.')"])))
        let text = try #require(answer["text"]?.string)
        #expect(dialog.sent.count == 1)
        #expect(text.contains("That changed nothing in the window") && text.contains("none of its actions changed the window"))
        #expect(text.contains("Count the step as failed") && text.contains("AXButton \"Cancel\""))
    }

    /// The same spot again is not clicked again, and the step ends as not done.
    @Test func sameSpotIsNotClickedAgain() async throws {
        let dialog = OpenDialog(clicksWork: false)
        let nearby = ["Thought: Click Cancel.\nAction: click(point='<point>1087 607</point>')", "Thought: Again.\nAction: click(point='<point>1090 609</point>')"]
        let answer = await DesktopAgent.work(job(), hands: hands(dialog, Script(nearby)))
        #expect(dialog.sent.count == 1)
        #expect(try #require(answer["text"]?.string).contains("kept clicking a spot where clicking changes nothing"))
    }

    /// When the click does close the dialog, the app has no window, and the report says so without a false alarm.
    @Test func clickThatWorksIsNotFlagged() async throws {
        let dialog = OpenDialog(clicksWork: true)
        let answer = await DesktopAgent.work(job(), hands: hands(dialog, Script(["Thought: Click Cancel.\nAction: click(point='<point>1087 607</point>')"])))
        let text = try #require(answer["text"]?.string)
        #expect(dialog.sent.count == 1 && !text.contains("Linda checked") && text.contains("could no longer be seen"))
    }

    // MARK: A job that is stopped, replaced or out of time

    /// A chat's reply, which a job belongs to.
    @MainActor final class Reply {}

    /// Waits until the model was asked that many times and the job has gone on from its answer.
    private func asked(_ script: Script, times: Int = 1) async throws {
        var tries = 0
        while script.asked < times, tries < 500 {
            try await Task.sleep(for: .milliseconds(10))
            tries += 1
        }
        try #require(script.asked >= times)
        try await Task.sleep(for: .milliseconds(50))
    }

    /// Stop during a wait: the look that would follow it is not sent. Any call after Stop starts a new session of
    /// Cua Driver's, and its cursor is back on the screen.
    @Test func nothingIsSentToCuaAfterStop() async throws {
        let dialog = OpenDialog(clicksWork: false), script = Script(["Thought: Let it load.\nAction: wait()"])
        let agent = DesktopAgent(), reply = Reply()
        let step = job(), waiting = hands(dialog, script, pause: .seconds(30))
        let running = Task { await agent.run(step, hands: waiting, owner: reply) }
        try await asked(script)
        // The look before the step and the model's first look.
        let before = dialog.calls
        agent.cancel(owner: reply)
        let answer = await running.value
        #expect(answer["error"]?.string == "Stopped." && before == 2 && dialog.calls == before && !agent.isBusy)
    }

    /// One job at a time: another chat's reply is told that the Mac is taken, and a reply's own next call takes
    /// the place of the job it still had running.
    @Test func aRepliesNextJobTakesThePlaceOfItsFirst() async throws {
        let dialog = OpenDialog(clicksWork: false), slow = Script(["Thought: Let it load.\nAction: wait()"])
        let agent = DesktopAgent(), reply = Reply(), other = Reply()
        let whole = job(planned: false), waiting = hands(dialog, slow, pause: .seconds(30))
        let first = Task { await agent.run(whole, hands: waiting, owner: reply) }
        try await asked(slow)
        #expect(agent.isBusy)
        let quick = hands(dialog, Script(["Thought: Done.\nAction: finished(content='The dialog is still open.')"]))
        let refused = await agent.run(whole, hands: quick, owner: other)
        #expect(refused["error"]?.string == DesktopAgentWire.busy)
        let second = await agent.run(whole, hands: quick, owner: reply)
        #expect(second["text"]?.string?.contains("The dialog is still open.") == true)
        let replaced = await first.value
        #expect(replaced["error"]?.string == DesktopAgentWire.replaced && !agent.isBusy)
    }

    /// A model that never answers doesn't hold the job past its time, and a job whose time ran out says what it did.
    @Test func aJobEndsWhenItsTimeIsUp() async throws {
        let dialog = OpenDialog(clicksWork: false), script = Script(["Thought: Type it.\nAction: type(content='hello')"])
        // Nothing was done yet: the chat's model can do the job itself.
        let silent = DesktopAgent.Hands(cua: { dialog.call($0, $1) }, complete: { _, _ in
            try await Task.sleep(for: .seconds(30))
            return [:]
        }, toolList: { nil }, pause: .zero, limit: .seconds(1))
        let unanswered = await DesktopAgent.work(job(planned: false), hands: silent)
        #expect(unanswered["error"]?.string?.contains("did not answer in time") == true && dialog.sent.isEmpty)
        // One action, then silence: the report says that the time ran out, and lists the action.
        let once = DesktopAgent.Hands(cua: { dialog.call($0, $1) }, complete: { _, _ in
            let said = script.next()
            if script.asked > 1 { try await Task.sleep(for: .seconds(30)) }
            return said
        }, toolList: { nil }, pause: .zero, limit: .seconds(1))
        let late = await DesktopAgent.work(job(planned: false), hands: once)
        let text = try #require(late["text"]?.string)
        #expect(text.contains("Ran out of time") && text.contains("What was done until then") && text.contains("What it did, in order:\n1. "))
        #expect(dialog.sent.count == 1)
    }

    /// Counts from any thread.
    nonisolated final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        @discardableResult func add() -> Int {
            lock.lock(); defer { lock.unlock() }
            value += 1
            return value
        }
    }

    /// A request the server never answered is sent once more; an error the server answered with is not.
    @Test func anUnansweredRequestIsSentOnceMore() async throws {
        let tries = Tally()
        let answer = try await DesktopAgentWire.twice { () async throws -> Int in
            if tries.add() == 1 { throw URLError(.timedOut) }
            return 7
        }
        #expect(answer == 7 && tries.count == 2)
        let refused = Tally(), refusal = APIError(status: 500, message: "No such model")
        await #expect(throws: APIError.self) {
            try await DesktopAgentWire.twice { () async throws -> Int in
                refused.add()
                throw refusal
            }
        }
        #expect(refused.count == 1)
        // What the second try fails with is the answer.
        let down = Tally()
        await #expect(throws: URLError.self) {
            try await DesktopAgentWire.twice { () async throws -> Int in
                down.add()
                throw URLError(.cannotConnectToHost)
            }
        }
        #expect(down.count == 2)
    }

    // MARK: What a model that reads screenshots answers besides its actions

    /// It asks for the person, whom nothing here reaches: the job ends as not done with what it said, and the
    /// model is not taken for one that answers in another form.
    @Test func askingForThePersonEndsTheJob() async throws {
        let dialog = OpenDialog(clicksWork: false)
        let answer = await DesktopAgent.work(job(planned: false), hands: hands(dialog, Script(["Thought: A password is needed.\nAction: call_user()"])))
        let text = try #require(answer["text"]?.string)
        #expect(text.contains("asked for the user's help, so this was not done. It said: A password is needed.") && dialog.sent.isEmpty)
    }

    /// Actions Linda can't send are answered as such and the model goes on. They are not a wrong form, two of
    /// which end the job.
    @Test func actionsThatCantBeSentAreAnswered() async throws {
        let dialog = OpenDialog(clicksWork: false)
        let hover = "Thought: Show the tooltip.\nAction: hover(point='<point>10 20</point>')"
        let script = Script([hover, "Thought: Hold shift.\nAction: press(key='shift')", "Thought: Done.\nAction: finished(content='The dialog is open.')"])
        let answer = await DesktopAgent.work(job(planned: false), hands: hands(dialog, script))
        let text = try #require(answer["text"]?.string)
        #expect(text.contains("The dialog is open.") && script.asked == 3 && dialog.sent.isEmpty)
        // Nothing but such actions ends the job, as not done.
        let stuck = await DesktopAgent.work(job(planned: false), hands: hands(dialog, Script([hover])))
        #expect(stuck["text"]?.string?.contains("kept choosing actions that can't be done on this Mac") == true)
    }

    /// Of two actions in one answer the first is sent, and the model looks again before the next.
    @Test func theFirstOfSeveralActionsIsSent() async throws {
        let dialog = OpenDialog(clicksWork: false)
        let both = "Thought: Click the field and type.\nAction: click(point='<point>1087 607</point>')\nAction: type(content='hello')"
        _ = await DesktopAgent.work(job(planned: false), hands: hands(dialog, Script([both, "Thought: Done.\nAction: finished(content='Typed it.')"])))
        #expect(dialog.sent.count == 1 && dialog.sent.first?[0]?["click"] != nil)
    }

    /// A step that sent nothing leaves the window as it was, and that is no failure ("the box is already checked").
    @Test func aStepThatSentNothingIsNotAFailure() async throws {
        let dialog = OpenDialog(clicksWork: false)
        let answer = await DesktopAgent.work(job(), hands: hands(dialog, Script(["Thought: It is open.\nAction: finished(content='The Open dialog is already on the screen.')"])))
        let text = try #require(answer["text"]?.string)
        #expect(dialog.sent.isEmpty && !text.contains("Count the step as failed") && text.contains("The window now"))
    }

    /// Cua Driver showing a window with pages: typing goes to the next page, a click by position changes nothing.
    nonisolated final class Pages: @unchecked Sendable {
        private let lock = NSLock()
        private var view = 0, page = 1
        private(set) var sent: [JSONValue] = []
        let picture: String
        init(picture: String) { self.picture = picture }

        func call(_ tool: String, _ arguments: JSONValue) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            var head = ""
            if let actions = arguments["actions"]?.array {
                sent.append(.array(actions))
                if actions.contains(where: { $0["type"] != nil }) { page += 1 }
                head = "1. sent\n"
            }
            view += 1
            return ["text": .string(head + "Current view \(view) · window 7\n- [0] AXWindow \"Setup\"\n  - [1] AXStaticText \"Page \(page)\"\n  - [2] AXButton \"Next\""),
                    "images": [.string(picture)]]
        }
    }

    /// A spot where a click changed nothing is only dead on that screen: on the next page the same spot (Next,
    /// page after page) is clicked again.
    @Test func aNewScreenClearsTheDeadSpots() async throws {
        let pages = Pages(picture: OpenDialog(clicksWork: false).picture), next = "Thought: Click Next.\nAction: click(point='<point>600 300</point>')"
        let script = Script([next, "Thought: Fill the field.\nAction: type(content='Linda')", next, "Thought: Done.\nAction: finished(content='On page 2.')"])
        let given = DesktopAgent.Hands(cua: { pages.call($0, $1) }, complete: { _, _ in script.next() }, toolList: { nil }, pause: .zero)
        let answer = await DesktopAgent.work(job(planned: false), hands: given)
        let text = try #require(answer["text"]?.string)
        #expect(pages.sent.count == 3 && pages.sent.last?[0]?["click"] != nil && text.contains("On page 2."))
    }

    // MARK: A model that calls tools

    /// Such a model, played back: each answer is a whole message, and what it was sent is kept.
    nonisolated final class ToolModel: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [JSONValue]
        private(set) var seen: [[JSONValue]] = []
        init(_ answers: [JSONValue]) { self.answers = answers }
        func next(_ messages: [JSONValue]) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            seen.append(messages)
            let message = answers.count > 1 ? answers.removeFirst() : answers[0]
            return ["choices": [["message": message]]]
        }
    }

    /// It is sent the newest view only: one picture, and of older answers how the actions went. Every view
    /// stayed before, each with its picture.
    @Test func olderViewsLeaveTheConversation() async throws {
        func calling(_ arguments: String) -> JSONValue {
            ["role": "assistant", "content": .null, "tool_calls": [["id": "call", "type": "function", "function": ["name": "computer", "arguments": .string(arguments)]]]]
        }
        func pictures(_ messages: [JSONValue]) -> Int {
            messages.filter { message in message["content"]?.array?.contains { $0["type"]?.string == "image_url" } == true }.count
        }
        let look = calling("{}"), click = calling(#"{"view":1,"actions":[{"click":{"row":75}}]}"#)
        let report: JSONValue = ["role": "assistant", "content": "The dialog is still open."]
        let list: JSONValue = ["result": ["tools": [["name": "apps", "inputSchema": ["type": "object"]], ["name": "computer", "inputSchema": ["type": "object"]]]]]
        let dialog = OpenDialog(clicksWork: false), model = ToolModel([look, click, look, report])
        let given = DesktopAgent.Hands(cua: { dialog.call($0, $1) }, complete: { messages, _ in model.next(messages) }, toolList: { list }, pause: .zero)
        let answer = await DesktopAgent.work(DesktopAgent.Job(task: "Close the Open dialog.", model: AIModel(id: "big", name: "Big")), hands: given)
        #expect(answer["text"]?.string?.contains("The dialog is still open.") == true && dialog.sent.count == 1)
        let last = try #require(model.seen.last)
        let results = last.filter { $0["role"]?.string == "tool" }.compactMap { $0["content"]?.string }
        try #require(results.count == 3)
        #expect(pictures(last) == 1 && model.seen.allSatisfy { pictures($0) <= 1 })
        #expect(results[0] == DesktopAgentWire.olderView)
        #expect(results[1].hasPrefix("Sent = outcome unconfirmed") && results[1].hasSuffix("1. click sent\n" + DesktopAgentWire.olderView) && !results[1].contains("AXButton"))
        #expect(results[2].contains("Current view 3") && results[2].contains("AXButton \"Cancel\""))
        // A model that can't see gets no picture at all.
        var blind = AIModel(id: "big", name: "Big")
        blind.vision = false
        let unseen = ToolModel([look, report])
        let other = DesktopAgent.Hands(cua: { dialog.call($0, $1) }, complete: { messages, _ in unseen.next(messages) }, toolList: { list }, pause: .zero)
        _ = await DesktopAgent.work(DesktopAgent.Job(task: "Close the Open dialog.", model: blind), hands: other)
        #expect(unseen.seen.count == 2 && unseen.seen.allSatisfy { pictures($0) == 0 })
    }

    #endif

    /// 8:23 AM and 7:56 AM: made-up keys, a menu in the background, and an app left without a window.
    @Test func backgroundLimitsAreSaid() {
        // "cmd+l" as a key kept Cua Driver busy for two minutes; "cmd+shift+n" was refused. Both are key
        // combinations, which the CuaDriver app's service has, so Linda sends them there as such.
        #expect(CuaCommand.normalized([["key": "cmd+l"]]) == [["keys": ["cmd", "l"]]])
        #expect(CuaCommand.normalized([["shortcut": "cmd+shift+n"]]) == [["keys": ["cmd", "shift", "n"]]])
        #expect(CuaCommand.normalized([["key": "Return"], ["shortcut": "save"], ["click": ["row": 75]]]) == [["key": "enter"], ["shortcut": "save"], ["click": ["row": 75]]])
        // What names no key is still answered by Linda, without keeping Cua Driver busy.
        #expect(CuaWire.refusal(actions: CuaCommand.normalized([["key": "the any key"]]))?.contains("Nothing was sent") == true)
        #expect(CuaWire.refusal(actions: [["hover": [10, 10]]])?.contains("Nothing was sent") == true)
        #expect(CuaWire.refusal(actions: [["menu": ["File", "New Screen Recording"]], ["keys": ["cmd", "n"]], ["place": "left"]]) == nil)
        #expect(CuaWire.refusal(actions: [["place": "somewhere nice"]])?.contains("cua_window needs place") == true)
        #expect(CuaWire.refusal(actions: CuaCommand.normalized([["key": "enter"], ["shortcut": "save"], ["click": ["row": 75]]])) == nil)
        // Cancel by its row closed the dialog; the model then launched QuickTime Player again, about forty times.
        let gone = CuaWire.explained("1/1 OK, 0 unattempted.\n1. click [75] sent\nmissing driver data. Observe again before deciding whether to retry", foreground: false)
        #expect(gone.contains("do not launch it again just to look at it"))
        #expect(CuaWire.explained("no visible window for that process. Call apps to list apps", foreground: true).contains("needs a window"))
        // What an app shows is not a refusal: a window with the word "foreground" in it needs nothing.
        #expect(CuaWire.explained("Row 4 is not in view 2.\nCurrent view 3 · window 9\n- [0] AXStaticText \"Foreground color\"", foreground: false).hasSuffix("\"Foreground color\""))
        // Not a missing permission, so not "isn't ready".
        #expect(CuaWire.explained("query needs accessibility context. Observe again before deciding whether to retry.", foreground: false)
                == "query needs accessibility context. Observe again before deciding whether to retry.")
        #expect(CuaWire.explained("Accessibility permission not granted", foreground: false).contains(CuaWire.setupHint))
        // The model is told the limits, and the planner may act on a listed control itself.
        #expect(CuaTool.guide(withMachine: false).contains("never do that twice") && !CuaTool.guide(withMachine: false, foreground: true).contains("never do that twice"))
        let plan = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true)
        #expect(plan.contains("by its row or name") && plan.contains("needs Foreground"))
    }

    /// 9:45 and 9:47 AM, in the foreground: choosing QuickTime Player was refused over its focus, and a stopped
    /// chat's step kept the next chat out.
    @Test func foregroundChatsOfTheMorning() async {
        #expect(CuaWire.focusRefused("focus refused: bring_to_front: exact window 47440 for pid 26990 was not verified as the frontmost process's focused window"))
        #expect(!CuaWire.focusRefused("no visible window for that process. Call apps to list apps"))
        let plan = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true, foreground: true)
        #expect(plan.contains("cua_menu(path=[\"File\", \"New Screen Recording\"])") && plan.contains("cua_window(place=\"left\")"))
        #expect(DesktopAgentWire.busy.contains("Do not call cua_task again now"))
    }

    /// 9:59 AM, in the foreground: the right menu path was refused because Cua Driver couldn't read QuickTime
    /// Player's Open dialog, and its own advice said the path didn't exist.
    @Test func menuRefusedOverAnUnreadableWindow() {
        let refused = "0/1 OK, 0 unattempted. Check effects before retrying.\n1. menu error: menu_path_unavailable: invoke_menu: target accessibility window is unavailable\nNext: That menu path or option does not exist in the app right now. Read the window to see the exact menu titles, then retry with them.\nCurrent view 2 · window 47925\nwindow_id=47925 pid=26990 size=1023x521 elements=0"
        let told = CuaWire.explained(refused, foreground: true)
        #expect(!told.contains("does not exist in the app right now") && told.contains("The menu path was not the problem"))
        #expect(told.contains("Current view 2 · window 47925"))
        // A path that really isn't there keeps Cua Driver's own advice.
        let missing = "0/1 OK\n1. menu error: menu_path_unavailable: no item \"New Screen Recordin\" in File\n" + CuaWire.menuPathAdvice
        #expect(CuaWire.explained(missing, foreground: true) == missing)
        // The planner is told once, without a rule against it, that acting itself is its to do.
        let plan = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true, foreground: true)
        #expect(plan.contains("both are yours to use") && plan.contains("no reason to hand that same action to UI-TARS"))
        #expect(!plan.contains("The one exception"))
    }
}
