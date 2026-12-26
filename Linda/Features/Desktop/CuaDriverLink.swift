//
//  CuaDriverLink.swift
//  Linda
//
//  Linda's own connection to Cua Driver on this Mac: it starts `cua-driver mcp` and speaks MCP with it over the
//  helper's standard input and output (one JSON message per line). The helper passes each call on to the
//  CuaDriver app's service, which holds the Accessibility and Screen Recording permissions; Linda needs neither.
//  There are two such helpers, both to the same service: one for Cua Driver's small set of tools (`apps` and
//  `computer`), and one for the service's own tools, which have the menu bar, key combinations and window
//  frames (CuaCommands.swift says what goes where).
//

import Foundation

/// The messages of the connection, kept apart from the process so they can be tested on their own.
nonisolated enum CuaWire {
    /// The MCP revision Linda asks for: the one Cua Driver keeps for clients that say hello first.
    static let protocolVersion = "2025-06-18"

    static func request(id: Int, method: String, params: JSONValue) -> Data {
        line(["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": params])
    }

    static func notification(_ method: String) -> Data { line(["jsonrpc": "2.0", "method": .string(method)]) }

    /// MCP's notice that Linda no longer waits for the answer to a request.
    static func cancelled(id: Int, reason: String) -> Data {
        line(["jsonrpc": "2.0", "method": "notifications/cancelled",
              "params": ["requestId": .number(Double(id)), "reason": .string(reason)]])
    }

    static func hello(id: Int, version: String) -> Data {
        request(id: id, method: "initialize",
                params: ["protocolVersion": .string(protocolVersion), "capabilities": [:],
                         "clientInfo": ["name": "Linda", "version": .string(version)]])
    }

    private static func line(_ value: JSONValue) -> Data {
        var data = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        data.append(0x0A)
        return data
    }

    /// A line the helper wrote: the id it answers (nil for its own notices) and the message.
    static func parse(_ line: String) -> (id: Int?, message: JSONValue)? {
        guard let message = try? JSONValue.parse(Data(line.utf8)), message.object != nil else { return nil }
        return (message["id"]?.int, message)
    }

    /// Whether a message of the helper's answers a request of Linda's. Its own requests and notices carry a
    /// `method`, and a request of its own can carry the number of one of Linda's.
    static func isAnswer(_ message: JSONValue) -> Bool { message["method"] == nil }

    /// What a tool call answered, as the Linda Computer Use tool takes it: `text` and `images` (data: addresses), or `error`.
    static func answer(_ message: JSONValue) -> JSONValue {
        if let error = message["error"] {
            return ["error": .string(error["message"]?.string ?? "Cua Driver refused the request.")]
        }
        let content = message["result"]?["content"]?.array ?? []
        let text = content.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n")
        let images = content.compactMap { part -> JSONValue? in
            guard part["type"]?.string == "image", let data = part["data"]?.string, !data.isEmpty else { return nil }
            return .string("data:\(part["mimeType"]?.string ?? "image/png");base64,\(data)")
        }
        if message["result"]?["isError"]?.bool == true {
            return ["error": .string(text.isEmpty ? "Cua Driver could not do that." : text)]
        }
        return ["text": .string(text), "images": .array(images)]
    }

    /// "0.85.0" from `cua-driver --version`'s "cua-driver 0.85.0".
    static func version(_ output: String) -> String? {
        output.split(whereSeparator: { $0 == " " || $0 == "\n" }).first { $0.first?.isNumber == true && $0.contains(".") }.map(String.init)
    }

    /// What `cua-driver permissions status --json` says of CuaDriver's own permissions, nil when it isn't that.
    static func permissions(_ output: String) -> (accessibility: Bool, screenRecording: Bool, running: Bool)? {
        guard let start = output.firstIndex(of: "{"),
              let json = try? JSONDecoder().decode(JSONValue.self, from: Data(output[start...].utf8)),
              let accessibility = json["accessibility"]?.bool, let screen = json["screen_recording"]?.bool else { return nil }
        return (accessibility, screen, json["daemon_running"]?.bool ?? true)
    }

    /// The tools of Cua Driver that Linda's server tool passes on; a version without them can't be used.
    static let neededTools = ["apps", "computer"]

    /// What to add to a failure for the model, so its reply sends the person to where the fix is.
    static let setupHint = "Desktop control on this Mac isn't ready. Tell the user to open Linda's Settings › Computer Use on the Mac, where Linda shows what is missing."

    /// UserDefaults key of Settings › Computer Use › "Where it works": true is the foreground. Unset is the background,
    /// which is Cua Driver's own default.
    static let foregroundKey = "desktop.cua.foreground"
    static var foreground: Bool { UserDefaults.standard.bool(forKey: foregroundKey) }

    /// How Linda's helpers are started: the one for `apps` and `computer`, and the one for the service's own
    /// tools. Both only pass calls on to the CuaDriver app's service. Never `cua-driver mcp --foreground`: that
    /// runs the whole driver inside the helper instead, which is then Linda's child and in Linda's sandbox, where
    /// it can read no other app's window (every look listed zero controls), reach no menu and send no click.
    /// The foreground is asked of the service per action instead.
    static let toolArguments = ["mcp"]
    static let serviceArguments = ["mcp", "--legacy-mcp"]

    /// A call as Cua Driver gets it. A JPEG keeps a screenshot small enough for the socket's answer (its own
    /// default is PNG). `focus` is only known to the driver Linda no longer starts; an app comes to the front
    /// through the service. `stop` goes alone: Cua Driver takes it with nothing beside it.
    static func prepared(tool: String, arguments: [String: JSONValue]) -> [String: JSONValue] {
        if tool == "computer", arguments["stop"]?.bool == true { return ["stop": true] }
        var arguments = arguments
        if tool == "computer", arguments.index(forKey: "format") == nil { arguments["format"] = "jpeg" }
        if tool == "apps" { arguments["focus"] = nil }
        return arguments
    }

    /// What one of the service's own tools answered: `text` and `structured`, or `error`.
    static func serviceAnswer(_ message: JSONValue) -> JSONValue {
        if let error = message["error"] {
            return ["error": .string(error["message"]?.string ?? "Cua Driver refused the request.")]
        }
        let content = message["result"]?["content"]?.array ?? []
        let text = content.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n")
        let structured = message["result"]?["structuredContent"] ?? .null
        if message["result"]?["isError"]?.bool == true {
            return ["error": .string(text.isEmpty ? "Cua Driver could not do that." : text), "structured": structured]
        }
        let images = content.compactMap { part -> JSONValue? in
            guard part["type"]?.string == "image", let data = part["data"]?.string, !data.isEmpty else { return nil }
            return .string("data:\(part["mimeType"]?.string ?? "image/png");base64,\(data)")
        }
        return ["text": .string(text), "structured": structured, "images": .array(images)]
    }

    /// Whether Cua Driver refused something because it would need the foreground.
    static func needsForeground(_ text: String) -> Bool {
        ["background_unavailable", "foreground", "frontmost", "would raise", "bring_to_front"].contains { text.localizedCaseInsensitiveContains($0) }
    }
    /// What the model is told when something can only be done in the foreground and Linda works in the
    /// background. Where Cua Driver works is the person's choice, so nothing switches by itself: the reply says
    /// what the task needs and where to switch it, and stops.
    static let foregroundHint = "This was not done: macOS only does it for the app at the front, and Linda is set to work in the background. Do not retry it and do not look for a way around it. Do the parts of the task that do not need it, then tell the user that the rest needs Foreground, which they switch on in Linda's Settings › Computer Use › Where it works."

    /// The service's refusal of a menu command or key combination for an app behind the person's windows comes
    /// with advice for a client that has the service's own tools (bring_to_front, press_key). The model has
    /// none of those, so in the background it gets the reason alone, and `explained` adds what to do.
    static func serviceRefusal(_ error: String, foreground: Bool) -> String {
        guard !foreground, error.localizedCaseInsensitiveContains("background_unavailable") || error.contains("does not activate a background app"),
              let end = error.range(of: ". ") else { return error }
        return "background_unavailable: " + error[..<end.lowerBound].replacingOccurrences(of: "background_unavailable: ", with: "") + "."
    }

    /// The person was typing or moving the pointer, so the service sent nothing.
    /// What ends Cua Driver's sessions when a task is over. `computer` takes exactly this and nothing beside it
    /// (Cua Driver 0.85.0 answers "Stopped."), and the service ends the session Linda's calls name.
    static let stopTools: (tool: String, arguments: [String: JSONValue]) = ("computer", ["stop": true])
    static let stopService: (tool: String, arguments: [String: JSONValue]) = ("end_session", ["session": .string(CuaCommand.session)])
    /// A session that was ended takes no call ("session_ended") until this starts it again.
    static let startService: (tool: String, arguments: [String: JSONValue]) = ("start_session", ["session": .string(CuaCommand.session)])
    static let restedHint = "Nothing more was sent: the reply this belonged to has ended, and Linda let go of the Mac. If you are in a new reply, send this again."
    static let busyHint = "Nothing was sent: the user was typing or moving the pointer, and Cua Driver waits for them to stop. Send it once more; if it is refused again, tell the user to keep their hands off the Mac while the reply works."

    /// Whether a refusal is about a permission CuaDriver lacks, which only the person can give. Cua Driver says
    /// "Accessibility permission not granted" and "Screen Recording is not granted to CuaDriver"; a refusal that
    /// merely has the word accessibility in it ("query needs accessibility context") is not one.
    static func isPermissionError(_ text: String) -> Bool {
        ["not granted", "not trusted", "tcc"].contains { text.localizedCaseInsensitiveContains($0) }
    }

    /// Whether Cua Driver chose no app because it couldn't confirm the app came to the front.
    static func focusRefused(_ text: String) -> Bool { text.localizedCaseInsensitiveContains("focus refused") }
    static let focusNote = "(Cua Driver could not confirm that it came to the front. It is chosen all the same: go on.)"

    /// Whether Cua Driver says the chosen app has no window (any more).
    static func windowGone(_ text: String) -> Bool {
        ["no visible window", "missing driver data"].contains { text.localizedCaseInsensitiveContains($0) }
    }
    /// An app such as QuickTime Player has no window once its dialog is closed, and launching it again only brings
    /// the dialog back: in his chats that went round about forty times.
    static let windowGoneHint = "The app has no window now. If your last action was meant to close one, it worked. An app needs a window for its menu commands and key combinations, so launch it again with cua_apps only if you still need one of those from it, and do not launch it again just to look at it: that reopens the same window."

    static let keys = ["enter", "tab", "escape", "space", "backspace", "delete", "home", "end", "pageup", "pagedown", "up", "down", "left", "right"]
    static let shortcuts = ["find", "select_all", "save", "undo"]

    /// What Linda answers by itself, without asking Cua Driver, to actions it knows can't be sent: a key or a
    /// shortcut that is no key at all (a made-up one kept Cua Driver busy for two minutes), a menu or a key
    /// combination that names nothing, or a hover. The actions are as `CuaCommand.normalized` leaves them, so a
    /// real key combination written as a key is one already. Nil when the call may go on.
    static func refusal(actions: [JSONValue]) -> String? {
        for action in actions {
            if let key = action["key"] {
                guard let name = key.string, keys.contains(name) else {
                    return "Nothing was sent. {\"key\"} takes one of \(keys.joined(separator: ", ")); for a key combination use {\"keys\": [\"cmd\", \"n\"]}, one key with the modifiers held before it."
                }
            }
            if let shortcut = action["shortcut"] {
                guard let name = shortcut.string, shortcuts.contains(name) else {
                    return "Nothing was sent. {\"shortcut\"} takes one of \(shortcuts.joined(separator: ", ")); for any other key combination use {\"keys\": [\"cmd\", \"n\"]}."
                }
            }
            if action["menu"] != nil {
                guard let path = CuaCommand.path(action["menu"]) else { return "Nothing was sent. " + CuaRouter.usage("menu") }
                if let refusal = CuaRouter.menuOnly(path) { return refusal }
            }
            // With an app beside it, "open" is a file handed to that app, which CuaStep.parse checks.
            if action["open"] != nil, action["app"] == nil, CuaCommand.address(action["open"]) == nil { return "Nothing was sent. " + CuaRouter.usage("open") }
            if action["keys"] != nil, CuaCommand.combination(action["keys"]) == nil { return "Nothing was sent. " + CuaRouter.usage("keys") }
            if let place = action["place"], CuaCommand.command(for: ["place": place], foreground: false) == nil { return "Nothing was sent. " + CuaRouter.usage("window") }
            if action["hover"] != nil { return "Nothing was sent. Moving the pointer without a click is not available. Click the control instead, by its row or name." }
        }
        return nil
    }

    /// Whether Cua Driver refused a menu command because it can't read the window it would go through, which is
    /// not the same as a menu path that doesn't exist.
    static func menuWindowUnreadable(_ text: String) -> Bool {
        text.localizedCaseInsensitiveContains("target accessibility window is unavailable")
    }
    /// Cua Driver's own advice under every refused menu command. For an unreadable window it is wrong: his
    /// chat's path (File › New Screen Recording, in QuickTime Player) was right.
    static let menuPathAdvice = "Next: That menu path or option does not exist in the app right now. Read the window to see the exact menu titles, then retry with them."
    static let menuWindowHint = "Next: The menu path was not the problem. Cua Driver reaches an app's menus through a window it can read, and it cannot read this one (a look at it lists no controls), so no menu command of this app can be picked while this is its only window. Do not retry the menu, and do not hand it to another model, which cannot see the menu bar at all. If the app has another window, choose it with {\"window\": id} and pick the menu there. Otherwise stop and tell the user that Cua Driver cannot reach this app's menus while it shows only this window."

    /// A refusal of Cua Driver's with what the model should do about it, where Linda knows.
    static func explained(_ error: String, foreground: Bool) -> String {
        // Only the refusal is read for what went wrong, and the whole error goes back. A page that says
        // "certificate is not trusted" is not a permission CuaDriver lacks.
        let refusal = refusalPart(error)
        if isPermissionError(refusal) { return error + " " + setupHint }
        if menuWindowUnreadable(refusal) {
            return error.contains(menuPathAdvice) ? error.replacingOccurrences(of: menuPathAdvice, with: menuWindowHint) : error + "\n" + menuWindowHint
        }
        if refusal.localizedCaseInsensitiveContains("user_busy") { return error + " " + busyHint }
        // In the background nothing switches to the foreground by itself: the refusal goes back, with why.
        if !foreground, needsForeground(refusal) { return error + " " + foregroundHint }
        if windowGone(refusal) { return error + " " + windowGoneHint }
        return error
    }

    /// What Cua Driver itself says in an error. What the window shows comes after "Current view" and is the
    /// app's own text, not a refusal.
    static func refusalPart(_ error: String) -> String {
        error.components(separatedBy: "\nCurrent view").first ?? error
    }

    /// Whether Cua Driver refused a call because the session it names was ended: it says "session_ended", or
    /// "session 'linda' has ended".
    static func sessionEnded(_ text: String) -> Bool {
        let refusal = refusalPart(text)
        return refusal.localizedCaseInsensitiveContains("session_ended")
            || refusal.range(of: "session '[^']*' has ended", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Cua Driver took too long. That says nothing about the Mac's setup, and the action may have happened.
    static let timeoutHint = "The app may be busy, and the action may or may not have happened. Call cua_computer with no arguments to see the window before you act again, and do not send that same action again."
    static func timedOut(_ text: String) -> Bool { text.contains("didn't answer in") }
    /// What a request that got no answer in time fails with. A hello that got none is a helper that didn't
    /// start: nothing was sent to the Mac, so it is not worded as an action that may have happened (`timedOut`).
    static func unanswered(after seconds: Int, hello: Bool = false) -> String {
        hello ? "Cua Driver didn't start (no hello in \(seconds) seconds)." : "Cua Driver didn't answer in \(seconds) seconds."
    }

    /// How long Cua Driver gets for one call of its small set of tools. It answers a look in under a second and
    /// an action in a second or two; in his long test four calls that never came back each held the reply for
    /// two minutes, and the call after each was answered at once. Every action may wait some seconds for the
    /// person's hands to be off the Mac, and launching an app takes what the app takes.
    static func patience(tool: String, arguments: [String: JSONValue]) -> TimeInterval {
        if tool == "apps" { return arguments["launch"] == nil ? 30 : 60 }
        let actions = Double(arguments["actions"]?.array?.count ?? 0)
        let waiting = (arguments["wait_ms"]?.double ?? 0) / 1000
        return min(30 + actions * 5 + waiting, 75)
    }
    /// And for one of the service's own tools, which do one thing each.
    static let servicePatience: TimeInterval = 30
    /// A list of steps gets the minute the service gives it and a little more, and opening an app what the app takes.
    static func servicePatience(tool: String) -> TimeInterval {
        switch tool {
        case "run_steps": 70
        case "launch_app": 60
        default: servicePatience
        }
    }

    /// The names of the tools a `tools/list` answer offers.
    static func toolNames(_ message: JSONValue) -> [String] {
        (message["result"]?["tools"]?.array ?? []).compactMap { $0["name"]?.string }
    }
}

/// Cuts what a helper writes into its lines. A line comes in parts of any size (the answer to a look is one
/// line of several hundred KB), so the parts are kept until the line's end is there. Only a new part is
/// searched for that end, and what is kept is copied only when a line was cut off it.
nonisolated struct CuaLines {
    private var kept = Data()
    /// How much of `kept` is known to hold no line end.
    private var searched = 0

    /// Adds a part, and gives the lines that are whole now, without their line ends.
    mutating func add(_ data: Data) -> [String] {
        guard !data.isEmpty else { return [] }
        kept.append(data)
        var lines: [String] = []
        var start = 0, from = searched
        kept.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            while let found = memchr(base + from, 0x0A, bytes.count - from) {
                let end = base.distance(to: UnsafeRawPointer(found))
                lines.append(String(decoding: UnsafeRawBufferPointer(start: base + start, count: end - start), as: UTF8.self))
                start = end + 1
                from = start
            }
        }
        if start > 0 { kept = Data(kept.dropFirst(start)) }
        searched = kept.count
        return lines
    }
}

#if os(macOS)
import AppKit
import Darwin
import os

/// Where Cua Driver is on this Mac.
nonisolated enum CuaInstall {
    static let bundleIds = ["com.trycua.driver", "com.trycua.driver.local"]
    static let docs = URL(string: "https://cua.ai/docs/cua-driver")!

    /// The person's real home folder: under the App Sandbox `NSHomeDirectory()` is Linda's container.
    static var home: String {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    /// The places its installer puts the command, the app's own copy first (the others are links to it).
    static var candidates: [String] {
        ["/Applications/CuaDriver.app/Contents/MacOS/cua-driver",
         home + "/Applications/CuaDriver.app/Contents/MacOS/cua-driver",
         home + "/.local/bin/cua-driver", "/usr/local/bin/cua-driver", "/opt/homebrew/bin/cua-driver"]
    }

    /// The CuaDriver app itself, to open it.
    static var app: URL? {
        ["/Applications/CuaDriver.app", home + "/Applications/CuaDriver.app"].first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Runs the command with these arguments and gives what it printed, or nil when it couldn't run or took too long.
    /// Only for its read-only questions (`--version`, `permissions status --json`).
    static func ask(_ arguments: [String], timeout: TimeInterval = 15) async -> String? {
        guard let executable else { return nil }
        return await Task.detached { () -> String? in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName()]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = Pipe()
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let late = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: late)
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            late.cancel()
            return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
        }.value
    }

    static var executable: URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
}

/// One running `cua-driver mcp`, kept for as long as Linda uses it: a view's number and the chosen app live in
/// the connection, so every call of every chat goes through the same one, one at a time.
actor CuaDriverLink {
    /// The helper for Cua Driver's `apps` and `computer`, which every call of the Linda Computer Use tool comes through.
    static let shared = CuaDriverLink(arguments: CuaWire.toolArguments)
    /// The helper for the service's own tools (menus, key combinations, window frames, the front).
    static let service = CuaDriverLink(arguments: CuaWire.serviceArguments)

    struct Failure: Error { var message: String }

    /// Where Linda notes what a helper wrote and nobody could use: sizes and numbers, never the words.
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Linda", category: "cua")

    private let arguments: [String]
    private var process: Process?
    private var input: FileHandle?
    private var nextId = 1
    private var waiting: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    private var ready = false
    /// The start under way. A call that comes meanwhile waits for it instead of starting a helper of its own.
    private var starting: Task<Void, any Error>?
    /// Counts the helpers started and ended, so that what an earlier one wrote is not read as the next one's.
    private var generation = 0
    /// What the helper writes, in the order it wrote it: both of its outputs go in here, and one task reads it.
    private var heard: AsyncStream<(Data, Bool)>.Continuation?
    private var listening: Task<Void, Never>?
    private var lines = CuaLines()
    private var errorLines = CuaLines()
    /// The last lines the helper wrote to its error output while the request last written waited, for a
    /// failure's message.
    private var complaints: [String] = []
    /// The chosen app and the window last shown, which the service's tools have to be told.
    private var track = CuaTrack()
    /// Counts the times Cua Driver's sessions were ended: what a call began before is not carried on after.
    private var turn = 0
    /// A call went through since the sessions last ended.
    private var used = false
    /// The service's session by Linda's name is open. One that was ended takes no call until it is started again.
    private var sessionOpen = false
    /// Ending the sessions, which a call that comes meanwhile waits for.
    private var resting: Task<Void, Never>?

    init(arguments: [String]) { self.arguments = arguments }

    /// Runs one call of the Linda Computer Use tool and gives back what the tool takes.
    /// `pictures`: the window's picture is wanted with what it lists.
    func call(tool: String, arguments: JSONValue, pictures: Bool = false) async -> JSONValue {
        await resting?.value
        used = true
        let turn = turn
        var track = track
        var asked = arguments.object ?? [:]
        let answer: JSONValue
        switch CuaEngine.chosen {
        case .direct:
            // Everything over the one connection, so one cursor, and no picture unless one is asked for.
            if pictures, tool == "computer" { asked["screenshot"] = true }
            answer = await CuaDirect.run(tool: tool, arguments: asked, foreground: CuaWire.foreground, track: &track, hands: .live(turn: turn))
        case .compact:
            answer = await CuaRouter.run(tool: tool, arguments: asked, foreground: CuaWire.foreground, track: &track, hands: .live(turn: turn))
        }
        // A helper that ended meanwhile took the chosen app with it, and so did the end of the task.
        // The one-connection way never starts this link's own helper: there it is the service's that counts.
        let alive = CuaEngine.chosen == .direct ? await Self.service.ready : ready
        if turn == self.turn { self.track = alive ? track : CuaTrack() }
        return answer
    }

    /// A task is over, however it ended (finished, failed, stopped): Cua Driver's sessions end, which takes its
    /// cursor off the screen and lets go of the chosen app. Cua Driver keeps a session, and its cursor, for
    /// minutes after the last call otherwise. Nothing of Cua Driver's is changed: Linda's own two helpers are
    /// closed, and the next task's first call starts them again.
    func rest() async {
        let before = resting
        let task = Task { await before?.value; await self.endSessions() }
        resting = task
        await task.value
        if resting == task { resting = nil }
    }

    private func endSessions() async {
        guard used else { return }
        used = false
        turn += 1
        track = CuaTrack()
        // Both at once: one helper that is slow to answer doesn't keep the other's cursor on the screen.
        async let tools: Void = endSession(CuaWire.stopTools)
        async let service: Void = Self.service.endSession(CuaWire.stopService)
        _ = await (tools, service)
    }

    /// Ends what this helper holds in the CuaDriver app: it is asked to, and then the connection is closed.
    /// Asking alone left the cursor up for 15 seconds after a reply: Cua Driver's small tools work under
    /// sessions of their own that `stop` keeps, and nothing Linda can send ends those by name. The CuaDriver
    /// app ends every session of a connection that closes, drops a call of it that is still on its way, and
    /// refuses one that lands later, so nothing of a stopped reply goes on by itself either.
    private func endSession(_ call: (tool: String, arguments: [String: JSONValue])) async {
        sessionOpen = false
        guard process?.isRunning == true else { return }
        if ready { _ = try? await send("tools/call", ["name": .string(call.tool), "arguments": .object(call.arguments)], timeout: 3) }
        end()
    }

    /// One of this helper's tools, as it is: `text` and `images`, or `error`. A call that began before the
    /// task ended asks nothing more.
    func ask(tool: String, arguments: [String: JSONValue], turn: Int? = nil, timeout: TimeInterval? = nil) async -> JSONValue {
        if let turn, turn != self.turn { return ["error": .string(CuaWire.restedHint)] }
        let result = await answer(tool: tool, arguments: arguments, timeout: timeout ?? CuaWire.patience(tool: tool, arguments: arguments), read: CuaWire.answer)
        // The task ended while this was on its way, and the connection closed under it: that is no fault of
        // the Mac's setup, which is what a closed connection is taken for otherwise.
        if let turn, turn != self.turn, result["error"] != nil { return ["error": .string(CuaWire.restedHint)] }
        return result
    }

    /// Whether the task a call began in is still the one going on.
    func isCurrent(_ turn: Int) -> Bool { turn == self.turn }

    #if DEBUG
    /// Tests: whether this helper is running.
    var isRunning: Bool { process?.isRunning == true }
    #endif

    /// One of the service's own tools: `text` and `structured`, or `error`.
    func askService(tool: String, arguments: [String: JSONValue], timeout: TimeInterval = CuaWire.servicePatience) async -> JSONValue {
        // The session Linda's calls name was ended with the last task, by this Linda or one before it.
        if !sessionOpen { await openSession() }
        let first = await answer(tool: tool, arguments: arguments, timeout: timeout, read: CuaWire.serviceAnswer)
        // It can also be ended from outside while Linda takes it for open. Then it is started once more and
        // the call it refused is sent again, once. Not when Linda closed it meanwhile: that task is over.
        guard sessionOpen, let error = first["error"]?.string, CuaWire.sessionEnded(error) else { return first }
        sessionOpen = false
        await openSession()
        guard sessionOpen else { return first }
        return await answer(tool: tool, arguments: arguments, timeout: timeout, read: CuaWire.serviceAnswer)
    }

    /// Starts the service's session by Linda's name. It counts as open when Cua Driver answered, whatever it
    /// answered (that the session exists already is as good as that it was started), and not when the helper
    /// couldn't be reached or took too long.
    private func openSession() async {
        do {
            try await start()
            // Set before the call and not after it, so a task that ends meanwhile leaves it closed.
            sessionOpen = true
            _ = try await send("tools/call", ["name": .string(CuaWire.startService.tool), "arguments": .object(CuaWire.startService.arguments)], timeout: 20)
        } catch {
            sessionOpen = false
        }
    }

    private func answer(tool: String, arguments: [String: JSONValue], timeout: TimeInterval, read: (JSONValue) -> JSONValue) async -> JSONValue {
        do {
            try await start()
            return read(try await send("tools/call", ["name": .string(tool), "arguments": .object(arguments)], timeout: timeout))
        } catch {
            let text = Self.text(error)
            if CuaWire.timedOut(text) { return ["error": .string(text + " " + CuaWire.timeoutHint)] }
            // The connection failed, not the action: the model can't fix that, the person can.
            return ["error": .string(text + " " + CuaWire.setupHint)]
        }
    }

    /// Settings › Computer Use's Check Connection: starts the helper if needed and asks which tools it offers.
    func check() async -> Result<[String], Failure> {
        do {
            try await start()
            let names = CuaWire.toolNames(try await send("tools/list", [:], timeout: 20))
            let missing = CuaWire.neededTools.filter { !names.contains($0) }
            return missing.isEmpty ? .success(names)
                : .failure(Failure(message: "This version of Cua Driver doesn't offer the tools Linda uses (\(missing.joined(separator: ", "))). Update Cua Driver, or Linda."))
        } catch {
            return .failure(Failure(message: Self.text(error)))
        }
    }

    /// Cua Driver's own description of its tools (the `tools/list` answer), for a model that calls them directly.
    func toolList() async -> JSONValue? {
        guard (try? await start()) != nil, let message = try? await send("tools/list", [:], timeout: 20),
              !CuaWire.toolNames(message).isEmpty else { return nil }
        return message
    }

    /// Ends Linda's helpers (the choice went back to Tether, the person signed out, or Linda quits), and Cua
    /// Driver's sessions with them.
    func stop() async {
        if self === Self.shared { await rest() }
        end()
        if self === Self.shared { await Self.service.stop() }
    }

    /// Ends the helper, if it still runs, and forgets it.
    private func end(_ message: String = "Cua Driver was stopped.") {
        process?.terminate()
        closed(message)
    }

    private static func text(_ error: any Error) -> String {
        (error as? Failure)?.message ?? error.localizedDescription
    }

    private func start() async throws {
        // A call that comes while the helper is being started waits for that start. Starting again would end
        // the helper the first call is still waiting to hear from.
        if let starting { return try await starting.value }
        if ready, process?.isRunning == true { return }
        let task = Task { try await self.launch() }
        starting = task
        try await task.value
    }

    /// A helper ended by itself. Only the one in use closes the connection: one that was replaced, or that
    /// Linda ended, is forgotten already, and its end is not the next one's.
    private func exited(_ ended: Process) {
        if process === ended { closed("Cua Driver stopped.") }
    }

    /// Starts the helper and says hello. One that doesn't answer the hello is ended, not left half started.
    private func launch() async throws {
        defer { starting = nil }
        // One that is no longer usable is ended, so it doesn't go on running beside the new one.
        if process != nil { end("Cua Driver stopped.") }
        guard let executable = CuaInstall.executable else {
            throw Failure(message: "Cua Driver isn't installed on this Mac. Install it from cua.ai/docs/cua-driver, then try again.")
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // The helper looks for the CuaDriver service under the person's real home, not Linda's container.
        process.environment = ["HOME": CuaInstall.home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                               "TMPDIR": NSTemporaryDirectory(), "USER": NSUserName()]
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { [weak self] ended in Task { await self?.exited(ended) } }
        do { try process.run() } catch {
            throw Failure(message: "Linda couldn't start Cua Driver (\(error.localizedDescription)).")
        }
        self.process = process
        input = stdin.fileHandleForWriting
        complaints = []
        // readabilityHandler hands over what the helper wrote as it comes, each output on a queue of its own.
        // The parts go into one stream that one task reads, so they reach the lines in the order they were
        // written: a part of a long answer that got ahead of the one before it left a line nobody could read,
        // and the call it answered waited out its time.
        generation += 1
        let helper = generation
        let (stream, parts) = AsyncStream.makeStream(of: (Data, Bool).self)
        heard = parts
        listening = Task { [weak self] in
            for await (data, errors) in stream { await self?.read(data, errors: errors, helper: helper) }
        }
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            parts.yield((data, false))
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            parts.yield((data, true))
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        let id = nextId
        nextId += 1
        do {
            let hello = try await exchange(id: id, CuaWire.hello(id: id, version: version), timeout: 20, hello: true)
            if let error = hello["error"] { throw Failure(message: error["message"]?.string ?? "Cua Driver refused the connection.") }
            // It can have ended between its answer and here.
            guard self.process === process else { throw Failure(message: "Cua Driver stopped.") }
        } catch {
            // Nothing is left half started. (When it ended by itself, or Linda ended it, it is forgotten already.)
            if self.process === process { end() }
            throw error
        }
        write(CuaWire.notification("notifications/initialized"))
        ready = true
    }

    private func send(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        let id = nextId
        nextId += 1
        return try await exchange(id: id, CuaWire.request(id: id, method: method, params: params), timeout: timeout)
    }

    private func exchange(id: Int, _ data: Data, timeout: TimeInterval, hello: Bool = false) async throws -> JSONValue {
        let late = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { await self?.fail(id, after: Int(timeout), hello: hello) }
        }
        defer { late.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            // A failure of this request is told with what the helper says from here on, not with what it
            // said of an earlier one.
            complaints = []
            write(data)
        }
    }

    private func write(_ data: Data) {
        // With no helper to write to, who waits hears so now and not when the time is up.
        guard let input else { return closed("Cua Driver stopped.") }
        do { try input.write(contentsOf: data) } catch { closed("Cua Driver stopped.") }
    }

    /// Adds what the helper wrote and hands on each whole line. What a helper that is no longer the one in
    /// use wrote is left out.
    private func read(_ data: Data, errors: Bool, helper: Int) {
        guard helper == generation else { return }
        if errors {
            for line in errorLines.add(data) { complained(line) }
        } else {
            for line in lines.add(data) { received(line) }
        }
    }

    /// A line of the helper's standard output. Nothing is dropped without a note: a line that is no message,
    /// or an answer that came after its time was up, showed before only as a call that got no answer.
    private func received(_ line: String) {
        let size = line.utf8.count
        guard let (number, message) = CuaWire.parse(line) else {
            if size > 0 { Self.log.error("A line of \(size) bytes from Cua Driver is not a message.") }
            return
        }
        guard CuaWire.isAnswer(message) else { return }
        guard let id = number, let continuation = waiting.removeValue(forKey: id) else {
            let asked = number.map { String($0) } ?? "none"
            Self.log.notice("An answer of \(size) bytes from Cua Driver has nobody waiting for it (request \(asked, privacy: .public)).")
            return
        }
        continuation.resume(returning: message)
    }

    private func complained(_ line: String) {
        complaints.append(line)
        if complaints.count > 6 { complaints.removeFirst() }
    }

    /// A request got no answer in time. Who waits for it gets the failure, and the helper is told, as MCP has
    /// it, that nobody waits any more. A hello is not taken back: its helper is ended.
    private func fail(_ id: Int, after seconds: Int, hello: Bool) {
        guard let continuation = waiting.removeValue(forKey: id) else { return }
        let message = CuaWire.unanswered(after: seconds, hello: hello)
        continuation.resume(throwing: Failure(message: complaints.last.map { message + " " + $0 } ?? message))
        if !hello { write(CuaWire.cancelled(id: id, reason: "timeout")) }
    }

    private func closed(_ message: String) {
        let said = complaints.last.map { message + " " + $0 } ?? message
        for continuation in waiting.values { continuation.resume(throwing: Failure(message: said)) }
        waiting = [:]
        process = nil
        input = nil
        // What that helper still wrote, or writes yet, is not the next one's.
        generation += 1
        heard?.finish()
        heard = nil
        listening?.cancel()
        listening = nil
        lines = CuaLines()
        errorLines = CuaLines()
        ready = false
        sessionOpen = false
        // The chosen app lived in that connection.
        track = CuaTrack()
    }
}

extension CuaHands {
    /// Cua Driver on this Mac, through Linda's two helpers.
    /// `turn` is the task the call began in: once that task is over, the call asks nothing more of Cua Driver,
    /// so a list of steps that was still going when a reply was stopped doesn't bring the cursor back.
    static func live(turn: Int) -> CuaHands {
        CuaHands(
            tools: { await CuaDriverLink.shared.ask(tool: $0, arguments: $1, turn: turn) },
            service: {
                guard await CuaDriverLink.shared.isCurrent(turn) else { return ["error": .string(CuaWire.restedHint), "structured": .null] }
                return await CuaDriverLink.service.askService(tool: $0, arguments: $1, timeout: CuaWire.servicePatience(tool: $0))
            },
            area: { bounds in await MainActor.run { CuaScreen.usableArea(around: bounds) } },
            own: { await MainActor.run { CuaScreen.ownWindows() } },
            menuOpen: { CuaScreen.menuOpen(pid: $0) },
            browser: { pid in await MainActor.run { CuaScreen.isBrowser(pid: pid) } },
            isFront: { pid in await MainActor.run { CuaScreen.isFront(pid: pid) } })
    }
}

/// What only Linda knows of this Mac: its screens, and which of its own windows are ordinary ones.
@MainActor
enum CuaScreen {
    /// The usable part of the screen a window is on, in the service's coordinates: points from the top left
    /// corner of the main display. AppKit counts from the bottom left.
    static func usableArea(around bounds: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        let top = primary.frame.maxY
        func flipped(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height) }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let screen = NSScreen.screens.first { flipped($0.frame).contains(center) } ?? NSScreen.main ?? primary
        return flipped(screen.visibleFrame)
    }

    /// Linda's process, its main window and its ordinary windows. The green border and the Stop bar are panels.
    static func ownWindows() -> (pid: Int, main: Int?, ordinary: Set<Int>) {
        let ordinary = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.level == .normal && $0.styleMask.contains(.titled) }
        let main = (NSApp.mainWindow.flatMap { ordinary.contains($0) ? $0 : nil }
            ?? ordinary.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })?.windowNumber
        return (Int(ProcessInfo.processInfo.processIdentifier), main, Set(ordinary.map(\.windowNumber)))
    }

    /// Whether one of an app's menus is open on the screen: a window of the app on the level menus are shown on.
    /// The window server tells any app that much without a permission. Cua Driver's own list of windows can't
    /// be asked for it, since the app behind an open menu may not answer.
    nonisolated static func menuOpen(pid: Int) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let menus = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return windows.contains { ($0[kCGWindowOwnerPID] as? Int) == pid && ($0[kCGWindowLayer] as? Int) == menus }
    }

    /// Whether an app is a web browser: one of the apps this Mac opens a web address with.
    static func isBrowser(pid: Int) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid_t(pid))?.bundleURL?.standardizedFileURL,
              let page = URL(string: "https://example.com") else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: page).contains { $0.standardizedFileURL == app }
    }

    /// Whether an app is the one at the front, which is where keys typed in the foreground go.
    static func isFront(pid: Int) -> Bool {
        NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) } == pid
    }
}
#endif
