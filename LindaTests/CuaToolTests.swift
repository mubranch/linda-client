import Foundation
import Testing
@testable import Linda

/// The tool Linda puts on the server for Cua Driver, as the model meets it: what it sends to Linda, what it
/// makes of Linda's answers, and what Linda keeps back from a reply the person stopped.
@MainActor
struct CuaToolTests {
    @Test func aPictureNobodyReadsIsNotSent() {
        let answer: JSONValue = ["text": "Current view 3", "images": ["AAAA"]]
        #expect(CuaTool.withoutPictures(answer) == ["text": "Current view 3", "images": []])
        // An error has no pictures and stays as it is.
        #expect(CuaTool.withoutPictures(["error": "No app is chosen."]) == ["error": "No app is chosen."])
        #expect(CuaTool.withoutPictures("text") == "text")
    }

    @Test func theToolSaysWhetherItWantsThePicture() {
        let source = CuaTool.source
        #expect(CuaTool.revision == 9)
        #expect(source.contains(#""pictures": pictures"#))
        #expect(source.contains("pictures=bool(screenshot or image_only)"))
        // Choosing an app, menus, keys, placing a window and a job for the other model never show a picture.
        for call in [#"_ask_linda("apps", {"select": select, "launch": launch}, __event_call__, pictures=False)"#,
                     #"_ask_linda("menu", {"path": path}, __event_call__, pictures=False)"#,
                     #"_ask_linda("keys", {"keys": keys}, __event_call__, pictures=False)"#,
                     #"_ask_linda("window", {"place": place}, __event_call__, pictures=False)"#] {
            #expect(source.contains(call), "\(call)")
        }
    }

    @Test func theToolsOwnWordsMatchWhatLindaDoes() {
        let source = CuaTool.source
        // Nothing after a set in one list is sent, so the example doesn't show a click after one.
        #expect(!source.contains(#"{"set": {"row": 0, "value": "Ada"}}, {"click""#))
        #expect(source.contains(#"[{"type": {"row": 0, "value": "Ada"}}, {"key": "enter"}]"#))
        #expect(source.contains("answers with the controls of its window"))
        #expect(source.contains("answers with the loaded page"))
        for guide in [CuaTool.guide(withMachine: false), CuaTool.guide(withMachine: false, foreground: true)] {
            #expect(guide.contains("the answer to choosing lists the controls of its window"))
        }
        // Where the whole job goes to the other model, the model's own actions are explained as the exception.
        let whole = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: false, screenOnly: true)
        #expect(whole.contains("The rest is only for when you do the job yourself:"))
        let planned = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true)
        #expect(!planned.contains("The rest is only for when you do the job yourself:"))
    }

    @Test func aStoppedReplyIsToldToEnd() {
        #expect(CuaTool.stoppedAnswer.hasPrefix("Nothing was sent"))
        #expect(CuaTool.stoppedAnswer.contains("Do not call any more tools"))
    }

    #if os(macOS)
    /// The tool's Python, as Linda installs it, called the way Open WebUI calls it, with Linda's side faked.
    @Test func pythonToolAnswersAsTheModelShouldReadIt() throws {
        // Not /usr/bin/python3: that runs xcrun, which won't run in the app's sandbox.
        let python = ["/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/Current/bin/python3",
                      "/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let python else {
            Issue.record("python3 is missing")
            return
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "linda-desktop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = folder.appending(path: "tool.py")
        try CuaTool.source.write(to: tool, atomically: true, encoding: .utf8)
        let harness = folder.appending(path: "harness.py")
        try Self.harness.write(to: harness, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", harness.path, tool.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(text)")
    }

    private static let harness = #"""
    import asyncio, importlib.util, sys

    spec = importlib.util.spec_from_file_location("tool", sys.argv[1])
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    tools = tool.Tools()
    sent = []
    failed = []


    def check(name, ok, got=None):
        if not ok:
            failed.append(name)
            print("FAIL", name, repr(got)[:300])


    def linda(answer):
        async def call(event):
            sent.append(event)
            if isinstance(answer, Exception):
                raise answer
            return answer
        return call


    async def main():
        view = {"text": "Current view 4", "images": ["AAAA"]}
        # A look without a screenshot asks for no picture and returns text alone.
        out = await tools.cua_computer(__event_call__=linda(view))
        check("look sends the event", sent[-1]["type"] == "linda:desktop" and sent[-1]["data"]["tool"] == "computer", sent[-1])
        check("look wants no picture", sent[-1]["data"]["pictures"] is False, sent[-1])
        check("look is text", out == "Current view 4", out)
        check("empty arguments are left out", sent[-1]["data"]["arguments"] == {}, sent[-1])
        # With a screenshot the picture comes with the note about the message that follows it.
        out = await tools.cua_computer(screenshot=True, __event_call__=linda(view))
        check("screenshot wants the picture", sent[-1]["data"]["pictures"] is True, sent[-1])
        check("screenshot returns the picture", isinstance(out, list) and out[1] == "AAAA" and "not a new request" in out[0], out)
        out = await tools.cua_computer(image_only=True, __event_call__=linda(view))
        check("image_only returns the picture", isinstance(out, list) and out[1] == "AAAA", out)
        # Choosing an app never returns a picture, whatever Linda sends.
        out = await tools.cua_apps(select=7, __event_call__=linda(view))
        check("choosing is text", out == "Current view 4" and sent[-1]["data"]["pictures"] is False, out)
        check("choosing sends the pid", sent[-1]["data"]["arguments"] == {"select": 7}, sent[-1])
        # Linda didn't answer in time: the model is told what that means, never an empty error.
        out = await tools.cua_computer(__event_call__=linda(asyncio.TimeoutError()))
        check("timeout is explained", out.startswith("Error: Linda did not answer (TimeoutError)") and "do not send it again" in out, out)
        out = await tools.cua_computer(__event_call__=linda(RuntimeError("socket closed")))
        check("failure names the reason", "(socket closed)" in out, out)
        # A window that shows the word "disconnected" is not Linda's connection.
        shown = "Nothing was sent.\nCurrent view 5\n[0] AXStaticText \"Server disconnected\""
        out = await tools.cua_computer(__event_call__=linda({"error": shown}))
        check("the app's own text is passed on", out == "Error: " + shown, out)
        out = await tools.cua_computer(__event_call__=linda({"error": "The Linda app disconnected."}))
        check("a lost connection is said", "closed or lost its connection" in out, out)
        out = await tools.cua_menu(path=["File", "Save"])
        check("no chat from Linda", out.startswith("Error: desktop control did not answer"), out)
        out = await tools.cua_menu(path=["File", "Save"], __event_call__=linda({"text": "Chose File > Save"}))
        check("menu", out == "Chose File > Save" and sent[-1]["data"] == {"tool": "menu", "arguments": {"path": ["File", "Save"]}, "pictures": False}, sent[-1])
        out = await tools.cua_keys(keys=["cmd", "n"], __event_call__=linda({"text": "ok"}))
        check("keys", sent[-1]["data"]["tool"] == "keys" and sent[-1]["data"]["arguments"] == {"keys": ["cmd", "n"]}, sent[-1])
        out = await tools.cua_window(place="left", __event_call__=linda({"text": "ok"}))
        check("window", sent[-1]["data"]["tool"] == "window" and sent[-1]["data"]["arguments"] == {"place": "left"}, sent[-1])
        out = await tools.cua_task(task="Open Notes", __event_call__=linda({"text": "done"}))
        check("task", sent[-1]["data"]["tool"] == "task" and sent[-1]["data"]["arguments"] == {"task": "Open Notes"}, sent[-1])


    asyncio.run(main())
    sys.exit(1 if failed else 0)
    """#
    #endif
}
