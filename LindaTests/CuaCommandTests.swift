import CoreGraphics
import Foundation
#if os(macOS)
import AppKit
#endif
import Testing
@testable import Linda

/// What Linda asks of the CuaDriver app's service beside Cua Driver's small set of tools: menu commands, key
/// combinations, a place for a window, the front, and clicks by position in the foreground. His chats of
/// 2026-12-24, 10:07 to 10:20 AM, got none of it done: the foreground ran inside Linda's sandbox.
@MainActor
struct CuaCommandTests {
    /// Cua Driver's two sets of tools played back, with what was asked of each, in order.
    nonisolated final class Desk: @unchecked Sendable {
        struct Asked: Equatable {
            var set: String, tool: String
            var arguments: [String: JSONValue]
        }

        private let lock = NSLock()
        private var log: [Asked] = []
        private var view = 0
        private var escapes = 0
        /// What the service refuses, by tool.
        var refusals: [String: String] = [:]
        /// The window of the chosen app, and its picture when a look returns one.
        var pid = 30684, window = 48018
        var picture: String?
        /// The app's windows as the service lists them.
        var listed: JSONValue = ["windows": [["window_id": 48018, "pid": 30684, "layer": 0, "is_on_screen": true, "z_index": 4,
                                              "bounds": ["x": 65, "y": 33, "width": 1447, "height": 949]]]]
        /// What the service lists after that, one for each time it is asked. The last one stays.
        var listings: [JSONValue] = []
        var own: (pid: Int, main: Int?, ordinary: Set<Int>) = (30196, 47878, [47878])
        var windowsLine = ""
        /// Whether a view carries the line with window_id, pid and size. Cua Driver leaves it out of most.
        var header = true
        /// Windows the small tools can't read (a closed one, a panel), and how many looks that name no window
        /// find theirs gone: Cua Driver answers "missing driver data" for each.
        var unreadable: Set<Int> = [], goneLooks = 0
        /// A menu of the chosen app is open on the screen, whether a menu command leaves one open, and how many
        /// presses of Escape it takes to close.
        var menuOpen = false, menuOpens = false, escapesNeeded = 1
        var isBrowser = true
        /// Whether the chosen app is the one at the front.
        var atFront = true
        /// What the small set of tools refuses, and what only its `computer` does.
        var toolsRefusal: String?, computerRefusal: String?

        var asked: [Asked] { lock.lock(); defer { lock.unlock() }; return log }
        func asked(_ set: String) -> [Asked] { asked.filter { $0.set == set } }
        func last(_ tool: String) -> [String: JSONValue]? { asked.last { $0.tool == tool }?.arguments }
        /// How often a tool was asked for.
        func count(_ tool: String) -> Int { asked.filter { $0.tool == tool }.count }

        /// Windows as the service lists them, the frontmost first, each with its title when it has one.
        static func listing(_ windows: [(id: Int, title: String?)]) -> JSONValue {
            let listed = windows.enumerated().map { place, window -> JSONValue in
                var one: [String: JSONValue] = ["window_id": .number(Double(window.id)), "pid": 30684, "layer": 0, "is_on_screen": true,
                                                "z_index": .number(Double(windows.count - place)),
                                                "bounds": ["x": 65, "y": 33, "width": 1447, "height": 949]]
                if let title = window.title { one["title"] = .string(title) }
                return .object(one)
            }
            return ["windows": .array(listed)]
        }

        var hands: CuaHands {
            CuaHands(tools: { [self] in tools($0, $1) }, service: { [self] in service($0, $1) },
                     area: { _ in CGRect(x: 0, y: 33, width: 1512, height: 949) }, own: { [self] in own }, settle: .zero,
                     menuOpen: { [self] _ in lock.withLock { menuOpen } }, browser: { [self] _ in isBrowser },
                     isFront: { [self] _ in lock.withLock { atFront } })
        }

        private func tools(_ tool: String, _ arguments: [String: JSONValue]) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            log.append(Asked(set: "tools", tool: tool, arguments: arguments))
            if let toolsRefusal { return ["error": .string(toolsRefusal)] }
            if tool == "computer", let computerRefusal { return ["error": .string(computerRefusal)] }
            if tool == "apps" {
                return arguments["select"] != nil || arguments["launch"] != nil
                    ? ["text": .string("Selected Safari (pid \(pid)). Observe it with computer({})."), "images": []]
                    : ["text": "Apps:\n- Safari (pid 30684) windows: 48018\n- Linda (pid 30196) windows: 47878", "images": []]
            }
            let sent = arguments["actions"]?.array.map { "\($0.count)/\($0.count) OK, 0 unattempted. Check effects before retrying.\nOutcome unconfirmed. Do not repeat one-time actions.\n1. click [70] sent\n" } ?? ""
            if let asked = arguments["window"]?.int, unreadable.contains(asked) {
                return ["error": .string(sent + "missing driver data. Observe again before deciding whether to retry.")]
            }
            if arguments["window"] == nil, goneLooks > 0 {
                goneLooks -= 1
                return ["error": .string(sent + "missing driver data. Observe again before deciding whether to retry.")]
            }
            view += 1
            // Cua Driver goes on showing the window it was last asked for.
            if !header, let asked = arguments["window"]?.int { window = asked }
            let shown = arguments["window"]?.int ?? window
            var head = arguments["actions"]?.array.map { "\($0.count)/\($0.count) OK, 0 unattempted.\n" } ?? ""
            if !windowsLine.isEmpty { head += windowsLine + "\n" }
            return ["text": .string(head + "Current view \(view) · window \(shown)\n" + (header ? "window_id=\(shown) pid=\(pid) size=1024x672 elements=2\n" : "") + "- [0] AXWindow \"Start Page\"\n  - [1] AXTextField \"Address\""),
                    "images": picture.map { [.string($0)] } ?? []]
        }

        private func service(_ tool: String, _ arguments: [String: JSONValue]) -> JSONValue {
            lock.lock(); defer { lock.unlock() }
            log.append(Asked(set: "service", tool: tool, arguments: arguments))
            if let refusal = refusals[tool] { return ["error": .string(refusal), "structured": .null] }
            if tool == "list_windows" {
                if !listings.isEmpty { listed = listings.removeFirst() }
                return ["text": "", "structured": listed]
            }
            if tool == "invoke_menu", menuOpens { menuOpen = true }
            if tool == "press_key", arguments["key"] == "escape" {
                escapes += 1
                if escapes >= escapesNeeded { (menuOpen, escapes) = (false, 0) }
            }
            return ["text": .string("✅ \(tool) done."), "structured": .null]
        }
    }

    private func run(_ desk: Desk, _ tool: String, _ arguments: [String: JSONValue], foreground: Bool, track: inout CuaTrack) async -> JSONValue {
        await CuaRouter.run(tool: tool, arguments: arguments, foreground: foreground, track: &track, hands: desk.hands)
    }

    #if os(macOS)
    private static func jpeg(width: Int, height: Int) -> String {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return "data:image/jpeg;base64," + image.representation(using: .jpeg, properties: [:])!.base64EncodedString()
    }
    #endif

    // MARK: What the models write

    @Test func keyCombinationsAsTheModelsWriteThem() {
        #expect(CuaCommand.combination(["cmd", "n"]) == ["cmd", "n"])
        #expect(CuaCommand.combination("cmd+shift+n") == ["cmd", "shift", "n"])
        #expect(CuaCommand.combination("Command-N") == ["cmd", "n"])
        #expect(CuaCommand.combination("⌘N") == ["cmd", "n"])
        #expect(CuaCommand.combination("⌃⌘N") == ["ctrl", "cmd", "n"])
        #expect(CuaCommand.combination(["Ctrl", "Alt", "Delete"]) == ["ctrl", "option", "delete"])
        #expect(CuaCommand.combination("cmd -") == ["cmd", "-"])
        // No key, or more than one, is no combination.
        #expect(CuaCommand.combination("cmd+shift") == nil && CuaCommand.combination("hello world") == nil && CuaCommand.combination(nil) == nil)
        #expect(CuaCommand.path(["File", " New Screen Recording "]) == ["File", "New Screen Recording"])
        #expect(CuaCommand.path("Window > Move & Resize > Left") == ["Window", "Move & Resize", "Left"])
        #expect(CuaCommand.path([]) == nil && CuaCommand.path(nil) == nil)
        // A list of one element that holds the whole combination, or the whole path, is read as the text it is.
        #expect(CuaCommand.combination(["cmd+n"]) == ["cmd", "n"] && CuaCommand.combination(["⌘⇧N"]) == ["cmd", "shift", "n"])
        #expect(CuaCommand.combination(["f5"]) == ["f5"] && CuaCommand.combination(["cmd"]) == nil)
        #expect(CuaCommand.path(["File > Save"]) == ["File", "Save"] && CuaCommand.path(["File › Save"]) == ["File", "Save"])
        #expect(CuaCommand.path("File -> Save") == ["File", "Save"] && CuaCommand.path(["Format -> Font -> Bold"]) == ["Format", "Font", "Bold"])
    }

    /// An action is known by the name of its key, whatever else the model put beside it: a dictionary has no
    /// first key, so an action with a second one went to the service or to Cua Driver's own tools by chance.
    @Test func anActionIsKnownByItsName() {
        #expect(CuaCommand.command(for: ["keys": ["cmd", "n"], "note": "a new window"], foreground: false) == .keys(["cmd", "n"]))
        #expect(CuaCommand.command(for: ["a": 1, "b": 2, "c": 3, "menu": ["File", "Save"]], foreground: false) == .menu(["File", "Save"]))
        #expect(CuaCommand.command(for: ["keys": ["cmd+n"]], foreground: false) == .keys(["cmd", "n"]))
        #expect(CuaCommand.command(for: ["menu": ["File > Save"]], foreground: false) == .menu(["File", "Save"]))
        // A click by row and what is no action are Cua Driver's own tools' to answer.
        #expect(CuaCommand.command(for: ["click": ["row": 2]], foreground: true) == nil && CuaCommand.command(for: "open k2.com", foreground: true) == nil)
    }

    /// `actions` came as one action by itself, and as words. One action is done; what is neither is said, where
    /// it used to be answered with a look at the window, which reads as done.
    @Test func actionsThatAreNoListAreReadOrRefused() async {
        #expect(CuaCommand.list(nil) == [] && CuaCommand.list(JSONValue.null) == [] && CuaCommand.list([]) == [])
        #expect(CuaCommand.list(["keys": ["cmd", "n"]]) == [["keys": ["cmd", "n"]]])
        #expect(CuaCommand.list("[{\"key\": \"enter\"}]") == [["key": "enter"]] && CuaCommand.list("{\"key\": \"enter\"}") == [["key": "enter"]])
        #expect(CuaCommand.list("press enter") == nil && CuaCommand.list(3) == nil && CuaCommand.list(true) == nil)

        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        _ = await run(desk, "computer", ["view": 1, "actions": ["keys": ["cmd", "n"]]], foreground: false, track: &track)
        #expect(desk.last("hotkey")?["keys"] == ["cmd", "n"])
        let asked = desk.asked.count
        let refused = await run(desk, "computer", ["view": 1, "actions": "press enter"], foreground: false, track: &track)
        #expect(refused["error"]?.string == "Nothing was sent. " + CuaRouter.usage("actions") && desk.asked.count == asked)
    }

    /// Muse-Glimmer at 10:18 AM wrote each action as a string of JSON, and Cua Driver sent nothing.
    @Test func actionsWrittenAsStringsAreRead() {
        #expect(CuaCommand.normalized(["{\"click\": {\"row\": 4}}", ["key": "ESC"]]) == [["click": ["row": 4]], ["key": "escape"]])
        #expect(CuaCommand.normalized(["{\"menu\": [\"File\", \"Save\"]}"]) == [["menu": ["File", "Save"]]])
        #expect(CuaCommand.normalized([["hotkey": "cmd+t"], ["shortcut": "new_tab"], ["shortcut": "Select_All"]])
                == [["keys": ["cmd", "t"]], ["keys": ["cmd", "t"]], ["shortcut": "select_all"]])
        // What is no action stays as it is, for Cua Driver to refuse.
        #expect(CuaCommand.normalized(["click the button"]) == ["click the button"])
    }

    @Test func aPlaceIsAFrameOnTheScreen() {
        let area = CGRect(x: 0, y: 33, width: 1512, height: 949)
        #expect(CuaCommand.Place("Left half")?.frame(in: area) == CGRect(x: 0, y: 33, width: 756, height: 949))
        #expect(CuaCommand.Place("right")?.frame(in: area) == CGRect(x: 756, y: 33, width: 756, height: 949))
        #expect(CuaCommand.Place("maximize")?.frame(in: area) == area)
        #expect(CuaCommand.Place("bottom")?.frame(in: area) == CGRect(x: 0, y: 507, width: 1512, height: 475))
        #expect(CuaCommand.Place("the moon") == nil)
        // An odd width leaves no gap between the halves.
        let odd = CGRect(x: 0, y: 25, width: 1513, height: 900)
        #expect(CuaCommand.Place.left.frame(in: odd).maxX == CuaCommand.Place.right.frame(in: odd).minX && CuaCommand.Place.right.frame(in: odd).maxX == 1513)
    }

    @Test func whatCuaDriversAnswersName() {
        #expect(CuaCommand.selected("Selected Safari (pid 30684). Observe it with computer({}).") == 30684)
        #expect(CuaCommand.selected("Apps:\n- Safari (pid 30684)") == nil)
        let viewed = CuaCommand.viewed("Current view 2 · window 47925\nwindow_id=47925 pid=26990 size=1023x521 elements=0")
        #expect(viewed?.window == 47925 && viewed?.pid == 26990 && viewed?.width == 1023 && viewed?.height == 521)
        // The frontmost ordinary window or dialog; never the window-sharing indicator or a panel above the screen.
        let listed: JSONValue = ["windows": [
            ["window_id": 1, "layer": 25, "is_on_screen": true, "z_index": 9], ["window_id": 2, "layer": 0, "is_on_screen": true, "z_index": 3],
            ["window_id": 3, "layer": 8, "is_on_screen": true, "z_index": 5, "bounds": ["x": 348, "y": 159, "width": 880, "height": 448]],
            ["window_id": 4, "layer": 0, "is_on_screen": false, "z_index": 7], ["window_id": 5, "layer": 0, "is_on_screen": true, "z_index": 8, "kind": "window_sharing_indicator"]]]
        #expect(CuaCommand.window(in: listed, last: nil)?.id == 3 && CuaCommand.window(in: listed, last: nil)?.bounds.width == 880)
        // The window the model was shown, and none when that one is gone: the frontmost may be one it never saw.
        #expect(CuaCommand.window(in: listed, last: 2)?.id == 2 && CuaCommand.window(in: listed, last: 4) == nil)
        #expect(CuaCommand.window(in: listed, last: nil, among: [2])?.id == 2 && CuaCommand.window(in: ["windows": []], last: nil) == nil)
        // All of them, the frontmost first, and in a line for the model.
        #expect(CuaCommand.windows(in: listed).map(\.id) == [3, 2] && CuaCommand.windows(in: listed, among: [2]).map(\.id) == [2])
        let two = [CuaCommand.Window(id: 48031, bounds: .zero, title: "K2 - Wikipedia"), CuaCommand.Window(id: 48020, bounds: .zero, title: nil)]
        #expect(CuaCommand.listing(two) == "48031 \"K2 - Wikipedia\", 48020" && CuaCommand.listing(two, titles: false) == "48031, 48020")
        // Cua Driver's count of a list, with the actions that Linda kept for the next call.
        #expect(CuaCommand.counted("2/2 OK, 0 unattempted.\nCurrent view 3", waiting: 1) == "2/3 OK, 1 unattempted.\nCurrent view 3")
        #expect(CuaCommand.counted("Row 4 is not in view 2.", waiting: 1) == "Row 4 is not in view 2.")
    }

    // MARK: 10:07 and 10:10 AM: a menu command, and a window on each half of the screen

    /// The menu path went to cua_computer as an argument of its own five times, which the server drops. As a tool
    /// of its own it reaches the CuaDriver app, for the chosen app's window, in the foreground with the app in front.
    @Test func aMenuCommandGoesToTheServiceInTheForeground() async {
        let desk = Desk()
        var track = CuaTrack()
        let chosen = await run(desk, "apps", ["select": 30684, "focus": true], foreground: true, track: &track)
        #expect(chosen["text"]?.string?.contains("It is at the front now.") == true && track.pid == 30684)
        #expect(desk.asked("tools").first?.arguments == ["select": 30684])
        #expect(desk.last("bring_to_front") == ["pid": 30684, "window_id": 48018, "session": "Linda"])

        let answer = await run(desk, "menu", ["path": ["File", "New Screen Recording"]], foreground: true, track: &track)
        #expect(desk.last("invoke_menu") == ["pid": 30684, "window_id": 48018, "session": "Linda", "path": ["File", "New Screen Recording"], "delivery_mode": "foreground"])
        let text = answer["text"]?.string ?? ""
        // The first view was the one that came with the choice of the app.
        #expect(text.hasPrefix("1/1 OK, 0 unattempted.\n1. menu File › New Screen Recording done") && text.contains("Current view 2 · window 48018"))
        // The app is brought to the front again before the command, in case the person went elsewhere meanwhile.
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "bring_to_front", "list_windows", "bring_to_front", "invoke_menu"])
        #expect(track.window == 48018)
    }

    /// In the background the same command is tried without the front. What macOS keeps from an app behind the
    /// person's windows comes back as needing Foreground, without the service's advice for other clients.
    @Test func aMenuCommandInTheBackgroundIsTriedAndSaysWhatItNeeds() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684)
        _ = await run(desk, "menu", ["path": "File > New Screen Recording"], foreground: false, track: &track)
        #expect(desk.last("invoke_menu")?["delivery_mode"] == "background" && desk.last("invoke_menu")?["path"] == ["File", "New Screen Recording"])
        #expect(!desk.asked("service").contains { $0.tool == "bring_to_front" })

        desk.refusals["invoke_menu"] = "background_unavailable: invoke_menu: path segment 2 is disabled. invoke_menu does not activate a background app: macOS keeps this menu item unavailable while the app is behind the user's window. If the user allows it, call bring_to_front for this window first, then invoke_menu, or send the app's keyboard shortcut with press_key and delivery_mode:\"foreground\"."
        let refused = await run(desk, "menu", ["path": ["File", "New Screen Recording"]], foreground: false, track: &track)
        let error = refused["error"]?.string ?? ""
        #expect(error.hasPrefix("0/1 OK, 0 unattempted.\n1. menu File › New Screen Recording error: background_unavailable: invoke_menu: path segment 2 is disabled."))
        #expect(error.contains("needs Foreground") && !error.contains("press_key") && error.contains("Current view"))
        // In the foreground the service's words are kept as they are.
        #expect(CuaWire.serviceRefusal(desk.refusals["invoke_menu"]!, foreground: true) == desk.refusals["invoke_menu"])
    }

    /// "Move linda to the left half of the screen, and open safari and move it to the right half."
    /// His third long run: two Safari windows, the model looked at the empty one and pressed ⌘W, and the tabs of
    /// the other one closed, because Linda only knew a view's window from a line most views don't have.
    @Test func commandsGoToTheWindowTheModelLooksAt() async {
        #expect(CuaCommand.shown("1/1 OK, 0 unattempted.\nCurrent view 20 · window 48657\n- [0] AXWindow \"Start Page\"") == 48657)
        #expect(CuaCommand.shown("- [3] AXStaticText = \"Current view 2 · window 7\"") == nil)
        let desk = Desk()
        desk.header = false
        desk.listed = Desk.listing([(48670, "K2 - Wikipedia"), (48657, "Start Page")])
        var track = CuaTrack(pid: 30684)
        _ = await run(desk, "computer", ["window": 48657], foreground: true, track: &track)
        #expect(track.window == 48657)
        _ = await run(desk, "window", ["place": "left"], foreground: true, track: &track)
        #expect(desk.last("set_window_frame")?["window_id"]?.int == 48657 && track.window == 48657)
        _ = await run(desk, "keys", ["keys": ["cmd", "w"]], foreground: true, track: &track)
        #expect(desk.last("bring_to_front")?["window_id"]?.int == 48657 && desk.last("hotkey")?["window_id"]?.int == 48657)
    }

    /// His fourth long run: a click on New Document closed TextEdit's Open window, Cua Driver found the window
    /// gone when it read it again, and the model was told that TextEdit had no window, with the new document open.
    @Test func aClickThatClosesItsWindowShowsTheNextOne() async {
        let desk = Desk()
        desk.header = false
        desk.listed = Desk.listing([(48767, "Untitled")])
        desk.goneLooks = 2
        var track = CuaTrack(pid: 30684, window: 48761)
        let answer = await run(desk, "computer", ["view": 15, "actions": [["click": ["row": 70]]]], foreground: true, track: &track)
        let text = answer["text"]?.string ?? ""
        #expect(answer["error"] == nil && text.hasPrefix("1/1 OK") && text.contains("1. click [70] sent"))
        #expect(text.contains(CuaRouter.nextWindow) && text.contains("· window 48767") && !text.contains("missing driver data") && !text.contains("has no window"))
        #expect(track.window == 48767)
        // A look by itself that finds its window gone shows the one in front as well.
        desk.goneLooks = 1
        let look = await run(desk, "computer", [:], foreground: true, track: &track)
        #expect(look["text"]?.string?.hasPrefix(CuaRouter.nextWindow) == true)
        // With no window left, the answer says so as before.
        desk.listed = Desk.listing([])
        desk.goneLooks = 1
        let none = await run(desk, "computer", [:], foreground: true, track: &track)
        #expect(none["error"]?.string?.contains(CuaWire.windowGoneHint) == true)
    }

    /// TextEdit's Table panel is a window the small tools don't read; the model was told the app had no window.
    @Test func aPanelThatCantBeReadIsSaidToBeOne() async {
        let desk = Desk()
        desk.header = false
        desk.listed = Desk.listing([(48767, "Untitled")])
        desk.unreadable = [48780]
        var track = CuaTrack(pid: 30684, window: 48767)
        let answer = await run(desk, "computer", ["window": 48780], foreground: true, track: &track)
        #expect(answer["error"]?.string == CuaRouter.cantShow(48780, others: [CuaCommand.Window(id: 48767, bounds: CGRect(x: 65, y: 33, width: 1447, height: 949), title: "Untitled")]))
        #expect(answer["error"]?.string?.contains("48767") == true && answer["error"]?.string?.contains("has no window now") == false)
        #expect(track.window == 48767)
    }

    @Test func aWindowIsPutOnAHalfOfTheScreen() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        let answer = await run(desk, "window", ["place": "right"], foreground: true, track: &track)
        #expect(desk.last("set_window_frame") == ["pid": 30684, "window_id": 48018, "session": "Linda", "x": 756, "y": 33, "width": 756, "height": 949])
        #expect(answer["text"]?.string?.contains("1. window on the right half of the screen done") == true)
        // Placing a window needs no front.
        #expect(!desk.asked("service").contains { $0.tool == "bring_to_front" })
        #expect((await run(desk, "window", ["place": "over there"], foreground: true, track: &track))["error"]?.string?.contains("cua_window needs place") == true)
    }

    /// Linda's green border and Stop bar are windows of Linda too, and Cua Driver showed the Stop bar for the chat.
    @Test func lindasOwnWindowIsItsMainOne() async {
        let desk = Desk()
        desk.pid = 30196
        desk.window = 47990
        desk.windowsLine = "Windows: {\"47878\":\"Linda\",\"47990\":\"\",\"47991\":\"\"}"
        desk.listed = ["windows": [["window_id": 47991, "layer": 25, "is_on_screen": true, "z_index": 9, "bounds": ["x": 0, "y": 0, "width": 1512, "height": 982]],
                                   ["window_id": 47990, "layer": 0, "is_on_screen": true, "z_index": 8, "bounds": ["x": 378, "y": 33, "width": 820, "height": 64]],
                                   ["window_id": 47878, "layer": 0, "is_on_screen": true, "z_index": 2, "bounds": ["x": 65, "y": 33, "width": 1447, "height": 949]]]]
        var track = CuaTrack(pid: 30196)
        let look = await run(desk, "computer", [:], foreground: false, track: &track)
        #expect(desk.last("computer") == ["format": "jpeg", "window": 47878])
        #expect(look["text"]?.string?.contains("Windows: {\"47878\":\"Linda\"}") == true && track.window == 47878)
        _ = await run(desk, "window", ["place": "left"], foreground: false, track: &track)
        #expect(desk.last("set_window_frame")?["window_id"] == 47878 && desk.last("set_window_frame")?["width"] == 756 && desk.last("set_window_frame")?["x"] == 0)
        // Another app's windows are left as Cua Driver lists them.
        var other = CuaTrack(pid: 30684)
        desk.pid = 30684
        #expect((await run(desk, "computer", [:], foreground: false, track: &other))["text"]?.string?.contains("47990") == true)
        #expect(desk.last("computer") == ["format": "jpeg"])
    }

    // MARK: Key combinations and what goes where

    @Test func keyCombinationsGoToTheService() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        // As a tool of its own, as an action, and as the made-up key of the morning's chats.
        _ = await run(desk, "keys", ["keys": ["cmd", "l"]], foreground: true, track: &track)
        #expect(desk.last("hotkey") == ["pid": 30684, "window_id": 48018, "session": "Linda", "keys": ["cmd", "l"], "delivery_mode": "foreground"])
        _ = await run(desk, "computer", ["view": 1, "actions": ["{\"key\": \"cmd+shift+n\"}"]], foreground: false, track: &track)
        #expect(desk.last("hotkey")?["keys"] == ["cmd", "shift", "n"] && desk.last("hotkey")?["delivery_mode"] == "background")
        // One key that Cua Driver's small set doesn't have is pressed there too.
        _ = await run(desk, "computer", ["view": 2, "actions": [["key": "F5"]]], foreground: false, track: &track)
        #expect(desk.last("press_key")?["key"] == "f5")
        // One it has stays with Cua Driver's own tools, with the view it belongs to.
        let before = desk.asked("service").count
        _ = await run(desk, "computer", ["view": 3, "actions": [["key": "enter"], ["click": ["row": 1]]]], foreground: true, track: &track)
        #expect(desk.asked("service").count == before && desk.last("computer") == ["format": "jpeg", "view": 3, "actions": [["key": "enter"], ["click": ["row": 1]]]])
        #expect((await run(desk, "keys", ["keys": "cmd+shift"], foreground: true, track: &track))["error"]?.string?.contains("cua_keys needs one key") == true)
    }

    @Test func aCallDoesOneKindOfThingAndSaysWhatWaits() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        let first = await run(desk, "computer", ["view": 1, "actions": [["menu": ["File", "New Window"]], ["keys": ["cmd", "l"]], ["type": ["row": 1, "value": "reddit.com"]], ["key": "enter"]]],
                              foreground: false, track: &track)
        // The windows are listed again after the menu command, which could have opened or closed one.
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "invoke_menu", "list_windows", "hotkey"])
        // The count is of the whole list the model sent.
        #expect(first["text"]?.string?.hasPrefix("2/4 OK, 2 unattempted.\n") == true)
        #expect(first["text"]?.string?.contains("\nThe last 2 of your 4 actions were " + CuaRouter.apart + "\nCurrent view") == true)
        #expect(!desk.asked("tools").contains { $0.arguments["actions"] != nil })
        let second = await run(desk, "computer", ["view": 1, "actions": [["type": ["row": 1, "value": "reddit.com"]], ["key": "enter"], ["place": "right"]]], foreground: false, track: &track)
        #expect(desk.last("computer")?["actions"] == [["type": ["row": 1, "value": "reddit.com"]], ["key": "enter"]])
        // What waits is said first, before Cua Driver's own count (which Linda puts right) and the window's list.
        #expect(second["text"]?.string?.hasPrefix("The last 1 of your 3 actions were " + CuaRouter.apart + "\n2/3 OK, 1 unattempted.\nCurrent view") == true)
        #expect(!desk.asked("service").contains { $0.tool == "set_window_frame" })
        // A command that fails stops the ones after it, and the answer is an error with the window as it is.
        desk.refusals["invoke_menu"] = "menu_path_unavailable: no item \"New Windo\" in File"
        let failed = await run(desk, "computer", ["view": 2, "actions": [["menu": ["File", "New Windo"]], ["keys": ["cmd", "l"]]]], foreground: false, track: &track)
        #expect(failed["error"]?.string?.hasPrefix("0/2 OK, 1 unattempted.\n1. menu File › New Windo error: menu_path_unavailable") == true)
        #expect(failed["error"]?.string?.contains("Current view") == true)
    }

    @Test func nothingIsAskedWithoutAnAppOrAWindow() async {
        let desk = Desk()
        var track = CuaTrack()
        #expect((await run(desk, "menu", ["path": ["File", "Save"]], foreground: true, track: &track))["error"]?.string == CuaRouter.noApp)
        #expect(desk.asked.isEmpty)
        track.pid = 26990
        desk.listed = ["windows": []]
        #expect((await run(desk, "keys", ["keys": ["cmd", "n"]], foreground: true, track: &track))["error"]?.string == CuaRouter.noWindow)
        #expect(desk.asked("service").map(\.tool) == ["list_windows"])
    }

    // MARK: 11:53 AM: the long test (three mountains from Wikipedia into a table in TextEdit)

    /// A path that names only a menu opens it and leaves it open, and TextEdit answered nothing behind it for the
    /// rest of the reply. Linda sends no such path.
    @Test func aMenuPathThatStopsAtTheMenuIsNotSent() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        let refused = await run(desk, "menu", ["path": ["Format"]], foreground: true, track: &track)
        #expect(refused["error"]?.string?.hasPrefix("Nothing was sent. [\"Format\"] names a menu, not a command in it.") == true)
        let inList = await run(desk, "computer", ["view": 1, "actions": [["menu": "Format"]]], foreground: true, track: &track)
        #expect(inList["error"]?.string?.contains("names a menu, not a command") == true)
        #expect(desk.asked.isEmpty)
    }

    /// A longer path can stop at a submenu just the same. Cua Driver calls it done; Linda sees the menu still on
    /// the screen, closes it, and says what the path was.
    @Test func aMenuLeftOpenIsClosedAndSaid() async {
        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        desk.menuOpens = true
        let closed = await run(desk, "menu", ["path": ["Format", "Font"]], foreground: true, track: &track)
        #expect(closed["error"]?.string?.contains("1. menu Format › Font error: " + CuaRouter.menuClosedHint) == true)
        #expect(desk.last("press_key") == ["pid": 30684, "window_id": 48018, "key": "escape", "delivery_mode": "foreground", "session": "Linda"])
        #expect(closed["error"]?.string?.contains("Current view") == true && desk.count("press_key") == 1 && !desk.menuOpen)

        // A path that stopped at a submenu leaves the menu it is in open behind it: Escape is pressed once more.
        desk.escapesNeeded = 2
        let nested = await run(desk, "menu", ["path": ["Format", "Font", "Kern"]], foreground: true, track: &track)
        #expect(nested["error"]?.string?.contains(CuaRouter.menuClosedHint) == true && desk.count("press_key") == 3 && !desk.menuOpen)

        // A menu that was on the screen before the command is not one the command left open: nothing is closed.
        desk.menuOpens = false
        desk.menuOpen = true
        let before = await run(desk, "menu", ["path": ["Format", "Font", "Bold"]], foreground: true, track: &track)
        #expect(before["text"]?.string?.hasPrefix("1/1 OK, 0 unattempted.") == true && desk.count("press_key") == 3)

        // When Escape doesn't close it, the app answers nothing: no look is sent after it, and the model is told to stop.
        desk.menuOpen = false
        desk.menuOpens = true
        desk.escapesNeeded = .max
        let looks = desk.asked("tools").count
        let stuck = await run(desk, "menu", ["path": ["Format", "Font"]], foreground: true, track: &track)
        #expect(stuck["error"]?.string?.contains(CuaRouter.menuStuckHint) == true && desk.asked("tools").count == looks)
        #expect(desk.count("press_key") == 5)

        // A call that Cua Driver never answered says why when a menu is what holds the app up.
        desk.toolsRefusal = "Cua Driver didn't answer in 30 seconds. " + CuaWire.timeoutHint
        let late = await run(desk, "computer", [:], foreground: true, track: &track)
        #expect(late["error"]?.string?.hasSuffix(CuaRouter.menuStuckHint) == true)
        desk.menuOpen = false
        #expect((await run(desk, "computer", [:], foreground: true, track: &track))["error"]?.string?.hasSuffix(CuaWire.timeoutHint) == true)
    }

    /// Three addresses took fifty steps: setting the address field's text gives it no keyboard, so the Enter after
    /// it went to the page. An address is one action that Linda does with ⌘L, the typed address and Return.
    @Test func anAddressIsOpenedInTheBrowsersWindow() async {
        #expect(CuaCommand.address("en.wikipedia.org/wiki/K2") == "https://en.wikipedia.org/wiki/K2")
        #expect(CuaCommand.address(["url": " http://localhost:3000/a?b=1 "]) == "http://localhost:3000/a?b=1")
        for wrong: JSONValue in ["", "mount everest height", "https://a.com\nhttps://b.com", "file:///etc/hosts", "javascript:alert(1)", ["row": 3]] {
            #expect(CuaCommand.address(wrong) == nil)
        }
        #expect(CuaCommand.normalized([["navigate": "k2.com"]]) == [["open": "k2.com"]])

        let desk = Desk()
        var track = CuaTrack(pid: 30684, window: 48018)
        let answer = await run(desk, "computer", ["view": 3, "actions": [["open": "https://en.wikipedia.org/wiki/K2"], ["expect": "K2"]]], foreground: true, track: &track)
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "bring_to_front", "hotkey", "type_text", "press_key"])
        #expect(desk.last("hotkey") == ["pid": 30684, "window_id": 48018, "session": "Linda", "keys": ["cmd", "l"], "delivery_mode": "foreground"])
        #expect(desk.last("type_text") == ["pid": 30684, "window_id": 48018, "session": "Linda", "text": "https://en.wikipedia.org/wiki/K2", "delivery_mode": "foreground"])
        #expect(desk.last("press_key") == ["pid": 30684, "window_id": 48018, "session": "Linda", "key": "return", "delivery_mode": "foreground"])
        let text = answer["text"]?.string ?? ""
        #expect(text.hasPrefix("1/2 OK, 1 unattempted.\n1. open https://en.wikipedia.org/wiki/K2 done") && text.contains("The last 1 of your 2 actions were not attempted"))
        // Nothing of the three was handed to Cua Driver's own tools as an action.
        #expect(!desk.asked("tools").contains { $0.arguments["actions"] != nil })

        // Something that is no address is not typed anywhere, and neither is an address into an app that is no browser.
        let words = await run(desk, "computer", ["view": 4, "actions": [["open": "mount everest height"]]], foreground: true, track: &track)
        #expect(words["error"]?.string == "Nothing was sent. " + CuaRouter.usage("open"))
        desk.isBrowser = false
        let sent = desk.asked("service").count
        let other = await run(desk, "computer", ["view": 4, "actions": [["open": "k2.com"]]], foreground: true, track: &track)
        #expect(other["error"]?.string?.contains("1. open https://k2.com error: " + CuaRouter.noBrowser) == true)
        #expect(desk.asked("service").dropFirst(sent).map(\.tool) == ["list_windows", "bring_to_front"])
        #expect(DesktopTool.cuaActions(tool: "computer", arguments: ["view": 1, "actions": [["open": "en.wikipedia.org/wiki/K2"]]]).map(\.text) == ["Opened https://en.wikipedia.org/wiki/K2"])
    }

    /// What is typed into the address field is an address and nothing else: a word alone would be searched for
    /// or, in another app, typed into the person's text.
    @Test func whatAnAddressIsAndHowItIsAskedFor() {
        // A name with a dot is asked for with TLS; this Mac and four numbers are asked as they answer.
        #expect(CuaCommand.address("example.com") == "https://example.com")
        #expect(CuaCommand.address("example.com:8080/x") == "https://example.com:8080/x")
        #expect(CuaCommand.address("localhost:3000/a") == "http://localhost:3000/a")
        #expect(CuaCommand.address("localhost") == "http://localhost" && CuaCommand.address("127.0.0.1:8080") == "http://127.0.0.1:8080")
        #expect(CuaCommand.address("192.168.1.20/admin") == "http://192.168.1.20/admin")
        // A colon or a "://" after the host is the page's own, and an address with its scheme is taken as given.
        #expect(CuaCommand.address("en.wikipedia.org/wiki/Category:Mountains") == "https://en.wikipedia.org/wiki/Category:Mountains")
        #expect(CuaCommand.address("example.com/?next=https://a.example/b") == "https://example.com/?next=https://a.example/b")
        #expect(CuaCommand.address("https://[::1]:8080/") == "https://[::1]:8080/")
        // A word alone, another scheme, a port that is no number and numbers that are no host are no address.
        for wrong: JSONValue in ["back", "TextEdit", "javascript:alert(1)", "example.com:port/x", "localhost:", "1.5", "300.1.1.1",
                                 "someone@example.com", "mailto:someone@example.com", "ftp://example.com/file", "/wiki/K2"] {
            #expect(CuaCommand.address(wrong) == nil)
        }
    }

    /// In the foreground the keys of an address go to whichever app is at the front. When that is no longer the
    /// browser (the person went to another app), nothing is typed: it would land in their own window.
    @Test func anAddressIsNotTypedIntoAnotherAppAtTheFront() async {
        let desk = Desk()
        desk.atFront = false
        var track = CuaTrack(pid: 30684, window: 48018)
        let answer = await run(desk, "computer", ["view": 1, "actions": [["open": "k2.com"]]], foreground: true, track: &track)
        #expect(answer["error"]?.string?.hasPrefix("0/1 OK, 0 unattempted.\n1. open https://k2.com error: " + CuaRouter.notFront + "\nCurrent view") == true)
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "bring_to_front"])
        // In the background nothing is typed at the front, so which app is there is not asked.
        let behind = await run(desk, "computer", ["view": 1, "actions": [["open": "k2.com"]]], foreground: false, track: &track)
        #expect(behind["text"]?.string?.hasPrefix("1/1 OK, 0 unattempted.") == true && desk.last("type_text")?["delivery_mode"] == "background")
    }

    /// The page an address loads shows in its window's title, so Linda waits for the title instead of a fixed
    /// time, and what the model asked to read of the page goes with the look.
    @Test func anOpenedPageIsWaitedForByItsWindowsTitle() async {
        let loading = [Desk.listing([(48018, "Start Page")]), Desk.listing([(48018, "Start Page")]),
                       Desk.listing([(48018, "K2 - Wikipedia")]), Desk.listing([(48018, "K2 - Wikipedia")])]
        let desk = Desk()
        desk.listings = loading
        var track = CuaTrack(pid: 30684, window: 48018)
        let answer = await run(desk, "computer", ["view": 1, "query": "height", "actions": [["open": "en.wikipedia.org/wiki/K2"]]], foreground: true, track: &track)
        #expect(answer["text"]?.string?.hasPrefix("1/1 OK, 0 unattempted.\n1. open https://en.wikipedia.org/wiki/K2 done: the page loaded (titled \"K2 - Wikipedia\").\nCurrent view 1") == true)
        // Asked for until the new title was the same twice in a row, and no longer.
        #expect(desk.count("list_windows") == 4)
        #expect(desk.last("computer") == ["format": "jpeg", "query": "height"])

        // A title that stays says nothing of the page: the caution is kept, after sixteen askings.
        let still = Desk()
        still.listed = Desk.listing([(48018, "Start Page")])
        var other = CuaTrack(pid: 30684, window: 48018)
        let same = await run(still, "computer", ["view": 1, "actions": [["open": "k2.com"]]], foreground: true, track: &other)
        #expect(same["text"]?.string?.contains("done: the address was typed into the address field and Return was pressed.") == true)
        #expect(still.count("list_windows") == 17)

        // A page's title is the page's own words, so an error, which is read for what went wrong, leaves it out.
        let third = Desk()
        third.listings = loading
        third.refusals["set_window_frame"] = "window_not_resizable"
        var last = CuaTrack(pid: 30684, window: 48018)
        let failed = await run(third, "computer", ["view": 1, "actions": [["open": "en.wikipedia.org/wiki/K2"], ["place": "left"]]], foreground: true, track: &last)
        #expect(failed["error"]?.string?.hasPrefix("1/2 OK, 0 unattempted.\n1. open https://en.wikipedia.org/wiki/K2 done: the page loaded.\n2. window on the left half of the screen error: window_not_resizable") == true)
        #expect(failed["error"]?.string?.contains("K2 - Wikipedia") == false)
    }

    /// ⌘N opens a window, and an address after it in the same list was written for the window before it.
    @Test func aListStopsWhenTheAppsWindowsChange() async {
        let desk = Desk()
        desk.listings = [Desk.listing([(48018, "Start Page")]), Desk.listing([(48040, "Start Page"), (48018, "Start Page")])]
        var track = CuaTrack(pid: 30684, window: 48018)
        let answer = await run(desk, "computer", ["view": 1, "actions": [["keys": ["cmd", "n"]], ["open": "k2.com"]]], foreground: true, track: &track)
        let text = answer["text"]?.string ?? ""
        #expect(text.hasPrefix("1/2 OK, 1 unattempted.\n1. keys cmd+n done") && text.contains("\n" + CuaRouter.windowsChanged + "\nCurrent view 1 · window 48040"))
        // Nothing of the address was sent, and the model is shown the window now in front.
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "bring_to_front", "hotkey", "list_windows"])
        #expect(desk.last("computer") == ["format": "jpeg", "window": 48040] && track.window == 48040)

        // While the windows stay the same ones, the list goes on.
        let same = Desk()
        var other = CuaTrack(pid: 30684, window: 48018)
        let both = await run(same, "computer", ["view": 1, "actions": [["keys": ["cmd", "r"]], ["open": "k2.com"]]], foreground: true, track: &other)
        #expect(both["text"]?.string?.hasPrefix("2/2 OK, 0 unattempted.") == true && same.count("type_text") == 1)
        #expect(same.asked("service").map(\.tool) == ["list_windows", "bring_to_front", "hotkey", "list_windows", "hotkey", "type_text", "press_key"])
    }

    /// A window that closed since the model saw it takes its commands with it: the app's frontmost window may
    /// be one of the person's own that the model never saw.
    @Test func aCommandForAWindowThatIsGoneIsNotSent() async {
        let desk = Desk()
        desk.listed = Desk.listing([(48031, "Notes for Friday"), (48020, "Untitled 2")])
        var track = CuaTrack(pid: 30684, window: 48018)
        let gone = await run(desk, "keys", ["keys": ["cmd", "w"]], foreground: true, track: &track)
        let error = gone["error"]?.string ?? ""
        #expect(error.hasPrefix(CuaRouter.shownGone(48018) + "\nCurrent view 1 · window 48031\n"))
        #expect(error.hasSuffix("\nThe app's windows now, the frontmost first: 48031 \"Notes for Friday\", 48020 \"Untitled 2\"."))
        // The app was asked for its windows and shown, and nothing else: not brought to the front, no key.
        #expect(desk.asked("service").map(\.tool) == ["list_windows"])
        #expect(desk.last("computer") == ["format": "jpeg", "window": 48031] && track.window == 48031)

        // The same for a list with an address in it, which is typed nowhere.
        track.window = 48018
        let list = await run(desk, "computer", ["view": 1, "actions": [["open": "k2.com"], ["keys": ["cmd", "n"]]]], foreground: true, track: &track)
        #expect(list["error"]?.string?.hasPrefix(CuaRouter.shownGone(48018)) == true)
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "list_windows"])

        // When the window in front can't be read either, the model still gets the windows there are.
        track.window = 48018
        desk.computerRefusal = "window_unreadable: no accessibility tree"
        let blind = await run(desk, "keys", ["keys": ["cmd", "w"]], foreground: true, track: &track)
        #expect(blind["error"]?.string == CuaRouter.shownGone(48018) + " They are, the frontmost first: 48031, 48020. The one in front could not be read: window_unreadable: no accessibility tree")

        // A model that was shown no window yet means the app's frontmost.
        desk.computerRefusal = nil
        var fresh = CuaTrack(pid: 30684)
        _ = await run(desk, "keys", ["keys": ["cmd", "n"]], foreground: false, track: &fresh)
        #expect(desk.last("hotkey")?["window_id"] == 48031)
    }

    /// Of Linda's own windows the one the model was shown is used while it is an ordinary one. Its green border
    /// and Stop bar are not, and the main window stands in for them.
    @Test func lindasOwnShownWindowIsUsedWhenItIsAnOrdinaryOne() async {
        let desk = Desk()
        desk.pid = 30196
        desk.own = (30196, 47878, [47878, 47900])
        desk.listed = ["windows": [["window_id": 47990, "layer": 0, "is_on_screen": true, "z_index": 8, "bounds": ["x": 378, "y": 33, "width": 820, "height": 64]],
                                   ["window_id": 47878, "layer": 0, "is_on_screen": true, "z_index": 5, "bounds": ["x": 65, "y": 33, "width": 1447, "height": 949]],
                                   ["window_id": 47900, "layer": 0, "is_on_screen": true, "z_index": 2, "bounds": ["x": 200, "y": 100, "width": 600, "height": 400]]]]
        var track = CuaTrack(pid: 30196, window: 47900)
        _ = await run(desk, "window", ["place": "left"], foreground: false, track: &track)
        #expect(desk.last("set_window_frame")?["window_id"] == 47900)
        track.window = 47990
        _ = await run(desk, "window", ["place": "right"], foreground: false, track: &track)
        #expect(desk.last("set_window_frame")?["window_id"] == 47878)
    }

    /// A command that Cua Driver took too long over is not followed by a wait and a look, which would take as
    /// long again on an app that is busy.
    @Test func aCommandThatTookTooLongIsNotLookedAt() async {
        let desk = Desk()
        desk.refusals["hotkey"] = "Cua Driver didn't answer in 30 seconds. " + CuaWire.timeoutHint
        var track = CuaTrack(pid: 30684, window: 48018)
        let late = await run(desk, "keys", ["keys": ["cmd", "s"]], foreground: false, track: &track)
        #expect(late["error"]?.string == "0/1 OK, 0 unattempted.\n1. keys cmd+s error: Cua Driver didn't answer in 30 seconds. " + CuaWire.timeoutHint)
        #expect(desk.asked("tools").isEmpty)
        // A menu that hangs open is still looked for, as what holds the app up.
        desk.menuOpen = true
        desk.escapesNeeded = .max
        let held = await run(desk, "keys", ["keys": ["cmd", "s"]], foreground: false, track: &track)
        #expect(held["error"]?.string?.hasSuffix(CuaRouter.menuStuckHint) == true && desk.asked("tools").isEmpty)
        // A refusal that came in time is answered with the window as it is.
        desk.menuOpen = false
        desk.refusals["hotkey"] = "hotkey_failed: no such key"
        let refused = await run(desk, "keys", ["keys": ["cmd", "s"]], foreground: false, track: &track)
        #expect(refused["error"]?.string?.contains("\nCurrent view 1") == true)
    }

    /// What Linda says of the actions that wait is no part of what Cua Driver refused. A word of it was once
    /// read as the refusal's reason, and the model was told the task needs Foreground.
    @Test func whatWaitsIsNotReadAsCuaDriversRefusal() async {
        let desk = Desk()
        desk.toolsRefusal = "Row 4 is not in view 2."
        var track = CuaTrack(pid: 30684, window: 48018)
        let refused = await run(desk, "computer", ["view": 2, "actions": [["click": ["row": 4]], ["keys": ["cmd", "s"]]]], foreground: false, track: &track)
        #expect(refused["error"]?.string == "The last 1 of your 2 actions were " + CuaRouter.apart + "\nRow 4 is not in view 2.")
        #expect(!CuaWire.needsForeground(CuaRouter.apart) && !CuaWire.needsForeground(CuaRouter.windowsChanged))
    }

    /// Choosing an app shows its window in the same answer, so that seeing it takes no call of its own.
    @Test func choosingAnAppShowsItsWindow() async {
        let desk = Desk()
        desk.picture = "data:image/jpeg;base64,AAAA"
        var track = CuaTrack()
        let chosen = await run(desk, "apps", ["select": 30684], foreground: true, track: &track)
        #expect(chosen["text"]?.string?.hasPrefix("Selected Safari (pid 30684). It is at the front now.\nIts window now:\nCurrent view 1 · window 48018\n") == true)
        // Cua Driver's advice to look is left out, and the view's picture comes along.
        #expect(chosen["text"]?.string?.contains("Observe it with") == false && chosen["images"]?.array?.count == 1)
        #expect(desk.asked("tools").map(\.tool) == ["apps", "computer"] && desk.last("computer") == ["format": "jpeg"])
        #expect(track == CuaTrack(pid: 30684, window: 48018, pictureWidth: 1024, pictureHeight: 672))

        // In the background the same, without the front.
        var behind = CuaTrack()
        let quiet = await run(desk, "apps", ["launch": "Safari"], foreground: false, track: &behind)
        #expect(quiet["text"]?.string?.hasPrefix("Selected Safari (pid 30684).\nIts window now:\nCurrent view 2 · window 48018\n") == true)

        // An app that has no window yet is chosen all the same, in Cua Driver's own words.
        desk.computerRefusal = "no_window: Safari has no window on screen"
        var bare = CuaTrack()
        let alone = await run(desk, "apps", ["select": 30684], foreground: false, track: &bare)
        #expect(alone["text"]?.string == "Selected Safari (pid 30684). Observe it with computer({})." && bare == CuaTrack(pid: 30684))

        // A list of the apps is no choice and takes no look, and neither does an app that was slow to come to the front.
        let looks = desk.count("computer")
        _ = await run(desk, "apps", [:], foreground: true, track: &bare)
        desk.refusals["bring_to_front"] = "Cua Driver didn't answer in 30 seconds."
        let slow = await run(desk, "apps", ["select": 30684], foreground: true, track: &bare)
        #expect(desk.count("computer") == looks && slow["text"]?.string?.hasSuffix(CuaWire.focusNote) == true)
    }

    /// Four calls that never came back held the reply for two minutes each, and the call after each was answered
    /// at once. Cua Driver gets as long as what was asked can take, and the model is told when it took longer.
    @Test func cuaDriverGetsAsLongAsTheCallCanTake() {
        #expect(CuaWire.patience(tool: "computer", arguments: [:]) == 30)
        #expect(CuaWire.patience(tool: "computer", arguments: ["actions": [["click": ["row": 1]], ["key": "enter"]], "wait_ms": 3000]) == 43)
        #expect(CuaWire.patience(tool: "computer", arguments: ["actions": .array(Array(repeating: ["key": "enter"], count: 12))]) == 75)
        #expect(CuaWire.patience(tool: "apps", arguments: [:]) == 30 && CuaWire.patience(tool: "apps", arguments: ["launch": "Xcode"]) == 60)
        #expect(CuaWire.servicePatience == 30)
        #expect(CuaWire.timedOut("Cua Driver didn't answer in 30 seconds.") && CuaWire.timeoutHint.contains("may be busy"))
    }

    /// The model is told these whatever the server's copy of the tool says of itself.
    @Test func theGuideSaysHowToOpenAnAddressAndWhereAMenuPathEnds() {
        for guide in [CuaTool.guide(withMachine: false, foreground: true), CuaTool.guide(withMachine: false, functions: false),
                      CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, foreground: true)] {
            #expect(guide.contains("actions=[{\"open\": \"https://example.com/page\"}]") && guide.contains("never set or click the address field yourself"))
            #expect(guide.contains("A menu path always ends at a command.") && guide.contains("nothing after a set in the same list is sent"))
            #expect(guide.contains(#"{"type": {"row": N, "value": "Name\tHeight\nEverest\t8849\n"}}"#))
        }
        #expect(CuaTool.source.contains("{\"open\": \"https://example.com/page\"}") && !CuaTool.source.contains("set its address field"))
        #expect(!DesktopAgentWire.system.contains("set its address field to the address"))
    }

    // MARK: 10:20 AM: clicks by position in the foreground

    #if os(macOS)
    /// UI-TARS clicks by position. In the foreground the click moves the real pointer, through the service, on
    /// the window the picture was of, with the size of that picture.
    @Test func aClickByPositionInTheForegroundGoesThroughTheFront() async {
        let desk = Desk()
        desk.picture = Self.jpeg(width: 1288, height: 656)
        var track = CuaTrack(pid: 30684)
        let look = await run(desk, "computer", ["max_width": 1288], foreground: true, track: &track)
        #expect(look["images"]?.array?.count == 1 && track.pictureWidth == 1288 && track.pictureHeight == 656)
        let answer = await run(desk, "computer", ["max_width": 1288, "view": 1, "actions": [["click": ["point": [640, 120]]]]], foreground: true, track: &track)
        #expect(desk.asked("service").map(\.tool) == ["list_windows", "bring_to_front", "get_window_state", "click"])
        #expect(desk.last("get_window_state") == ["pid": 30684, "window_id": 48018, "include_accessibility_tree": false, "screenshot_format": "jpeg", "session": "Linda"])
        #expect(desk.last("click") == ["pid": 30684, "window_id": 48018, "session": "Linda", "x": 640, "y": 120, "delivery_mode": "foreground",
                                       "coordinate_space": ["width": 1288, "height": 656]])
        // The answer has the new view and its picture, as a model that reads screenshots needs them.
        #expect(answer["text"]?.string?.contains("Current view 2") == true && answer["images"]?.array?.count == 1)
        #expect(desk.last("computer") == ["format": "jpeg", "max_width": 1288])
        _ = await run(desk, "computer", ["view": 2, "actions": [["double_click": ["point": [10, 20]]], ["drag": [1, 2, 300, 400]]]], foreground: true, track: &track)
        #expect(desk.last("click")?["count"] == 2 && desk.last("drag")?["to_x"] == 300 && desk.last("drag")?["from_y"] == 2 && desk.last("drag")?["delivery_mode"] == "foreground")
    }

    /// In the background a click by position stays with Cua Driver's own tools, and so does one the service
    /// would not send in the foreground: nothing is lost by trying the front first.
    @Test func aClickByPositionFallsBackToTheBackground() async {
        let desk = Desk()
        desk.picture = Self.jpeg(width: 1024, height: 672)
        var track = CuaTrack(pid: 30684)
        _ = await run(desk, "computer", [:], foreground: false, track: &track)
        _ = await run(desk, "computer", ["view": 1, "actions": [["click": ["point": [5, 6]]]]], foreground: false, track: &track)
        #expect(desk.asked("service").isEmpty && desk.last("computer")?["actions"] == [["click": ["point": [5, 6]]]])

        desk.refusals["click"] = "screenshot_context_missing, window_never_read"
        let answer = await run(desk, "computer", ["view": 2, "actions": [["click": ["point": [5, 6]]], ["key": "enter"]]], foreground: true, track: &track)
        #expect(desk.asked("service").last?.tool == "click")
        #expect(desk.last("computer")?["actions"] == [["click": ["point": [5, 6]]], ["key": "enter"]] && desk.last("computer")?["view"] == 2)
        #expect(answer["text"]?.string?.contains("2/2 OK") == true)
        // A refusal after which the click may have happened is not sent twice.
        desk.refusals["click"] = "user_busy: the user kept typing"
        let busy = await run(desk, "computer", ["view": 3, "actions": [["click": ["point": [5, 6]]]]], foreground: true, track: &track)
        #expect(busy["error"]?.string?.contains("the user was typing or moving the pointer") == true)
        #expect(desk.asked("tools").filter { $0.arguments["view"] == 3 }.isEmpty)
        // Without a picture of that window there is nothing to measure the point by: it goes the old way.
        var blind = CuaTrack(pid: 30684)
        let before = desk.asked("service").count
        _ = await run(desk, "computer", ["view": 9, "actions": [["click": ["point": [5, 6]]]]], foreground: true, track: &blind)
        #expect(desk.asked("service").count == before + 1 && desk.last("computer")?["view"] == 9)
    }

    /// A point is read from the last picture the model got of a window. An answer without a picture leaves it
    /// with that one, so the point is still measured by that picture's size and not by the window's.
    @Test func aViewWithoutAPictureKeepsThePicturesSize() async {
        let desk = Desk()
        desk.picture = Self.jpeg(width: 1288, height: 656)
        var track = CuaTrack(pid: 30684)
        _ = await run(desk, "computer", ["max_width": 1288], foreground: true, track: &track)
        #expect(track == CuaTrack(pid: 30684, window: 48018, pictureWidth: 1288, pictureHeight: 656))
        desk.picture = nil
        _ = await run(desk, "computer", ["view": 1, "actions": [["key": "enter"]]], foreground: true, track: &track)
        #expect(track == CuaTrack(pid: 30684, window: 48018, pictureWidth: 1288, pictureHeight: 656))
        _ = await run(desk, "computer", ["view": 2, "actions": [["click": ["point": [640, 120]]]]], foreground: true, track: &track)
        #expect(desk.last("click")?["coordinate_space"] == ["width": 1288, "height": 656])
        // Another window has no picture yet: its own size is what there is to measure by.
        desk.window = 48040
        _ = await run(desk, "computer", [:], foreground: true, track: &track)
        #expect(track == CuaTrack(pid: 30684, window: 48040, pictureWidth: 1024, pictureHeight: 672))
    }
    #endif

    // MARK: When the task is over

    /// "Right now the border disappears but cua cursor stays": Cua Driver keeps a session, and its cursor, for
    /// minutes after the last call. When the last reply using the Mac ends, Linda ends its sessions.
    @Test func aTaskThatEndsLetsGoOfCuaDriver() async {
        // `computer` ends its session only when the call holds this and nothing beside it.
        #expect(CuaWire.stopTools.tool == "computer" && CuaWire.stopTools.arguments == ["stop": true])
        #expect(CuaWire.stopService.tool == "end_session" && CuaWire.stopService.arguments == ["session": "Linda"])
        // An ended session refuses every call ("session_ended") until it is started again.
        #expect(CuaWire.startService.tool == "start_session" && CuaWire.startService.arguments == CuaWire.stopService.arguments)
        #if os(macOS)
        // Letting go when Cua Driver wasn't used starts nothing, and neither does what a stopped reply still had to do.
        await CuaDriverLink.shared.rest()
        let late = await CuaDriverLink.shared.ask(tool: "computer", arguments: [:], turn: -1)
        #expect(late["error"]?.string == CuaWire.restedHint)
        let tools = await CuaDriverLink.shared.isRunning, service = await CuaDriverLink.service.isRunning
        #expect(!tools && !service)
        #endif
        // The model is told that the chosen app goes with the reply.
        #expect(CuaTool.guide(withMachine: false).contains("choose the app again in the next one"))
        #expect(CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true, foreground: true).contains("Do that in every reply"))
    }

    // MARK: What the person sees and what the model is told

    @Test func theStepsOfAReplySayWhatWasDone() {
        #expect(DesktopTool.cuaActions(tool: "menu", arguments: ["path": ["File", "New Screen Recording"]]).map(\.text) == ["Chose File › New Screen Recording"])
        #expect(DesktopTool.cuaActions(tool: "keys", arguments: ["keys": ["cmd", "shift", "5"]]).map(\.text) == ["Pressed cmd+shift+5"])
        #expect(DesktopTool.cuaActions(tool: "window", arguments: ["place": "left"]).map(\.text) == ["Put the window on the left half of the screen"])
        #expect(DesktopTool.cuaActions(tool: "computer", arguments: ["view": 1, "actions": [["key": "cmd+l"], ["place": "full"]]]).map(\.text)
                == ["Pressed cmd+l", "Put the window over the whole screen"])
        #expect(CuaTool.driverTool("cua_menu") == "menu" && CuaTool.driverTool("linda_desktop_cua_window") == "window" && CuaTool.driverTool("cua_keys") == "keys")
    }

    @Test func theToolAndTheGuideNameTheCommands() {
        #expect(CuaTool.revision == 9 && CuaTool.commandRevision == 6)
        for function in ["cua_menu", "cua_keys", "cua_window"] { #expect(CuaTool.source.contains("async def \(function)(")) }
        #expect(CuaTool.source.contains("_ask_linda(\"menu\", {\"path\": path}") && CuaTool.source.contains("_ask_linda(\"window\", {\"place\": place}"))
        // With the server's copy up to date the model is given the tools; with an older one, the whole call.
        let new = CuaTool.guide(withMachine: false, foreground: true)
        #expect(new.contains("cua_menu(path=[\"File\", \"New Screen Recording\"])") && new.contains("cua_window(place=\"left\")") && new.contains("cua_keys(keys=[\"cmd\", \"n\"])"))
        let old = CuaTool.guide(withMachine: false, foreground: true, functions: false)
        #expect(old.contains("cua_computer(view=N, actions=[{\"menu\": [\"File\", \"New Screen Recording\"]}])") && old.contains("never as an argument of its own") && !old.contains("cua_menu"))
        let plan = CuaTool.delegateGuide(model: "UI-TARS", withMachine: false, planned: true, screenOnly: true, foreground: false, functions: false)
        #expect(plan.contains("{\"place\": \"left\"}") && plan.contains("needs Foreground"))
        // The background no longer rules out the menu bar, key combinations and placing windows.
        #expect(!CuaTool.backgroundGuide.contains("no menu bar") && CuaTool.backgroundGuide.contains("tried there too"))
    }
}
