import CoreGraphics
import Foundation
import Testing
@testable import Linda

/// Desktop control over one connection (CuaDirect): everything goes to the CuaDriver app's service under the
/// session named Linda, a whole task is one call, and what the model reads of a window is short. The answers
/// played back here are shaped like the ones the service gave on his Mac on 2026-12-24 at 3:05 PM.
@MainActor
struct CuaDirectTests {
    /// The service played back, with what was asked of it, in order.
    nonisolated final class Service: @unchecked Sendable {
        struct Asked: Equatable {
            var tool: String
            var arguments: [String: JSONValue]
        }

        private let lock = NSLock()
        private var log: [Asked] = []
        private var snapshot = 0x139
        /// Whether the small set of tools was asked for anything. It never is.
        private(set) var small = 0
        var apps: JSONValue = ["apps": [["name": "Safari", "pid": 42053, "bundle_id": "com.apple.Safari", "running": true, "active": false],
                                        ["name": "TextEdit", "pid": 0, "bundle_id": "com.apple.TextEdit", "running": false, "active": false]]]
        /// The windows of an app, by its process: what the service lists, one for each time it is asked. The last stays.
        var windows: [Int: [[(id: Int, title: String?)]]] = [:]
        var launched = 48390
        /// What a list of steps answers, one for each list. With none left every step is done.
        var lists: [JSONValue] = []
        /// What reading a window answers, one for each reading. With none left it is the document's list.
        var readings: [JSONValue] = []
        var refusals: [String: String] = [:]
        var picture: String?
        /// What is on this Mac's disk, as far as Linda is told: a path not listed is one it can't look at.
        var disk: [String: Bool] = [:]
        /// A window that closes once a key has been pressed that many times, as a dialog does when it has its file.
        var closes: (window: Int, key: String, presses: Int)?
        private var gone: Set<Int> = []
        /// The skills the request's guide carries. All of them, so that an answer adds none, unless a test says otherwise.
        var told = Set(DesktopSkill.mac.map(\.id))

        var asked: [Asked] { lock.lock(); defer { lock.unlock() }; return log }
        func last(_ tool: String) -> [String: JSONValue]? { asked.last { $0.tool == tool }?.arguments }
        func count(_ tool: String) -> Int { asked.filter { $0.tool == tool }.count }

        var hands: CuaHands {
            CuaHands(tools: { [self] _, _ in lock.withLock { small += 1 }; return ["error": "not asked"] },
                     service: { [self] in service($0, $1) },
                     area: { _ in CGRect(x: 0, y: 33, width: 1512, height: 949) }, own: { (30196, 47878, [47878]) }, settle: .zero,
                     exists: { [self] in disk[$0] }, home: { "/Users/name" }, told: { [self] in told })
        }

        static let tree = """
        - [0] AXWindow "Untitled" [id=_NS:31 actions=[raise]]
          - [1] AXTextArea = "Milk
        Eggs
        Bread" [id=First Text View]
          - [2] AXRuler [actions=[press]]
            - [3] AXRulerMarker [actions=[delete]]
            - [4] AXRulerMarker [actions=[delete]]
            - [5] AXRulerMarker [actions=[delete]]
            - [6] AXRulerMarker [actions=[delete]]
          - AXGroup (Formatting)
            - [7] AXCheckBox (bold) [help="Bold text" actions=[press]]
            - [8] AXButton = "Clear" (text color) [help="Click to choose the text color" actions=[press] custom_actions=["Show color panel"]]
          - [9] AXMenuButton "Edited" (document actions) [enabled=false actions=[press]]
        - [10] AXMenuBar [id=_NS:834 actions=[cancel]] (menus collapsed: closed menus are not read;
        run an item with invoke_menu path)
          - [11] AXMenuBarItem "Apple" [actions=[cancel,press,pick]]
          - [12] AXMenuBarItem "File" [id=_NS:861 actions=[cancel,press,pick]]
        """

        func state(window: Int, title: String = "Untitled", tree: String = Service.tree, extra: [String: JSONValue] = [:]) -> JSONValue {
            snapshot += 1
            var state: [String: JSONValue] = ["app_name": "TextEdit", "window_id": .number(Double(window)), "window_title": .string(title),
                                              "snapshot_id": .string(String(format: "s%08x", snapshot)), "tree_markdown": .string(tree),
                                              "total_element_count": 13, "returned_element_count": 13, "truncated": false]
            for (key, value) in extra { state[key] = value }
            return .object(state)
        }

        private func service(_ tool: String, _ arguments: [String: JSONValue]) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            log.append(Asked(tool: tool, arguments: arguments))
            if let refusal = refusals[tool] { return ["error": .string(refusal), "structured": .null] }
            switch tool {
            case "list_apps": return ["text": "", "structured": apps]
            case "launch_app": return ["text": "", "structured": ["pid": .number(Double(launched)), "name": arguments["name"] ?? .null]]
            case "list_windows":
                let pid = arguments["pid"]?.int ?? 0
                var listed = windows[pid] ?? []
                let now = listed.first ?? []
                if listed.count > 1 { listed.removeFirst() }
                windows[pid] = listed
                return ["text": "", "structured": CuaCommandTests.Desk.listing(now.filter { !gone.contains($0.id) })]
            case "press_key":
                if let closes, arguments["key"]?.string == closes.key, log.filter({ $0.tool == "press_key" && $0.arguments["key"]?.string == closes.key }).count >= closes.presses {
                    gone.insert(closes.window)
                }
                return ["text": "✅ press_key done.", "structured": .null]
            case "get_window_state":
                if gone.contains(arguments["window_id"]?.int ?? 0) { return ["error": "no such window", "structured": .null] }
                let reading = readings.isEmpty ? state(window: arguments["window_id"]?.int ?? 0) : readings.removeFirst()
                return ["text": "", "structured": reading, "images": arguments["include_screenshot"] == true ? .array(picture.map { [.string($0)] } ?? []) : []]
            case "run_steps":
                if !lists.isEmpty { return lists.removeFirst() }
                let steps = (arguments["steps"]?.array ?? []).enumerated().map { index, _ -> JSONValue in
                    ["index": .number(Double(index)), "ok": true, "message": "✅ done."]
                }
                var structured: [String: JSONValue] = ["ok": true, "steps": .array(steps)]
                if arguments["observe"] != nil {
                    structured["observation"] = ["ok": true, "state": state(window: arguments["window_id"]?.int ?? 0)]
                }
                return ["text": "run_steps: ok", "structured": .object(structured)]
            default: return ["text": .string("✅ \(tool) done."), "structured": .null]
            }
        }
    }

    private func run(_ service: Service, _ arguments: [String: JSONValue], tool: String = "computer", foreground: Bool = true, track: inout CuaTrack) async -> JSONValue {
        await CuaDirect.run(tool: tool, arguments: arguments, foreground: foreground, track: &track, hands: service.hands)
    }

    // MARK: A whole task in one call

    /// The note of the speed test: TextEdit is opened, ⌘N makes a document and three lines are typed into it,
    /// in one call, where the other way took a call to list the apps, one to choose, one to look and one for
    /// each thing done. All of it goes to the service under the one session, so Cua Driver draws one cursor
    /// and writes "Linda" under it.
    @Test func aNoteIsOneCall() async {
        let service = Service()
        // TextEdit opens with its Open panel; ⌘N puts a document in front of it.
        service.windows[48390] = [[(49084, "Open")], [(49084, "Open")], [(49092, "Untitled"), (49084, "Open")]]
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "TextEdit"], ["keys": ["cmd", "n"]], ["type": "Milk\nEggs\nBread"]]], track: &track)
        let text = answer["text"]?.string ?? ""
        #expect(text.hasPrefix("3/3 steps done.\n1. app TextEdit done\n2. keys cmd+n done: the window in front is now 49092 \"Untitled\"\n3. type done\nCurrent view 1 · window 49092 \"Untitled\" (TextEdit)\n"))
        #expect(service.asked.map(\.tool) == ["list_apps", "launch_app", "list_windows", "bring_to_front", "list_windows", "hotkey", "list_windows",
                                              "list_windows", "bring_to_front", "run_steps", "list_windows"])
        #expect(service.small == 0 && service.asked.allSatisfy { $0.arguments["session"] == "Linda" })
        #expect(service.last("launch_app")?["name"] == "TextEdit")
        #expect(service.last("hotkey") == ["pid": 48390, "window_id": 49084, "session": "Linda", "keys": ["cmd", "n"], "delivery_mode": "foreground"])
        // The lines go as one text of real keystrokes to the new document, and the same list reads it afterwards.
        let list = service.last("run_steps")
        #expect(list?["window_id"] == 49092 && list?["pid"] == 48390 && list?["observe"] != nil)
        // A short text goes one key at a time: of keys sent at once Calculator took only the first.
        #expect(list?["steps"] == [["type_text": ["text": "Milk\nEggs\nBread", "delivery_mode": "foreground", "delay_ms": 20]]])
        #expect(track.pid == 48390 && track.window == 49092 && track.view == 1 && track.snapshot != nil)
        // No picture was asked for, so none was taken, and nothing looked at the window a second time.
        #expect(service.count("get_window_state") == 0 && answer["images"] == [])
    }

    /// A running app with a window is chosen as it is, and not launched again: launching Safari while it ran
    /// opened a new window in the probe.
    @Test func aRunningAppIsNotLaunchedAgain() async {
        let service = Service()
        service.windows[42053] = [[(49101, "Start Page")]]
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["open": "example.com"]]], track: &track)
        #expect(service.count("launch_app") == 0 && track.pid == 42053)
        // The address is ⌘L, the address and Return, each sent by itself: as one list Safari refused the Return.
        let sent = service.asked.map(\.tool).filter { ["hotkey", "type_text", "press_key", "run_steps"].contains($0) }
        #expect(sent == ["hotkey", "type_text", "press_key"])
        #expect(service.asked.first { $0.tool == "type_text" }?.arguments["text"] == "https://example.com")
        #expect(answer["text"]?.string?.hasPrefix("2/2 steps done.\n1. app safari done\n2. open https://example.com done") == true)
    }

    // MARK: Straight to a file

    /// The long task of 4:03 PM spent three of its five minutes in Mail's dialog for attaching a file: a folder
    /// was attached first, and the path typed after ⌘⇧G went to the little window that takes it and was refused.
    /// One step now does it: ⌘⇧G, the path and Return twice, each sent by itself to the dialog.
    @Test func aFileIsAttachedByItsPath() async {
        let service = Service()
        service.windows[42053] = [[(50032, "Open"), (49977, "Linda research test")]]
        service.readings = [service.state(window: 50032, title: "Open", tree: Self.openPanel)]
        service.closes = (50032, "return", 2)
        service.disk["/Users/name/Documents/Report.docx"] = true
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["file": "~/Documents/Report.docx"]]], track: &track)
        let sent = service.asked.filter { ["hotkey", "type_text", "press_key", "set_value", "run_steps"].contains($0.tool) }
        #expect(sent.map(\.tool) == ["hotkey", "type_text", "press_key", "press_key"])
        #expect(sent.first?.arguments == ["pid": 42053, "window_id": 50032, "session": "Linda", "keys": ["cmd", "shift", "g"], "delivery_mode": "foreground"])
        // "~" is the person's home folder, written out: Linda's own home is its container.
        #expect(sent.dropFirst().first?.arguments["text"] == "/Users/name/Documents/Report.docx" && sent.allSatisfy { $0.arguments["window_id"] == 50032 })
        #expect(answer["text"]?.string?.contains("2. file \"Report.docx\" done, /Users/name/Documents/Report.docx opened or attached: the window in front is now 49977") == true)
        #expect(track.pickers.isEmpty)
    }

    static let openPanel = "- [0] AXSheet (open) [id=open-panel actions=[raise]]\n  - [1] AXButton \"Choose File\" [id=OKButton actions=[press]]\n  - [2] AXRow \"Taxes.pdf\""

    /// The rerun of 4:27 PM: the model gave a folder that is not there. The dialog went to the nearest one that
    /// is and the step said done. Now nothing is pressed for a path that leads nowhere, and the home folder is said.
    @Test func aPathThatLeadsNowhereIsNotTyped() async {
        for (dialog, path, missing) in [(Self.openPanel, "/Users/Shared/Documents/Report.docx", "/Users/Shared/Documents/Report.docx"),
                                        (Self.savePanel, "/Users/Shared/Documents/Report.docx", "/Users/Shared/Documents")] {
            let service = Service()
            service.windows[42053] = [[(50032, "Open"), (49977, "Linda research test")]]
            service.readings = [service.state(window: 50032, title: "Open", tree: dialog)]
            service.disk = ["/Users/Shared/Documents": false, "/Users/Shared/Documents/Report.docx": false]
            var track = CuaTrack()
            let answer = await run(service, ["actions": [["app": "safari"], ["file": .string(path)], ["click": ["name": "Send"]]]], track: &track)
            let error = answer["error"]?.string ?? ""
            #expect(error.contains("nothing was pressed: there is no \(dialog == Self.openPanel ? "file at" : "folder") \(missing)."))
            #expect(error.contains("~/Documents") && error.contains("their home folder is /Users/name") && error.contains("don't pick a file by clicking"))
            #expect(service.count("hotkey") == 0 && service.count("type_text") == 0 && service.count("press_key") == 0 && service.count("run_steps") == 0)
        }
    }

    static let savePanel = "- [0] AXSheet \"save\" [id=save-panel actions=[raise]]\n  - [4] AXTextField \"Save As:\" = \"Document1\" [id=saveAsNameTextField actions=[confirm]]\n  - [8] AXButton \"Save\" [actions=[press]]"

    /// A file that is there is not replaced.
    @Test func aFileThatIsThereIsNotReplaced() async {
        let service = Service()
        service.windows[42053] = [[(49961, "Save"), (49943, "Document1")]]
        service.readings = [service.state(window: 49961, title: "Save", tree: Self.savePanel)]
        service.disk = ["/Users/name/Documents": true, "/Users/name/Documents/Report.docx": true]
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["file": "~/Documents/Report.docx"]]], track: &track)
        #expect(answer["error"]?.string?.contains("/Users/name/Documents/Report.docx is there already, and Linda does not replace a file this way") == true)
        #expect(service.count("hotkey") == 0 && service.count("press_key") == 0)
    }

    /// A dialog that is still there afterwards took nothing (a path this Mac would not let Linda check). The
    /// step fails, Linda closes the dialog so that nothing is chosen in it by hand, and what follows is not sent.
    @Test func aDialogThatStaysOpenIsAFailureAndIsClosed() async {
        let service = Service()
        service.windows[42053] = [[(50032, "Open"), (49977, "Linda research test")]]
        service.readings = [service.state(window: 50032, title: "Open", tree: Self.openPanel), service.state(window: 50032, title: "Open", tree: Self.openPanel)]
        service.closes = (50032, "escape", 1)
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["file": "/Users/name/Documents/Report.docx"], ["click": ["name": "Send"]]]], track: &track)
        let error = answer["error"]?.string ?? ""
        #expect(error.contains("1/3 steps done") && error.contains("2. file \"Report.docx\" error: the dialog did not take /Users/name/Documents/Report.docx, and nothing was opened or attached. Linda closed the dialog."))
        #expect(service.asked.filter { $0.tool == "press_key" }.compactMap { $0.arguments["key"]?.string } == ["return", "return", "escape"])
        #expect(service.count("run_steps") == 0 && track.pickers.isEmpty)
    }

    /// In an open dialog a file is chosen by its path alone. The rerun of 4:27 PM ended with a click at a point
    /// of the dialog and one on "Choose File", which attached a file of his that was not the test's.
    @Test func noFileIsPickedByHandInAnOpenDialog() async {
        for action: JSONValue in [["click": ["point": [330, 190]]], ["click": ["name": "Choose File"]], ["double_click": ["name": "Taxes.pdf"]], ["key": "return"]] {
            let service = Service()
            service.windows[42053] = [[(50032, "Open"), (49977, "Linda research test")]]
            service.readings = [service.state(window: 50032, title: "Open", tree: Self.openPanel)]
            var track = CuaTrack()
            _ = await run(service, ["actions": [["app": "safari"]]], track: &track)
            #expect(track.pickers == [50032])
            let answer = await run(service, ["actions": [action]], track: &track)
            #expect(answer["error"]?.string?.contains("there Linda chooses a file only by its path") == true)
            #expect(service.count("run_steps") == 0)
        }
        #expect(!CuaDirect.picks(.init(tool: "click", arguments: ["name": "Cancel"], said: "")) && !CuaDirect.picks(.init(tool: "press_key", arguments: ["key": "escape"], said: "")))
    }

    // MARK: Without a dialog, and the notes on apps

    /// A file handed to Mail is a new message with the file attached: no attach dialog, where the long task
    /// of 4:03 PM spent three of its five minutes. The steps after it go to the message's window.
    @Test func aFileIsHandedToAnApp() async {
        let service = Service()
        service.apps = ["apps": [["name": "Mail", "pid": 42053, "bundle_id": "com.apple.mail", "running": true, "active": false]]]
        service.launched = 42053
        service.windows[42053] = [[(50297, "All Inboxes")], [(50297, "All Inboxes")], [(50341, "New Message"), (50297, "All Inboxes")]]
        service.disk["/Users/name/Documents/Report.docx"] = true
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "Mail", "open": "~/Documents/Report.docx"], ["type": ["name": "To:", "value": "a@example.com"]]]], track: &track)
        #expect(service.last("launch_app") == ["name": "Mail", "urls": ["/Users/name/Documents/Report.docx"], "session": "Linda"])
        #expect(answer["text"]?.string?.contains("1. app Mail with \"Report.docx\" done: the window in front is now 50341 \"New Message\"") == true)
        #expect(service.last("run_steps")?["window_id"] == 50341)
    }

    /// A file that is not there is handed to no app, and a web address is a step of its own.
    @Test func aFileThatIsNotThereIsHandedToNoApp() async {
        let service = Service()
        service.disk["/Users/Shared/Documents/Report.docx"] = false
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "Mail", "open": "/Users/Shared/Documents/Report.docx"]]], track: &track)
        #expect(answer["error"]?.string?.contains("nothing was opened: there is no file at /Users/Shared/Documents/Report.docx.") == true)
        #expect(service.count("launch_app") == 0)
        #expect(CuaStep.parse(["app": "Safari", "open": "https://example.com"]).step == nil)
        #expect(CuaStep.parse(["app": "Mail", "open": "mailto:a@example.com"]).step == .openIn(app: "Mail", target: "mailto:a@example.com"))
    }

    /// An app's notes come with the answer of the call that first chooses it, once in a reply, and not at all
    /// where the request's guide carries them already.
    @Test func anAppsNotesComeOnceWithTheAnswer() async {
        let service = Service()
        service.windows[42053] = [[(49101, "Start Page")]]
        service.told = []
        var track = CuaTrack()
        let first = await run(service, ["actions": [["app": "Safari"]]], track: &track)
        #expect(first["text"]?.string?.contains("Notes for Safari, from what worked on this Mac before (given once):") == true)
        let second = await run(service, ["actions": [["app": "Safari"]]], track: &track)
        #expect(second["text"]?.string?.contains("Notes for Safari") == false)
        service.told = ["safari"]
        var fresh = CuaTrack()
        let told = await run(service, ["actions": [["app": "Safari"]]], track: &fresh)
        #expect(told["text"]?.string?.contains("Notes for Safari") == false)
    }

    /// The notes a task's words call for go with its request; the other apps' are only named.
    @Test func aTaskGetsTheNotesItsWordsCallFor() {
        let long = "Do some quick research on the web. Then open Microsoft Word, write a research document and save it in the Documents folder. Then open Mail and email that document as an attachment."
        #expect(DesktopSkill.matching(long).map(\.id) == ["files", "mail", "word", "safari"])
        #expect(DesktopSkill.matching("What is the capital of Peru?").isEmpty)
        #expect(DesktopSkill.matching("Use Calculator to work out 1234 times 56").map(\.id) == ["calculator"])
        let guide = DesktopSkill.guide(for: "Use Calculator to work out 1234 times 56")
        #expect(guide.contains("Calculator:\n- Type the whole sum") && guide.contains("Linda has such notes for Mail, Microsoft Word, Safari too"))
        #expect(!guide.contains("Attach Files"))
        #expect(DesktopSkill.guide(for: "Hello").hasPrefix("Linda has such notes for Mail, Microsoft Word, Safari, Calculator too"))
        #expect(DesktopSkill.about(app: "Microsoft Word")?.id == "word" && DesktopSkill.about(app: "com.apple.mail")?.id == "mail" && DesktopSkill.about(app: "Finder") == nil)
        // Every step a note shows is one Linda takes.
        for skill in DesktopSkill.mac {
            let steps = skill.text.matches(of: /\{"(?:app|keys|key|type|click|menu|file|open|expect)": (?:"[^"]*"|\[[^\]]*\]|\{[^}]*\})(?:, "open": "[^"]*")?\}/).map { String($0.0) }
            #expect(!steps.isEmpty)
            for step in steps {
                guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(step.utf8)) else { Issue.record("not JSON: \(step)"); continue }
                #expect(CuaStep.parse(json).step != nil, "\(skill.id): \(step)")
            }
        }
    }

    /// To save, the folder is gone to and the name is put into the dialog's own field, read anew for its row.
    @Test func aFileIsSavedByFolderAndName() async {
        let service = Service()
        service.windows[42053] = [[(49961, "Save"), (49943, "Document1")]]
        let sheet = Self.savePanel
        let again = service.state(window: 49961, title: "Save", tree: sheet.replacingOccurrences(of: "[4]", with: "[6]"))
        service.readings = [service.state(window: 49961, title: "Save", tree: sheet), again]
        service.closes = (49961, "return", 2)
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["file": "~/Documents/Linda research.docx"]]], track: &track)
        let sent = service.asked.filter { ["hotkey", "type_text", "press_key", "set_value"].contains($0.tool) }
        #expect(sent.map(\.tool) == ["hotkey", "type_text", "press_key", "set_value", "press_key"])
        #expect(service.last("type_text")?["text"] == "/Users/name/Documents")
        #expect(service.last("set_value") == ["pid": 42053, "window_id": 49961, "session": "Linda", "value": "Linda research.docx",
                                              "element_token": .string("\(again["snapshot_id"]?.string ?? ""):6")])
        // The answer says where it was saved, for the step that attaches it later.
        #expect(answer["text"]?.string?.contains("done, saved as /Users/name/Documents/Linda research.docx") == true)
    }

    /// With no such dialog in front nothing is pressed: ⌘⇧G means something else in a document.
    @Test func aFileNeedsItsDialog() async {
        let service = Service()
        service.windows[42053] = [[(49101, "Untitled")]]
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["file": "/Users/name/Documents/Report.docx"]]], track: &track)
        #expect(answer["error"]?.string?.contains("no open or save dialog is in front") == true)
        #expect(service.count("hotkey") == 0 && service.count("type_text") == 0 && service.count("press_key") == 0)
        #expect(CuaStep.parse(["file": "Report.docx"]).step == nil && CuaStep.parse(["file": ["path": "/tmp/a.txt"]]).step == .file("/tmp/a.txt"))
    }

    // MARK: Numbers

    /// The Calculator task of 3:54 PM waited for "69104" while the display said "69,104", and the list stopped
    /// there. A wait for a number is Linda's own look at the window, with the signs between thousands left out.
    @Test func aNumberIsTheSameWithOrWithoutItsCommas() async {
        #expect(CuaDirect.plainNumbers("= 69,104 and 1,234,567 but 3,14 and 12,3456") == "= 69104 and 1234567 but 3,14 and 12,3456")
        #expect(CuaDirect.longNumber("69,104") && CuaDirect.longNumber("Total 69104") && !CuaDirect.longNumber("Page 12") && !CuaDirect.longNumber("Saved"))
        let service = Service()
        service.windows[42053] = [[(49775, "Calculator")]]
        let display = "- [0] AXWindow \"Calculator\"\n  - AXStaticText = \"69,104\" (Edit field)"
        service.readings = [service.state(window: 49775, title: "Calculator", tree: display)]
        var track = CuaTrack()
        let answer = await run(service, ["actions": [["app": "safari"], ["expect": "69104"]]], track: &track)
        #expect(answer["text"]?.string?.hasPrefix("2/2 steps done.\n1. app safari done\n2. expect \"69104\" done") == true)
        #expect(service.count("run_steps") == 0)
        // What never shows is said after three seconds, and a text without a number is still Cua Driver's to wait for.
        let missing = await run(service, ["actions": [["app": "safari"], ["expect": "70000"]]], track: &track)
        #expect(missing["error"]?.string?.contains("2. expect \"70000\" error: the window did not show it within 3 seconds.") == true)
        _ = await run(service, ["actions": [["app": "safari"], ["expect": "Saved"]]], track: &track)
        #expect(service.last("run_steps")?["steps"] == [["expect": ["text": "Saved", "timeout_ms": 3000]]])
    }

    /// The model's own tools for the apps, a menu command, a key combination and a window's place go the same way.
    @Test func theOtherToolsUseTheSameConnection() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        var track = CuaTrack()
        let listed = await run(service, [:], tool: "apps", track: &track)
        #expect(listed["text"]?.string?.hasPrefix("Running apps: Safari (pid 42053).") == true)
        let chosen = await run(service, ["launch": "TextEdit"], tool: "apps", track: &track)
        #expect(chosen["text"]?.string?.contains("Current view 1 · window 49092") == true && track.pid == 48390)
        let menu = await run(service, ["path": ["Format", "Make Plain Text"]], tool: "menu", track: &track)
        #expect(menu["text"]?.string?.hasPrefix("1/1 steps done.\n1. menu Format › Make Plain Text done") == true)
        #expect(service.last("invoke_menu")?["path"] == ["Format", "Make Plain Text"] && service.last("invoke_menu")?["window_id"] == 49092)
        let stopped = await run(service, ["path": ["Format"]], tool: "menu", track: &track)
        #expect(stopped["error"]?.string == CuaRouter.menuOnly(["Format"]) && service.count("invoke_menu") == 1)
        _ = await run(service, ["place": "left"], tool: "window", track: &track)
        #expect(service.last("set_window_frame")?["width"] == 756)
        #expect(service.small == 0)
    }

    // MARK: Rows, names and points

    /// A row is a number of the last view of the same window: it goes as the service's token for it. Once the
    /// call has changed the window, a row of the old view is not sent anywhere.
    @Test func rowsBelongToTheViewTheyCameFrom() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        var track = CuaTrack(pid: 48390)
        _ = await run(service, [:], track: &track)
        let snapshot = track.snapshot ?? ""
        #expect(track.view == 1 && track.window == 49092 && !snapshot.isEmpty)
        _ = await run(service, ["view": 1, "actions": [["click": ["row": 7]], ["type": ["name": "Search", "value": "milk"]], ["key": "enter"]]], track: &track)
        // What names its control goes to that control; the key after it follows where the click put the focus.
        #expect(service.last("run_steps")?["steps"] == [["click": ["element_token": .string("\(snapshot):7"), "delivery_mode": "background"]],
                                                         ["type_text": ["name": "Search", "text": "milk", "delivery_mode": "background"]],
                                                         ["press_key": ["key": "enter", "delivery_mode": "background"]]])
        // ⌘N opens a window, and row 7 of the old one is not clicked in it.
        service.windows[48390] = [[(49092, "Untitled")], [(49200, "Untitled 2"), (49092, "Untitled")]]
        let lists = service.count("run_steps")
        let refused = await run(service, ["actions": [["keys": ["cmd", "n"]], ["click": ["row": 7]]]], track: &track)
        #expect(refused["error"]?.string?.hasPrefix("1/2 steps done; stopped at the one that failed, and what follows it was not sent.\n1. keys cmd+n done: the window in front is now 49200 \"Untitled 2\"\n2. click row 7 error: " + CuaDirect.rowsMoved) == true)
        #expect(service.count("run_steps") == lists)
        // The error shows the new window, so the next call can go by it.
        #expect(refused["error"]?.string?.contains("Current view 3 · window 49200") == true && track.window == 49200)
    }

    /// The window the model was shown is gone when its next call comes: nothing goes to another one in its place.
    @Test func nothingGoesToAWindowTheModelNeverSaw() async {
        let service = Service()
        service.windows[48390] = [[(49300, "Save")]]
        var track = CuaTrack(pid: 48390, window: 49092, snapshot: "s0000013b", view: 4)
        let answer = await run(service, ["actions": [["type": "Bread"]]], track: &track)
        #expect(answer["error"]?.string?.contains("the window you were shown (49092) is no longer there") == true)
        #expect(service.count("run_steps") == 0 && answer["error"]?.string?.contains("Current view 5 · window 49300") == true)
    }

    /// A click at a point needs a picture of that window to be a point of.
    @Test func aPointNeedsAPicture() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        var track = CuaTrack(pid: 48390, window: 49092, snapshot: "s0000013b", view: 1)
        let refused = await run(service, ["actions": [["click": ["point": [40, 60]]]]], track: &track)
        #expect(refused["error"]?.string?.contains(CuaDirect.noPicture) == true && service.count("run_steps") == 0)
        track.pictureWidth = 1280
        track.pictureHeight = 800
        _ = await run(service, ["actions": [["click": ["point": [40, 60]]]]], track: &track)
        #expect(service.last("run_steps")?["steps"] == [["click": ["x": 40, "y": 60, "coordinate_space": ["width": 1280, "height": 800], "delivery_mode": "foreground"]]])
    }

    // MARK: What went wrong

    /// The list stops at the step that failed: the answer is an error that says which steps were done, what
    /// the service said of the one that wasn't, and what the window shows now.
    @Test func aFailedStepStopsTheList() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        service.lists = [["error": "run_steps: 1/2 steps ok", "structured": ["ok": false, "failed_step": 1, "steps": [
            ["index": 0, "ok": true, "message": "✅ Inserted 4 char(s)."],
            ["index": 1, "ok": false, "message": "No element named \"Send\" in window 49092."]]]]]
        var track = CuaTrack(pid: 48390)
        let answer = await run(service, ["actions": [["type": "Milk"], ["click": ["name": "Send"]], ["key": "enter"]]], foreground: false, track: &track)
        let error = answer["error"]?.string ?? ""
        #expect(error.hasPrefix("1/3 steps done; stopped at the one that failed, and what follows it was not sent.\n1. type done\n2. click \"Send\" error: No element named \"Send\" in window 49092."))
        #expect(error.contains("\nCurrent view 1 · window 49092") && service.count("get_window_state") == 1)
    }

    @Test func whatIsNoStepIsSaidBeforeAnythingIsSent() async {
        let service = Service()
        var track = CuaTrack(pid: 48390, window: 49092)
        let unknown = await run(service, ["actions": [["type": "Milk"], ["wiggle": 3]]], track: &track)
        #expect(unknown["error"]?.string?.hasPrefix("Nothing was sent. Step 2: \"wiggle\" is no action.") == true)
        let many = await run(service, ["actions": .array(Array(repeating: ["key": "enter"], count: CuaDirect.most + 1))], track: &track)
        #expect(many["error"]?.string?.hasPrefix("Nothing was sent. One call takes up to \(CuaDirect.most) steps") == true, "\(many)")
        let words = await run(service, ["actions": "press enter"], track: &track)
        #expect(words["error"]?.string == "Nothing was sent. " + CuaRouter.usage("actions"))
        #expect(service.asked.isEmpty)
        // With no app chosen the first step that needs one says so.
        var none = CuaTrack()
        let early = await run(service, ["actions": [["type": "Milk"]]], track: &none)
        #expect(early["error"]?.string?.contains(CuaRouter.noApp) == true)
    }

    // MARK: What the model reads

    /// The service's list of a window, made short: ids, help texts and the actions a control takes are left
    /// out, a ruler's markers are one line, the menu bar is dropped, and what says a control is off stays.
    @Test func aWindowsListIsShort() {
        let brief = CuaDirect.brief(Service.tree)
        #expect(brief == """
        - [0] AXWindow "Untitled"
         - [1] AXTextArea = "Milk
        Eggs
        Bread"
         - [2] AXRuler
          - [3–6] AXRulerMarker ×4
         - AXGroup (Formatting)
          - [7] AXCheckBox (bold)
          - [8] AXButton = "Clear" (text color)
         - [9] AXMenuButton "Edited" (document actions) [enabled=false]
        """)
        // A long list stops with how to find the rest.
        let long = (0..<400).map { "- [\($0)] AXStaticText = \"Line number \($0) of the page\"" }.joined(separator: "\n")
        let cut = CuaDirect.brief(long, limit: 1000)
        #expect(cut.count < 1200 && cut.contains("more lines are not shown") && cut.contains("query="))
    }

    /// After an action the model gets what changed, and the whole list again when rows came or went, since
    /// that moves the numbers of the rows after them.
    @Test func afterAnActionOnlyWhatChangedIsShown() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        var track = CuaTrack(pid: 48390, window: 49092, snapshot: "s0000013b", view: 1)
        let changed = service.state(window: 49092, extra: ["since_status": "diff", "diff_counts": ["added": 0, "changed": 1, "removed": 0],
                                                         "tree_diff": "since s0000013b: 0 added, 1 changed, 0 removed. Use element_tokens s0000013c:N.\n~ [1] AXTextArea = \"Milk\nButter\" [id=First Text View]"])
        service.lists = [["text": "", "structured": ["ok": true, "steps": [["index": 0, "ok": true, "message": "✅"]], "observation": ["ok": true, "state": changed]]]]
        let answer = await run(service, ["actions": [["type": "\nButter"]]], track: &track)
        #expect(answer["text"]?.string == "1/1 steps done.\n1. type done\nCurrent view 2 · window 49092 \"Untitled\" (TextEdit)\nWhat changed in the window (the other rows are as they were):\n~ [1] AXTextArea = \"Milk\nButter\"")
        #expect(track.snapshot == changed["snapshot_id"]?.string && service.count("get_window_state") == 0)
        // A row was added: the list is read whole.
        let grown = service.state(window: 49092, extra: ["since_status": "diff", "diff_counts": ["added": 1, "changed": 0, "removed": 0], "tree_diff": "since …\n+ [3] AXButton \"New\""])
        service.lists = [["text": "", "structured": ["ok": true, "steps": [["index": 0, "ok": true, "message": "✅"]], "observation": ["ok": true, "state": grown]]]]
        let whole = await run(service, ["actions": [["key": "tab"]]], track: &track)
        #expect(whole["text"]?.string?.contains("- [0] AXWindow \"Untitled\"") == true && service.count("get_window_state") == 1)
        #expect(service.last("get_window_state")?["since"] == nil && service.last("get_window_state")?["include_screenshot"] == false)
    }

    /// A picture is taken only when one is asked for; a query lists only what matches.
    @Test func aPictureOnlyWhenAsked() async {
        let service = Service()
        service.windows[48390] = [[(49092, "Untitled")]]
        var track = CuaTrack(pid: 48390)
        _ = await run(service, ["query": "Bread|Milk"], track: &track)
        #expect(service.last("get_window_state")?["include_screenshot"] == false && service.last("get_window_state")?["query"] == "Bread|Milk")
        _ = await run(service, ["screenshot": true], track: &track)
        #expect(service.last("get_window_state")?["include_screenshot"] == true && service.last("get_window_state")?["screenshot_format"] == "jpeg")
        // The model that works from pictures asks the way it always did, and reads the view's first line.
        let looked = await run(service, ["format": "jpeg", "max_width": 1024], track: &track)
        #expect(service.last("get_window_state")?["max_image_dimension"] == 1024)
        #expect(DesktopAgentWire.view(in: looked["text"]?.string ?? "") == 3)
    }

    // MARK: The steps as the models write them

    @Test func stepsAsTheModelsWriteThem() {
        #expect(CuaStep.parse(["app": "TextEdit"]).step == .app(name: "TextEdit", pid: nil))
        #expect(CuaStep.parse(["app": 42053]).step == .app(name: nil, pid: 42053))
        #expect(CuaStep.parse(["launch": ["name": "Notes"]]).step == .app(name: "Notes", pid: nil))
        #expect(CuaStep.parse(["keys": "cmd+n"]).step == .command(.keys(["cmd", "n"])))
        #expect(CuaStep.parse(["shortcut": "save"]).step == .command(.keys(["cmd", "s"])))
        #expect(CuaStep.parse(["menu": "File > Save"]).step == .command(.menu(["File", "Save"])))
        func input(_ action: JSONValue) -> CuaStep.Input? {
            if case .input(let input) = CuaStep.parse(action).step { return input }
            return nil
        }
        // Calculator, 3:43 PM: its button "1" was taken for row 1, and "*" is no key Cua Driver knows by name.
        #expect(input(["click": ["name": "1"]])?.row == nil && input(["click": ["name": "1"]])?.arguments["name"] == "1")
        #expect(input(["click": "[3]"])?.row == 3 && input(["click": 3])?.row == 3)
        #expect(input(["keys": ["*"]])?.tool == "type_text" && input(["keys": ["*"]])?.arguments["text"] == "*")
        #expect(input(["key": "="])?.tool == "type_text")
        #expect(CuaStep.parse(["keys": ["n"]]).step == .command(.keys(["n"])))
        #expect(input(["type": "hello"])?.arguments == ["text": "hello"] && input(["insert": "hello"])?.aimed == false)
        #expect(input(["type": ["row": 3, "value": "hello"]])?.row == 3 && input(["type": [3, "hello"]])?.arguments == ["text": "hello"])
        #expect(input(["type": ["value": "hello"]])?.aimed == false)
        #expect(input(["click": "Save"])?.arguments == ["name": "Save"] && input(["click": "[4]"])?.row == 4 && input(["click": 4])?.row == 4)
        #expect(input(["right_click": ["point": [10, 20]]])?.arguments == ["x": 10, "y": 20, "button": "right"])
        #expect(input(["double_click": ["name": "Report"]])?.arguments == ["name": "Report", "count": 2])
        #expect(input(["set": ["name": "City", "value": "Lima"]])?.tool == "set_value" && input(["set": ["point": [1, 2], "value": "x"]]) == nil)
        #expect(input(["scroll": ["x": 5, "y": 6, "direction": "down", "amount": 3]])?.arguments == ["x": 5, "y": 6, "direction": "down", "amount": 3])
        #expect(input(["scroll": ["direction": "up"]])?.arguments == ["direction": "up", "amount": 3])
        #expect(input(["drag": [1, 2, 3, 4]])?.arguments == ["from_x": 1, "from_y": 2, "to_x": 3, "to_y": 4])
        #expect(input(["expect": "Saved"])?.tool == "" && CuaStep.parse(["click": ["nothing": true]]).refusal != nil)
    }
}
