//
//  CuaDirect.swift
//  Linda
//
//  Desktop control with Cua Driver over one connection. Everything goes to the CuaDriver app's service under
//  one session named Linda: choosing an app, reading a window, a list of steps (the service's `run_steps`),
//  menu commands, key combinations and window frames. Cua Driver draws one cursor for each connection that
//  acts, so two connections (CuaCommands.swift) showed two cursors, one of them under a name Linda can't set.
//  One call of the tool can do a whole task here, across apps and windows, and what the model reads of a
//  window is the short of it: his test runs spent four fifths of their time in the model, a second for every
//  window listing it read and more for every turn it took.
//

import CoreGraphics
import Foundation

/// Which way Linda works with Cua Driver.
nonisolated enum CuaEngine: String, Sendable {
    /// Everything through the service's own tools, under one session.
    case direct
    /// Cua Driver's small set of tools for looking and acting by row, and the service for the rest.
    case compact

    static let key = "desktop.cua.engine"
    static var chosen: CuaEngine {
        #if DEBUG
        if let named = ProcessInfo.processInfo.environment["LINDA_DESKTOP_ENGINE"].flatMap(CuaEngine.init) { return named }
        #endif
        return UserDefaults.standard.string(forKey: key).flatMap(CuaEngine.init) ?? .direct
    }
}

/// One step of a list, as the service takes it.
nonisolated enum CuaStep: Equatable {
    /// Open an app if needed, and choose it: by its name, or by the process id of a running one.
    case app(name: String?, pid: Int?)
    /// A file, or an address for a new message, handed to an app to open: no dialog and no typing.
    case openIn(app: String, target: String)
    /// A menu command, a key combination, a place for the window or a web address.
    case command(CuaCommand)
    /// A click, text or a key in the window: a step of the service's `run_steps`.
    case input(Input)
    /// Straight to a file in the open or save dialog that is in front, by the file's whole path.
    case file(String)

    nonisolated struct Input: Equatable {
        /// The service's tool, and empty for a check of what the window shows.
        var tool: String
        var arguments: [String: JSONValue]
        /// The row of the last view it goes to.
        var row: Int?
        /// It goes to a point of the window's picture.
        var point = false
        /// The step in the model's words.
        var said: String
        /// It names its control (by row, name or point), where the others go to the keyboard's focus.
        var aimed: Bool { row != nil || point || arguments["name"] != nil }
    }

    /// The step an action is, or why it is none.
    static func parse(_ action: JSONValue) -> (step: CuaStep?, refusal: String?) {
        guard let object = action.object else { return (nil, "an action is an object with one key, like {\"click\": {\"name\": \"Save\"}}.") }
        if let named = object["app"] ?? object["launch"] ?? object["select"] {
            if let pid = named.int ?? named["pid"]?.int { return (.app(name: nil, pid: pid), nil) }
            guard let name = (named.string ?? named["name"]?.string)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return (nil, "{\"app\"} takes the app's name: {\"app\": \"TextEdit\"}.")
            }
            if let target = (object["open"] ?? object["with"])?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty, Int(name) == nil {
                guard target.hasPrefix("/") || target.hasPrefix("~/") || target.lowercased().hasPrefix("mailto:") else {
                    return (nil, "{\"app\": ..., \"open\": ...} takes a file's whole path: {\"app\": \"Mail\", \"open\": \"~/Documents/Report.docx\"}. A web address is a step of its own after the browser is chosen: {\"open\": \"https://example.com\"}.")
                }
                return (.openIn(app: name, target: target), nil)
            }
            return (.app(name: Int(name) == nil ? name : nil, pid: Int(name)), nil)
        }
        // One key that is a sign ("*", "=", "+") has no name Cua Driver knows: it is typed as the character it is.
        if let sign = (object["keys"]?.array.flatMap { $0.count == 1 ? $0[0].string : nil }) ?? object["key"]?.string,
           sign.count == 1, let character = sign.first, !character.isLetter, !character.isNumber, !character.isWhitespace {
            return (.input(Input(tool: "type_text", arguments: ["text": .string(sign)], said: "key \(sign)")), nil)
        }
        if let body = object["file"] {
            guard let path = (body.string ?? body["path"]?.string)?.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/") || path.hasPrefix("~/") else {
                return (nil, "{\"file\"} takes the file's whole path, in an open or save dialog: {\"file\": \"~/Documents/Report.docx\"}.")
            }
            return (.file(path), nil)
        }
        if let kind = ["menu", "keys", "place", "open"].first(where: { object[$0] != nil }) {
            guard let command = CuaCommand.command(for: action, foreground: false) else { return (nil, CuaRouter.usage(kind == "place" ? "window" : kind)) }
            return (.command(command), nil)
        }
        if let name = object["shortcut"]?.string, let keys = shortcuts[name.lowercased()] { return (.command(.keys(keys)), nil) }
        for kind in ["click", "double_click", "right_click"] {
            guard let body = object[kind] else { continue }
            guard var input = aimed(body, tool: "click", said: kind.replacingOccurrences(of: "_", with: " ")) else {
                return (nil, "{\"\(kind)\"} takes a control: {\"name\": \"Save\"}, {\"row\": 3} or {\"point\": [x, y]}.")
            }
            if kind == "double_click" { input.arguments["count"] = 2 }
            if kind == "right_click" { input.arguments["button"] = "right" }
            return (.input(input), nil)
        }
        if let body = object["type"] ?? object["insert"] {
            if let text = body.string {
                return (.input(Input(tool: "type_text", arguments: ["text": .string(text)], said: "type")), nil)
            }
            // Cua Driver's own way of writing it is a pair: the control, then the text.
            if let pair = body.array, pair.count == 2, let text = pair[1].string, var input = aimed(pair[0], tool: "type_text", said: "type") {
                input.arguments["text"] = .string(text)
                return (.input(input), nil)
            }
            guard let text = body["value"]?.string ?? body["text"]?.string else {
                return (nil, "{\"type\"} takes the text, or a control and the text: {\"type\": \"hello\"} or {\"type\": {\"name\": \"Search\", \"value\": \"hello\"}}.")
            }
            var input = aimed(body, tool: "type_text", said: "type") ?? Input(tool: "type_text", arguments: [:], said: "type")
            input.arguments["text"] = .string(text)
            return (.input(input), nil)
        }
        if let body = object["set"] {
            let pair = body.array.flatMap { $0.count == 2 ? $0 : nil }
            guard let value = body["value"]?.string ?? body["text"]?.string ?? pair?[1].string,
                  var input = aimed(pair?[0] ?? body, tool: "set_value", said: "set"), !input.point else {
                return (nil, "{\"set\"} takes a control by row or name and the value: {\"set\": {\"name\": \"City\", \"value\": \"Lima\"}}.")
            }
            input.arguments["value"] = .string(value)
            return (.input(input), nil)
        }
        if let key = object["key"]?.string {
            return (.input(Input(tool: "press_key", arguments: ["key": .string(key)], said: "key \(key)")), nil)
        }
        if let body = object["scroll"] {
            let direction = body["direction"]?.string ?? body.array?.compactMap(\.string).first ?? "down"
            guard ["up", "down", "left", "right"].contains(direction) else { return (nil, "{\"scroll\"} takes a direction: up, down, left or right.") }
            var input = aimed(body, tool: "scroll", said: "scroll \(direction)") ?? Input(tool: "scroll", arguments: [:], said: "scroll \(direction)")
            if !input.aimed, let x = body["x"]?.int ?? body.array?.first?.int, let y = body["y"]?.int ?? body.array?.dropFirst().first?.int {
                input.arguments["x"] = .number(Double(x))
                input.arguments["y"] = .number(Double(y))
                input.point = true
            }
            input.arguments["direction"] = .string(direction)
            input.arguments["amount"] = .number(Double(min(max(body["amount"]?.int ?? body.array?.last?.int ?? 3, 1), 50)))
            return (.input(input), nil)
        }
        if let points = object["drag"]?.array?.compactMap(\.int), points.count == 4 {
            let arguments: [String: JSONValue] = ["from_x": .number(Double(points[0])), "from_y": .number(Double(points[1])),
                                                  "to_x": .number(Double(points[2])), "to_y": .number(Double(points[3]))]
            return (.input(Input(tool: "drag", arguments: arguments, point: true, said: "drag")), nil)
        }
        if let text = object["expect"]?.string ?? object["expect"]?["text"]?.string, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            return (.input(Input(tool: "", arguments: ["text": .string(text)], said: "expect \"\(text.prefix(40))\"")), nil)
        }
        let kind = object.keys.sorted().first ?? ""
        return (nil, "\"\(kind)\" is no action. The actions are app, open, file, menu, keys, key, type, click, double_click, right_click, set, scroll, drag, place and expect.")
    }

    /// Shortcuts by name, as Cua Driver's small tools have them.
    static let shortcuts = ["find": ["cmd", "f"], "select_all": ["cmd", "a"], "save": ["cmd", "s"], "undo": ["cmd", "z"]]

    /// A step that names its control: a row of the last view, a name, or a point of the window's picture.
    private static func aimed(_ body: JSONValue, tool: String, said: String) -> Input? {
        if let row = body.int ?? body["row"]?.int { return Input(tool: tool, arguments: [:], row: row, said: "\(said) row \(row)") }
        if let point = (body["point"]?.array ?? body.array)?.compactMap(\.int), point.count == 2 {
            return Input(tool: tool, arguments: ["x": .number(Double(point[0])), "y": .number(Double(point[1]))], point: true,
                         said: "\(said) at \(point[0]), \(point[1])")
        }
        // Some models write a row's number as text, "3" or "[3]". A name that is given as one stays a name:
        // Calculator's button "1" is not row 1.
        if let text = body.string, let row = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))) {
            return Input(tool: tool, arguments: [:], row: row, said: "\(said) row \(row)")
        }
        if let name = body["name"]?.string ?? body.string, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            var arguments: [String: JSONValue] = ["name": .string(name)]
            if let role = body["role"]?.string { arguments["role"] = .string(role) }
            return Input(tool: tool, arguments: arguments, said: "\(said) \"\(name.prefix(40))\"")
        }
        return nil
    }
}

/// One call of the Linda Computer Use tool, done over the one connection.
nonisolated enum CuaDirect {
    /// How many steps one call takes. The service takes 64 in one list and gives them a minute.
    static let most = 40
    /// Up to how many characters typed at the keyboard's focus are sent one key at a time.
    static let paced = 24

    /// "69,104" and "69104" are one number: a sign that groups thousands between digits is dropped.
    static func plainNumbers(_ text: String) -> String {
        text.replacingOccurrences(of: "(?<=\\d)[,'’\u{00A0}\u{202F}](?=\\d{3}(?!\\d))", with: "", options: .regularExpression)
    }

    /// Whether a text that is waited for holds a number long enough to be shown with such signs.
    static func longNumber(_ text: String) -> Bool {
        plainNumbers(text).range(of: "\\d{4,}", options: .regularExpression) != nil
    }

    /// What a window's list says of an open or save dialog: whether it is one, and the row and the value of
    /// the field for the file's name, which only a save dialog has.
    static func fileDialog(_ tree: String) -> (found: Bool, sheet: Bool, name: (row: Int, value: String)?) {
        let lines = tree.split(separator: "\n").map(String.init)
        func marked(_ line: String) -> Bool {
            line.contains("id=open-panel") || line.contains("id=save-panel")
                || line.range(of: "AX(Sheet|Window) [\"(](open|save)[\")]", options: [.regularExpression, .caseInsensitive]) != nil
        }
        var name: (row: Int, value: String)?
        for line in lines where line.contains("AXTextField") {
            guard line.contains("id=saveAsNameTextField") || line.range(of: "AXTextField \"(Save As|Name|File Name):?\"", options: .regularExpression) != nil,
                  let row = line.firstMatch(of: /\[(\d+)\] AXTextField/).flatMap({ Int($0.1) }) else { continue }
            name = (row, line.firstMatch(of: /= "((?:[^"\\]|\\.)*)"/).map { String($0.1) } ?? "")
            break
        }
        let sheet = lines.first.map(marked) ?? false
        return (sheet || name != nil || lines.contains(where: marked), sheet, name)
    }
    /// Whether a window's list is an open dialog's, where a file is chosen (a save dialog has a field for the name).
    static func choosesFiles(_ tree: String) -> Bool {
        let seen = fileDialog(tree)
        return seen.found && seen.name == nil
    }

    /// A step that could choose a file in an open dialog: Return, or a click on anything but a button that chooses none.
    static func picks(_ input: CuaStep.Input) -> Bool {
        if input.tool == "click" { return !["cancel", "new document"].contains(input.arguments["name"]?.string?.lowercased() ?? "") }
        return input.tool == "press_key" && ["return", "enter"].contains(input.arguments["key"]?.string?.lowercased() ?? "")
    }

    static let byPathOnly = "this is an open dialog, and there Linda chooses a file only by its path: {\"file\": \"~/Documents/Report.docx\"}. A click or Return here could open or attach another file, so it was not sent. If you don't know the path, close the dialog with {\"key\": \"escape\"} and ask the person where the file is."
    static func folders(_ home: String) -> String {
        " The person's own folders are ~/Documents, ~/Desktop and ~/Downloads (their home folder is \(home)). Don't guess another path and don't pick a file by clicking in the dialog: if you don't know where the file is, ask the person."
    }

    /// How many rows of a window the service is asked for, and how much of them the model is given.
    static let rows = 250
    static let viewLimit = 6000

    static let rowsMoved = "this row is a number of the view you had, and the app or its window has changed since. Name the control instead ({\"name\": \"Save\"}), or look at the window with cua_computer and send the rest."
    static let noRows = "rows are numbers of a view, and you have none of this window yet. Name the control instead ({\"name\": \"Save\"}), or look at the window with cua_computer first."
    static let noPicture = "points are pixels of the window's picture, and you have none of this window. Ask for one with cua_computer (image_only=true), or use the control's name or row."
    static let emptyWindow = "The window gave nothing to read just now; it may still be opening or closing. Look again with cua_computer."

    static func run(tool: String, arguments: [String: JSONValue], foreground: Bool, track: inout CuaTrack, hands: CuaHands) async -> JSONValue {
        var work = Work(track: track, foreground: foreground, hands: hands)
        let answer = await work.run(tool: tool, arguments: arguments)
        track = work.track
        return await CuaRouter.unstuck(answer, track: track, foreground: foreground, hands: hands)
    }

    /// What a look is asked to give.
    nonisolated struct Looking {
        var query: String?
        var picture = false
        var pictureOnly = false
        var width: Int?

        init(_ arguments: [String: JSONValue] = [:]) {
            query = arguments["query"]?.string.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            pictureOnly = arguments["image_only"]?.bool == true
            picture = pictureOnly || arguments["screenshot"]?.bool == true || arguments["format"] != nil || arguments["max_width"] != nil
            width = arguments["max_width"]?.int
        }
    }

    /// How a list of steps is going.
    private nonisolated struct Progress {
        var lines: [String] = []
        var done = 0
        var failed = false
        /// The app took too long or sits behind an open menu: it is asked nothing more.
        var silent = false
        /// The window the steps go to, and the app's windows when it was found.
        var target: CuaCommand.Window?
        var windows: [CuaCommand.Window] = []
        /// The app or its windows changed in this call: a row of the view the model had is no longer one of the target's.
        var moved = false
        /// The window that was brought to the front.
        var fronted: Int?
        /// What the last list of steps read of the window afterwards.
        var state: JSONValue?
        var pending: [(index: Int, input: CuaStep.Input)] = []
        var titles: [String] = []
        /// Linda read the window for itself in this call, so "what changed since the last look" would start
        /// from a reading the model never saw: the view afterwards is the whole list.
        var read = false
        /// Skills of the apps this call chose, for its answer.
        var notes: [String] = []

        mutating func fail(_ index: Int, _ said: String, _ error: String) {
            lines.append("\(index + 1). \(said) error: \(error)")
            failed = true
        }
    }

    private nonisolated struct Work {
        var track: CuaTrack
        let foreground: Bool
        let hands: CuaHands

        func ask(_ tool: String, _ arguments: [String: JSONValue]) async -> JSONValue {
            var arguments = arguments
            arguments["session"] = .string(CuaCommand.session)
            return await hands.service(tool, arguments)
        }

        func explained(_ error: String) -> String {
            CuaWire.explained(CuaWire.serviceRefusal(error, foreground: foreground), foreground: foreground)
        }

        mutating func run(tool: String, arguments: [String: JSONValue]) async -> JSONValue {
            switch tool {
            case "apps":
                if let name = arguments["launch"]?.string, !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    return await act([.app(name: name, pid: nil)], Looking())
                }
                if let pid = arguments["select"]?.int { return await act([.app(name: nil, pid: pid)], Looking()) }
                return await listApps()
            case "menu", "keys", "window":
                let action: JSONValue = tool == "menu" ? ["menu": arguments["path"] ?? .null]
                    : tool == "keys" ? ["keys": arguments["keys"] ?? .null] : ["place": arguments["place"] ?? .null]
                guard let command = CuaCommand.command(for: action, foreground: false) else { return ["error": .string(CuaRouter.usage(tool))] }
                if case .menu(let path) = command, let refusal = CuaRouter.menuOnly(path) { return ["error": .string(refusal)] }
                return await act([.command(command)], Looking())
            default:
                return await computer(arguments)
            }
        }

        private mutating func computer(_ arguments: [String: JSONValue]) async -> JSONValue {
            if arguments["stop"]?.bool == true {
                track = CuaTrack()
                return ["text": "Stopped.", "images": []]
            }
            guard let given = CuaCommand.list(arguments["actions"]) else { return ["error": .string("Nothing was sent. " + CuaRouter.usage("actions"))] }
            let actions = CuaCommand.normalized(given)
            let looking = Looking(arguments)
            let wait = min(max(arguments["wait_ms"]?.double ?? 0, 0), 3000)
            guard !actions.isEmpty else {
                if wait > 0 { try? await Task.sleep(for: .milliseconds(Int(wait))) }
                return await see(window: arguments["window"]?.int, looking, whole: true)
            }
            if let refusal = CuaWire.refusal(actions: actions.filter { $0["shortcut"] == nil }) { return ["error": .string(refusal)] }
            guard actions.count <= most else { return ["error": .string("Nothing was sent. One call takes up to \(most) steps; send the first \(most) and the rest in the next call.")] }
            var steps: [CuaStep] = []
            for (index, action) in actions.enumerated() {
                let parsed = CuaStep.parse(action)
                guard let step = parsed.step else { return ["error": .string("Nothing was sent. Step \(index + 1): " + (parsed.refusal ?? CuaRouter.usage("actions")))] }
                if case .command(.menu(let path)) = step, let refusal = CuaRouter.menuOnly(path) { return ["error": .string(refusal)] }
                steps.append(step)
            }
            return await act(steps, looking, wait: wait)
        }

        // MARK: Apps

        private func listApps() async -> JSONValue {
            let listed = await ask("list_apps", [:])
            if let error = listed["error"]?.string { return ["error": .string(explained(error))] }
            let running = (listed["structured"]?["apps"]?.array ?? []).filter { $0["running"]?.bool == true && ($0["pid"]?.int ?? 0) > 0 }
            let names = running.compactMap { app in app["name"]?.string.map { "\($0) (pid \(app["pid"]?.int ?? 0))\(app["active"]?.bool == true ? ", at the front" : "")" } }
            return ["text": .string("Running apps: " + names.joined(separator: "; ") + ".\nAn app that is not running can be opened by its name all the same: start your list of steps with {\"app\": \"Name\"}."),
                    "images": []]
        }

        /// The process an app's name stands for: the running one when it has a window, and otherwise it is
        /// launched, which also gives a running app without a window one.
        private func choose(name: String) async -> (pid: Int?, error: String?) {
            let listed = await ask("list_apps", [:])
            let wanted = name.lowercased()
            let running = (listed["structured"]?["apps"]?.array ?? []).first { app in
                app["running"]?.bool == true && (app["name"]?.string?.lowercased() == wanted || app["bundle_id"]?.string?.lowercased() == wanted)
            }
            if let pid = running?["pid"]?.int, pid > 0, await CuaRouter.windows(of: pid, hands: hands).usual != nil { return (pid, nil) }
            let byId = name.contains(".") && !name.contains(" ") && !name.hasSuffix(".app")
            let launched = await ask("launch_app", [byId ? "bundle_id" : "name": .string(name)])
            if let error = launched["error"]?.string { return (nil, explained(error)) }
            guard let pid = launched["structured"]?["pid"]?.int ?? CuaCommand.selected(launched["text"]?.string ?? "") else {
                return (nil, "Cua Driver did not say which app it opened.")
            }
            return (pid, nil)
        }

        // MARK: A list of steps

        private mutating func act(_ steps: [CuaStep], _ looking: Looking, wait: Double = 0) async -> JSONValue {
            var progress = Progress()
            for (index, step) in steps.enumerated() {
                switch step {
                case .app(let name, let pid): await choose(index, name: name, pid: pid, &progress)
                case .openIn(let app, let target): await choose(index, name: app, pid: nil, opening: target, &progress)
                case .command(let command): await perform(index, command, last: index + 1 == steps.count, &progress)
                case .file(let path): await file(index, path, &progress)
                case .input(let input):
                    if input.tool.isEmpty, let text = input.arguments["text"]?.string, CuaDirect.longNumber(text) {
                        await expect(index, text, said: input.said, &progress)
                    } else if input.row != nil, progress.moved || track.snapshot == nil {
                        await flush(&progress, read: false)
                        if !progress.failed { progress.fail(index, input.said, progress.moved ? rowsMoved : noRows) }
                    } else {
                        progress.pending.append((index, input))
                    }
                }
                if progress.failed { break }
            }
            // The last steps read the window in the call that does them.
            if !progress.failed { await flush(&progress, read: !looking.picture && looking.query == nil) }
            if wait > 0, !progress.silent { try? await Task.sleep(for: .milliseconds(Int(wait))) }
            var view: JSONValue = .null
            if !progress.silent {
                if let state = progress.state, let text = render(state, whole: false) {
                    view = ["text": .string(text), "images": []]
                } else if track.pid != nil {
                    // A reading the steps' own list made and that couldn't be shown has used up "what changed".
                    view = await see(window: progress.target?.id, looking, whole: progress.moved || progress.read || looking.query != nil || progress.state != nil)
                }
            }
            let all = steps.count
            var text = "\(progress.done)/\(all) steps done" + (progress.failed ? "; stopped at the one that failed, and what follows it was not sent." : ".")
            text += "\n" + progress.lines.joined(separator: "\n")
            // A page's title is the page's own words. In an error they are left out: what stands before the
            // view there is read as Linda's and Cua Driver's account of what went wrong.
            if progress.failed { for title in progress.titles { text = text.replacingOccurrences(of: title, with: "") } }
            if let seen = view["text"]?.string, !seen.isEmpty { text += "\n" + seen }
            else if let error = view["error"]?.string { text += "\nThe window could not be read afterwards: " + error }
            if !progress.notes.isEmpty { text += "\n" + progress.notes.joined(separator: "\n") }
            if progress.failed { return ["error": .string(text)] }
            return ["text": .string(text), "images": view["images"] ?? []]
        }

        /// Chooses an app, opening it if needed. `opening`: a file (or a mailto: address) is handed to the app to
        /// open, as dropping it on the app's icon does: no dialog, and in Mail a new message with the file attached.
        private mutating func choose(_ index: Int, name: String?, pid given: Int?, opening: String? = nil, _ progress: inout Progress) async {
            await flush(&progress, read: false)
            guard !progress.failed else { return }
            var said = "app \(name ?? given.map(String.init) ?? "")"
            var pid = given
            var before: Set<Int>?
            var opened: String?
            if let name, let opening {
                let address = opening.lowercased().hasPrefix("mailto:")
                let target = opening.hasPrefix("~/") ? hands.home() + opening.dropFirst(1) : opening
                said += " with \"\((address ? target : (target as NSString).lastPathComponent).prefix(60))\""
                if !address, hands.exists(target) == false {
                    return progress.fail(index, said, "nothing was opened: there is no file at \(target)." + CuaDirect.folders(hands.home()))
                }
                // The app's windows as they are, to tell the one that comes for the file.
                let listed = await ask("list_apps", [:])
                let wanted = name.lowercased()
                let running = (listed["structured"]?["apps"]?.array ?? []).first { app in
                    app["running"]?.bool == true && (app["name"]?.string?.lowercased() == wanted || app["bundle_id"]?.string?.lowercased() == wanted)
                }?["pid"]?.int
                var started = running
                if started == nil {
                    // An app that is only now starting loses the file it is handed with its start (Mail made no
                    // message for it two times out of four), so it is started first and handed the file then.
                    let chosen = await choose(name: name)
                    if let error = chosen.error { return progress.fail(index, said, error) }
                    started = chosen.pid
                    var waited = Duration.zero
                    while let started, waited < .seconds(5), await CuaRouter.windows(of: started, hands: hands).usual == nil {
                        try? await Task.sleep(for: .milliseconds(200))
                        waited += .milliseconds(200)
                    }
                    try? await Task.sleep(for: .milliseconds(800))
                }
                before = []
                if let started, started > 0 { before = Set(await CuaRouter.windows(of: started, hands: hands).all.map(\.id)) }
                opened = address ? nil : ((target as NSString).lastPathComponent as NSString).deletingPathExtension
                let byId = name.contains(".") && !name.contains(" ") && !name.hasSuffix(".app")
                let launched = await ask("launch_app", [byId ? "bundle_id" : "name": .string(name), "urls": [.string(target)]])
                if let error = launched["error"]?.string { return progress.fail(index, said, explained(error)) }
                pid = launched["structured"]?["pid"]?.int ?? CuaCommand.selected(launched["text"]?.string ?? "") ?? started
            } else if let name {
                let chosen = await choose(name: name)
                if let error = chosen.error { return progress.fail(index, said, error) }
                pid = chosen.pid
            }
            guard let pid else { return progress.fail(index, said, "no such app.") }
            track = CuaTrack(pid: pid, view: track.view, noted: track.noted)
            progress.target = nil
            progress.windows = []
            progress.moved = true
            progress.fronted = nil
            progress.state = nil
            // A launched app's window takes a moment to be there, and so does the window a file opens in.
            var found = await CuaRouter.windows(of: pid, hands: hands)
            var waited = Duration.zero
            // The window that came for a file, or the one that shows it already (a document that was open).
            func arrived() -> CuaCommand.Window? {
                before.flatMap { old in
                    found.all.first { !old.contains($0.id) } ?? opened.flatMap { stem in found.all.first { !stem.isEmpty && $0.title?.localizedCaseInsensitiveContains(stem) == true } }
                }
            }
            while found.error == nil, before == nil ? found.usual == nil : arrived() == nil, waited < .seconds(before == nil ? 3 : 6) {
                try? await Task.sleep(for: .milliseconds(100))
                waited += .milliseconds(100)
                found = await CuaRouter.windows(of: pid, hands: hands)
            }
            if let error = found.error {
                progress.silent = CuaWire.timedOut(error)
                return progress.fail(index, said, explained(error))
            }
            let usual = arrived() ?? found.usual
            progress.target = usual
            progress.windows = found.all
            var note = usual == nil ? ": it is chosen, and has no window on the screen yet" : ""
            if before != nil {
                guard let window = arrived() else {
                    let mail = name?.lowercased().contains("mail") == true
                    return progress.fail(index, said, "no window came for it within 6 seconds, so it does not count as opened or attached. "
                        + (mail ? "Attach it in a message instead: {\"keys\": [\"cmd\", \"n\"]}, {\"menu\": [\"File\", \"Attach Files…\"]}, then {\"file\": \"\(opening ?? "")\"}."
                                : "Open it from the app instead: {\"keys\": [\"cmd\", \"o\"]}, then {\"file\": \"\(opening ?? "")\"}."))
                }
                note = ": the window in front is now \(CuaCommand.listing([window]))"
            }
            if let name, let skill = DesktopSkill.about(app: name), !track.noted.contains(skill.id), !hands.told().contains(skill.id) {
                track.noted.insert(skill.id)
                progress.notes.append(skill.note)
            }
            if foreground, let window = usual {
                if let refusal = await CuaRouter.front(pid, window: window.id, hands: hands) {
                    if CuaWire.timedOut(refusal) {
                        progress.silent = true
                        return progress.fail(index, said, refusal)
                    }
                    note = ": " + CuaWire.focusNote
                } else {
                    progress.fronted = window.id
                }
            }
            progress.done += 1
            progress.lines.append("\(index + 1). \(said) done\(note)")
        }

        /// Finds the window the next steps go to. The first time in a call that is the window the model was
        /// shown, and nothing goes to another one in its place when it is gone; after that it is the window
        /// the call's own steps left in front. Nil when there is one, and otherwise why there is none.
        private mutating func aim(_ progress: inout Progress) async -> String? {
            guard let pid = track.pid else { return CuaRouter.noApp }
            let found = await CuaRouter.windows(of: pid, hands: hands)
            if let error = found.error {
                progress.silent = CuaWire.timedOut(error)
                return explained(error)
            }
            guard let usual = found.usual else { return CuaRouter.noWindow }
            let before = progress.target
            progress.windows = found.all
            if let before {
                if let same = found.all.first(where: { $0.id == before.id }) {
                    progress.target = same
                } else {
                    progress.target = usual
                    progress.moved = true
                }
                return nil
            }
            var shown = track.window
            if let mine = found.mine, let window = shown, !mine.contains(window) { shown = nil }
            guard let shown, !progress.moved else {
                progress.target = usual
                if track.window != usual.id { progress.moved = true }
                return nil
            }
            guard let same = found.all.first(where: { $0.id == shown }) else {
                // What follows is of the app's windows as they are now.
                progress.target = usual
                progress.moved = true
                return "the window you were shown (\(shown)) is no longer there, so nothing was sent to another one in its place. The app's windows now, the frontmost first: \(CuaCommand.listing(found.all, titles: false)). The view below is of the one in front."
            }
            progress.target = same
            return nil
        }

        /// In the foreground the app is at the front for what acts on it. Nil when it is, or was only not
        /// confirmed; what Cua Driver said when the app took too long to answer.
        private func front(_ progress: inout Progress) async -> String? {
            guard foreground, let pid = track.pid, let target = progress.target, progress.fronted != target.id else { return nil }
            if let refusal = await CuaRouter.front(pid, window: target.id, hands: hands), CuaWire.timedOut(refusal) {
                progress.silent = true
                return refusal
            }
            progress.fronted = target.id
            return nil
        }

        private mutating func perform(_ index: Int, _ command: CuaCommand, last: Bool, _ progress: inout Progress) async {
            await flush(&progress, read: false)
            guard !progress.failed else { return }
            if let error = await aim(&progress) { return progress.fail(index, command.said, error) }
            guard let pid = track.pid, let target = progress.target else { return progress.fail(index, command.said, CuaRouter.noWindow) }
            progress.state = nil
            var frame: CGRect?
            if case .place(let place) = command {
                guard let area = await hands.area(target.bounds) else { return progress.fail(index, command.said, "Linda could not tell the size of the screen.") }
                frame = place.frame(in: area)
            } else if let refusal = await front(&progress) {
                return progress.fail(index, command.said, refusal)
            }
            if case .open = command {
                guard await hands.browser(pid) else { return progress.fail(index, command.said, CuaRouter.noBrowser) }
                if foreground, !(await CuaRouter.atFront(pid, hands: hands)) { return progress.fail(index, command.said, CuaRouter.notFront) }
            }
            // A menu of the app that is on the screen before the command is not one the command left open.
            var menuBefore = false
            if case .menu = command { menuBefore = await hands.menuOpen(pid) }
            var answer: JSONValue = .null
            // An address is ⌘L, the typed address and Return, each sent by itself: sent as one list, Return was
            // refused in Safari, whose list of suggestions is a window of its own that takes the keyboard.
            for call in command.calls(pid: pid, window: target.id, foreground: foreground, frame: frame) {
                answer = await ask(call.tool, call.arguments)
                if answer["error"] != nil { break }
            }
            if let error = answer["error"]?.string {
                progress.silent = CuaWire.timedOut(error)
                return progress.fail(index, command.said, explained(error))
            }
            if case .menu = command, !menuBefore, await CuaRouter.leftMenuOpen(pid: pid, hands: hands) {
                let closed = await CuaRouter.closeMenu(pid: pid, window: target.id, foreground: foreground, hands: hands)
                progress.silent = !closed
                return progress.fail(index, command.said, closed ? CuaRouter.menuClosedHint : CuaRouter.menuStuckHint)
            }
            progress.done += 1
            switch command {
            case .open:
                if let title = await CuaRouter.loaded(pid: pid, window: target.id, before: target.title, hands: hands) {
                    let name = " (titled \"\(title.replacingOccurrences(of: "\n", with: " ").prefix(120))\")"
                    progress.titles.append(name)
                    progress.lines.append("\(index + 1). \(command.said) done: the page loaded\(name).")
                } else {
                    progress.lines.append("\(index + 1). \(command.said) done: the address was typed and Return was pressed. The view below may still show the page before it; look again once it has loaded.")
                }
            case .menu, .keys:
                // A menu command or a key combination can open or close a window, and what follows it in the
                // list is meant for the window that is in front then.
                let was = target.id
                await follow(command, pid: pid, &progress)
                let now = progress.target
                progress.lines.append("\(index + 1). \(command.said) done" + (now?.id == was ? "" : now.map { ": the window in front is now \(CuaCommand.listing([$0]))" } ?? ": the app has no window on the screen now"))
            default:
                progress.lines.append("\(index + 1). \(command.said) done")
                if last { try? await Task.sleep(for: hands.settle / 2) }
            }
        }

        /// Waits for a text with a number in it, which Linda looks for by itself: Cua Driver takes "69104" and
        /// the "69,104" a window shows for two texts.
        private mutating func expect(_ index: Int, _ text: String, said: String, _ progress: inout Progress) async {
            await flush(&progress, read: false)
            guard !progress.failed else { return }
            if let error = await aim(&progress) { return progress.fail(index, said, error) }
            guard let pid = track.pid, let target = progress.target else { return progress.fail(index, said, CuaRouter.noWindow) }
            let wanted = CuaDirect.plainNumbers(text).lowercased()
            progress.read = true
            for round in 0..<7 {
                if round > 0 { try? await Task.sleep(for: hands.settle) }
                let answer = await ask("get_window_state", ["pid": .number(Double(pid)), "window_id": .number(Double(target.id)),
                                                            "include_screenshot": false, "max_elements": .number(Double(rows))])
                if let error = answer["error"]?.string {
                    progress.silent = CuaWire.timedOut(error)
                    return progress.fail(index, said, explained(error))
                }
                guard let tree = answer["structured"]?["tree_markdown"]?.string, CuaDirect.plainNumbers(tree).lowercased().contains(wanted) else { continue }
                progress.state = answer["structured"]
                progress.done += 1
                progress.lines.append("\(index + 1). \(said) done")
                return
            }
            progress.fail(index, said, "the window did not show it within 3 seconds.")
        }

        /// Straight to a file in an open or save dialog. ⌘⇧G takes a path in both. To open or attach, the
        /// file's path and Return choose it; to save, the folder's path, then the name in the dialog's field.
        /// Each key goes by itself to the dialog: the field that takes the path is a window of its own that
        /// cannot be given the keyboard by name.
        private mutating func file(_ index: Int, _ path: String, _ progress: inout Progress) async {
            let path = path.hasPrefix("~/") ? hands.home() + path.dropFirst(1) : path
            let name = (path as NSString).lastPathComponent
            let said = "file \"\(name.prefix(60))\""
            await flush(&progress, read: false)
            guard !progress.failed else { return }
            if let error = await aim(&progress) { return progress.fail(index, said, error) }
            guard let pid = track.pid, let target = progress.target else { return progress.fail(index, said, CuaRouter.noWindow) }
            progress.state = nil
            progress.read = true
            if let refusal = await front(&progress) { return progress.fail(index, said, refusal) }
            // The dialog is a window of its own in front of the one it belongs to, or a part of that one.
            var dialog: (window: Int, saves: Bool)?
            var candidates = [target.id]
            if let front = progress.windows.first?.id, front != target.id { candidates.insert(front, at: 0) }
            for window in candidates {
                let seen = await dialogue(pid: pid, window: window)
                if let error = seen.error {
                    progress.silent = CuaWire.timedOut(error)
                    return progress.fail(index, said, explained(error))
                }
                guard seen.found else { continue }
                if dialog == nil || seen.sheet { dialog = (window, seen.name != nil) }
                if seen.sheet { break }
            }
            guard let dialog else {
                return progress.fail(index, said, "no open or save dialog is in front. Bring one up first (Attach Files…, Open… or Save…), then give the file's path.")
            }
            let folder = (path as NSString).deletingLastPathComponent
            // Nothing is pressed for a path that leads nowhere: the dialog goes to the nearest folder there is
            // and saves there, or leaves another file chosen. Nor is a file that is there replaced.
            if dialog.saves {
                if hands.exists(folder.isEmpty ? "/" : folder) == false {
                    return progress.fail(index, said, "nothing was pressed: there is no folder \(folder)." + CuaDirect.folders(hands.home()))
                }
                if hands.exists(path) == true {
                    return progress.fail(index, said, "nothing was pressed: \(path) is there already, and Linda does not replace a file this way. Give another name, or ask the person.")
                }
            } else {
                track.pickers.insert(dialog.window)
                if hands.exists(path) == false {
                    return progress.fail(index, said, "nothing was pressed: there is no file at \(path)." + CuaDirect.folders(hands.home()))
                }
            }
            let base: [String: JSONValue] = ["pid": .number(Double(pid)), "window_id": .number(Double(dialog.window))]
            let keyboard: [String: JSONValue] = ["delivery_mode": foreground ? "foreground" : "background"]
            func send(_ tool: String, _ more: [String: JSONValue], again: Bool = false) async -> String? {
                let arguments = base.merging(tool == "set_value" ? [:] : keyboard) { $1 }.merging(more) { $1 }
                var answer = await ask(tool, arguments)
                if again, answer["error"] != nil {
                    try? await Task.sleep(for: hands.settle / 2)
                    answer = await ask(tool, arguments)
                }
                return answer["error"]?.string
            }
            var failure = await send("hotkey", ["keys": ["cmd", "shift", "g"]])
            if failure == nil {
                try? await Task.sleep(for: hands.settle)
                failure = await send("type_text", ["text": .string(dialog.saves ? (folder.isEmpty ? "/" : folder) : path)])
            }
            if failure == nil {
                try? await Task.sleep(for: hands.settle)
                failure = await send("press_key", ["key": "return"], again: true)
            }
            if failure == nil, dialog.saves {
                try? await Task.sleep(for: hands.settle)
                // The name goes into the dialog's own field, read anew: the folder's files renumbered the rows.
                let seen = await dialogue(pid: pid, window: dialog.window)
                if let field = seen.name, let snapshot = seen.snapshot {
                    if field.value != name, field.value != (name as NSString).deletingPathExtension {
                        failure = await send("set_value", ["element_token": .string("\(snapshot):\(field.row)"), "value": .string(name)])
                    }
                } else {
                    failure = seen.error ?? "the dialog's field for the name was not found after going to the folder."
                }
            }
            if failure == nil {
                try? await Task.sleep(for: hands.settle)
                failure = await send("press_key", ["key": "return"], again: true)
            }
            if let failure {
                progress.silent = CuaWire.timedOut(failure)
                return progress.fail(index, said, explained(failure))
            }
            await follow(.keys(["cmd", "s"]), pid: pid, &progress)
            // The dialog is gone when its file was taken. One that stays took nothing: it is closed, so that
            // nothing is chosen in it by hand, and that is said.
            func open() async -> Bool {
                guard progress.windows.contains(where: { $0.id == dialog.window }) else { return false }
                let seen = await dialogue(pid: pid, window: dialog.window)
                return seen.error == nil && seen.found
            }
            var stays = await open()
            if stays {
                for _ in 0..<3 where stays {
                    _ = await send("press_key", ["key": "escape"])
                    try? await Task.sleep(for: hands.settle)
                    await follow(.keys(["cmd", "w"]), pid: pid, &progress)
                    stays = await open()
                }
                let done = dialog.saves ? "saved" : "opened or attached"
                let closed = stays ? "The dialog is still open: close it with {\"key\": \"escape\"}." : "Linda closed the dialog."
                if !stays { track.pickers.remove(dialog.window) }
                return progress.fail(index, said, "the dialog did not take \(path), and nothing was \(done). \(closed)" + CuaDirect.folders(hands.home()))
            }
            track.pickers.remove(dialog.window)
            track.pickers.remove(target.id)
            progress.done += 1
            let now = progress.target
            let what = dialog.saves ? "saved as \(path)" : "\(path) opened or attached"
            progress.lines.append("\(index + 1). \(said) done, \(what)" + (now.map { ": the window in front is now \(CuaCommand.listing([$0]))" } ?? ": the app has no window on the screen now"))
        }

        /// Reads a window for an open or save dialog.
        private func dialogue(pid: Int, window: Int) async -> (found: Bool, sheet: Bool, name: (row: Int, value: String)?, snapshot: String?, error: String?) {
            let answer = await ask("get_window_state", ["pid": .number(Double(pid)), "window_id": .number(Double(window)),
                                                        "include_screenshot": false, "max_elements": 400])
            if let error = answer["error"]?.string { return (false, false, nil, nil, error) }
            let seen = CuaDirect.fileDialog(answer["structured"]?["tree_markdown"]?.string ?? "")
            return (seen.found, seen.sheet, seen.name, answer["structured"]?["snapshot_id"]?.string, nil)
        }

        /// Key combinations that open or close a window in most apps, which takes the app a moment.
        static func opensWindow(_ command: CuaCommand) -> Bool {
            switch command {
            case .menu: return true
            case .keys(let keys): return keys.contains("cmd") && ["n", "w", "o", "t", "s", "p", "q", ","].contains(keys.last ?? "")
            default: return false
            }
        }

        /// Waits for the app's windows to change after a command that may change them, and goes on at once
        /// when they do. The window in front is then the one the next steps go to.
        private func follow(_ command: CuaCommand, pid: Int, _ progress: inout Progress) async {
            let before = Set(progress.windows.map(\.id)), front = progress.windows.first?.id
            let limit = Self.opensWindow(command) ? hands.settle * 2 : hands.settle / 4
            let step = Duration.milliseconds(50)
            var waited = Duration.zero
            while true {
                let now = await CuaRouter.windows(of: pid, hands: hands)
                if let error = now.error {
                    progress.silent = CuaWire.timedOut(error)
                    return
                }
                if Set(now.all.map(\.id)) != before || now.all.first?.id != front {
                    progress.windows = now.all
                    if progress.target?.id != now.usual?.id {
                        progress.target = now.usual
                        progress.moved = true
                    }
                    return
                }
                guard waited < limit else { return }
                try? await Task.sleep(for: step)
                waited += step
            }
        }

        /// Sends the steps that wait, as one list. `read`: the list also reads the window afterwards.
        private mutating func flush(_ progress: inout Progress, read: Bool) async {
            let pending = progress.pending
            guard let first = pending.first else { return }
            progress.pending = []
            progress.state = nil
            if let error = await aim(&progress) { return progress.fail(first.index, first.input.said, error) }
            guard let pid = track.pid, let target = progress.target else { return progress.fail(first.index, first.input.said, CuaRouter.noWindow) }
            if let refusal = await front(&progress) { return progress.fail(first.index, first.input.said, refusal) }
            if track.pickers.contains(target.id), let pick = pending.first(where: { CuaDirect.picks($0.input) }) {
                return progress.fail(pick.index, pick.input.said, CuaDirect.byPathOnly)
            }
            let size = track.pictureWidth.flatMap { width in track.pictureHeight.map { (width: width, height: $0) } }
            if let pointed = pending.first(where: { $0.input.point }) {
                guard let size, size.width > 0, target.id == track.window else { return progress.fail(pointed.index, pointed.input.said, noPicture) }
                // A click by position needs the service to have seen the window it goes to.
                let seen = await ask("get_window_state", ["pid": .number(Double(pid)), "window_id": .number(Double(target.id)),
                                                          "include_accessibility_tree": false, "screenshot_format": "jpeg"])
                if let error = seen["error"]?.string {
                    progress.silent = CuaWire.timedOut(error)
                    return progress.fail(pointed.index, pointed.input.said, explained(error))
                }
            }
            var steps: [JSONValue] = [], aimedBefore = false
            for item in pending {
                let input = item.input
                var arguments = input.arguments
                if input.tool.isEmpty {
                    steps.append(["expect": ["text": arguments["text"] ?? "", "timeout_ms": 3000]])
                    continue
                }
                if let row = input.row {
                    guard !progress.moved, target.id == track.window, let snapshot = track.snapshot else {
                        return progress.fail(item.index, input.said, progress.moved ? rowsMoved : noRows)
                    }
                    arguments["element_token"] = .string("\(snapshot):\(row)")
                }
                if input.point, let size {
                    arguments["coordinate_space"] = ["width": .number(Double(size.width)), "height": .number(Double(size.height))]
                }
                // A step that names its control goes to that control, wherever the keyboard is. Text and keys
                // without one go to the keyboard's focus: in the foreground as real keystrokes to the app at
                // the front, unless a step before them in this list has put the focus somewhere by itself.
                if input.tool != "set_value" {
                    let real = foreground && (input.point || (!input.aimed && !aimedBefore))
                    arguments["delivery_mode"] = real ? "foreground" : "background"
                    // A window with no text field (Calculator) gets typed text as key presses, and of presses
                    // sent all at once it took only the first: "1234*56=" left 1 on its display. With a
                    // moment between them all arrive. Only for short texts, where it costs half a second at most.
                    if real, input.tool == "type_text", !input.aimed, !input.point, (arguments["text"]?.string?.count ?? 0) <= CuaDirect.paced {
                        arguments["delay_ms"] = 20
                    }
                }
                if input.aimed { aimedBefore = true }
                steps.append([input.tool: .object(arguments)])
            }
            var call: [String: JSONValue] = ["pid": .number(Double(pid)), "window_id": .number(Double(target.id)), "steps": .array(steps)]
            if read { call["observe"] = ["max_elements": .number(Double(rows))] }
            let answer = await ask("run_steps", call)
            let results = answer["structured"]?["steps"]?.array ?? []
            var opened = false
            for (place, item) in pending.enumerated() {
                guard let result = results.first(where: { $0["index"]?.int == place }) ?? (place < results.count ? Optional(results[place]) : nil) else { break }
                let message = result["message"]?.string ?? ""
                if result["ok"]?.bool == true {
                    progress.done += 1
                    progress.lines.append("\(item.index + 1). \(item.input.said) done")
                    if message.contains("opened new window") || message.contains("Window change") { opened = true }
                } else {
                    let checks = (result["expect"]?.array ?? []).filter { $0["ok"]?.bool == false }.compactMap { $0["check"]?.string }
                    let why = message.isEmpty ? (checks.isEmpty ? "Cua Driver could not do it." : "not seen: " + checks.joined(separator: "; ")) : String(message.prefix(400))
                    progress.fail(item.index, item.input.said, explained(why))
                    break
                }
            }
            if !progress.failed, let error = answer["error"]?.string {
                // The list as a whole was refused, or took too long.
                progress.silent = CuaWire.timedOut(error)
                let at = min(results.count, pending.count - 1)
                progress.fail(pending[at].index, pending[at].input.said, explained(CuaWire.refusalPart(String(error.prefix(600)))))
            }
            guard !progress.failed, !progress.silent else { return }
            // A click can open or close a window (a sheet, a dialog), and the steps after it are for that one.
            let was = target.id
            if let error = await aim(&progress) {
                progress.lines.append("The app's windows afterwards: " + error)
                return
            }
            if read, !opened, progress.target?.id == was, answer["structured"]?["observation"]?["ok"]?.bool != false {
                progress.state = answer["structured"]?["observation"]?["state"]
            }
        }

        // MARK: Looking

        /// A look at a window of the chosen app: the one asked for, or the one the model was shown last, or
        /// the frontmost. `whole`: the window's list from the top, where otherwise only what changed is given.
        private mutating func see(window asked: Int?, _ looking: Looking, whole: Bool) async -> JSONValue {
            guard let pid = track.pid else { return ["error": .string(CuaRouter.noApp)] }
            let found = await CuaRouter.windows(of: pid, hands: hands)
            if let error = found.error { return ["error": .string(explained(error))] }
            guard let usual = found.usual else { return ["error": .string("The app has no window on the screen now. " + CuaWire.windowGoneHint)] }
            var target = usual
            if let asked {
                guard let named = found.all.first(where: { $0.id == asked }) else {
                    return ["error": .string(CuaRouter.cantShow(asked, others: found.all))]
                }
                target = named
            } else if let shown = track.window, let same = found.all.first(where: { $0.id == shown }) {
                target = same
            }
            var arguments: [String: JSONValue] = ["pid": .number(Double(pid)), "window_id": .number(Double(target.id)),
                                                  "include_screenshot": .bool(looking.picture), "max_elements": .number(Double(rows))]
            if looking.picture {
                arguments["screenshot_format"] = "jpeg"
                arguments["max_image_dimension"] = .number(Double(looking.width ?? 1280))
            }
            if looking.pictureOnly { arguments["include_accessibility_tree"] = false }
            if let query = looking.query { arguments["query"] = .string(query) }
            let changes = !whole && looking.query == nil && !looking.pictureOnly && target.id == track.window && track.snapshot != nil
            if changes { arguments["since"] = "latest" }
            var answer = await ask("get_window_state", arguments)
            if let error = answer["error"]?.string { return ["error": .string(explained(error))] }
            // Rows that came or went move the numbers of the rows after them, so the list is read anew.
            if changes, Self.renumbered(answer["structured"]) {
                arguments["since"] = nil
                arguments["include_screenshot"] = false
                let again = await ask("get_window_state", arguments)
                if again["error"] == nil { answer = ["text": again["text"] ?? "", "structured": again["structured"] ?? .null, "images": answer["images"] ?? []] }
            }
            let images = answer["images"] ?? []
            if looking.pictureOnly {
                track.view += 1
                track.window = target.id
                if let size = (images.array ?? []).compactMap(\.string).last.flatMap({ CuaCommand.pictureSize($0) }) {
                    track.pictureWidth = size.width
                    track.pictureHeight = size.height
                }
                return ["text": .string(Self.heading(view: track.view, window: target.id, title: target.title, app: nil) + "\n(The window's picture.)"), "images": images]
            }
            if let tree = answer["structured"]?["tree_markdown"]?.string {
                if CuaDirect.choosesFiles(tree) {
                    track.pickers.insert(target.id)
                } else if arguments["since"] == nil, looking.query == nil {
                    track.pickers.remove(target.id)
                }
            }
            guard let text = render(answer["structured"] ?? .null, whole: true, title: target.title) else { return ["error": .string(emptyWindow)] }
            if let size = (images.array ?? []).compactMap(\.string).last.flatMap({ CuaCommand.pictureSize($0) }) {
                track.pictureWidth = size.width
                track.pictureHeight = size.height
            }
            return ["text": .string(text), "images": images]
        }

        /// What a reading of a window says, for the model, and what Linda keeps of it. Nil when it has nothing
        /// to go by: a window that couldn't be read, or (unless `whole`) changes that moved the rows' numbers.
        private mutating func render(_ state: JSONValue, whole: Bool, title: String? = nil) -> String? {
            guard let window = state["window_id"]?.int, state["degraded"]?.bool != true else { return nil }
            let status = state["since_status"]?.string
            var body: String
            if status == "no_change" {
                body = "Nothing in the window's list changed."
                if let focused = state["focused_element"]?.string { body += " The keyboard is at \(Self.brief(focused, limit: 200))." }
            } else if status == "diff", let changed = state["tree_diff"]?.string {
                if !whole, Self.renumbered(state) { return nil }
                let lines = changed.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
                body = "What changed in the window (the other rows are as they were):\n" + Self.brief(lines, limit: viewLimit)
            } else {
                guard let tree = state["tree_markdown"]?.string, !tree.isEmpty else { return nil }
                body = Self.brief(tree, limit: viewLimit)
                let total = state["total_element_count"]?.int ?? 0, given = state["returned_element_count"]?.int ?? 0
                if state["truncated"]?.bool == true || (state["filtered_element_count"] == nil && total > given) {
                    body += "\n(The window has more than is listed here. To find a control or a text in it, look with cua_computer(query=\"word|word\").)"
                }
            }
            track.view += 1
            if window != track.window {
                track.pictureWidth = nil
                track.pictureHeight = nil
            }
            track.window = window
            if let snapshot = state["snapshot_id"]?.string { track.snapshot = snapshot }
            return Self.heading(view: track.view, window: window, title: state["window_title"]?.string ?? title, app: state["app_name"]?.string) + "\n" + body
        }

        /// Whether what changed between two readings added or removed rows.
        static func renumbered(_ state: JSONValue?) -> Bool {
            guard state?["since_status"]?.string == "diff" else { return false }
            return (state?["diff_counts"]?["added"]?.int ?? 0) + (state?["diff_counts"]?["removed"]?.int ?? 0) > 0
        }

        /// The line every view starts with. What reads a view goes by its start: "Current view N · window W".
        static func heading(view: Int, window: Int, title: String?, app: String?) -> String {
            var line = "Current view \(view) · window \(window)"
            if let title, !title.isEmpty { line += " \"\(title.replacingOccurrences(of: "\n", with: " ").prefix(80))\"" }
            if let app, !app.isEmpty { line += " (\(app))" }
            return line
        }

        /// The service's list of a window, made short: what only a program can use is left out (ids, the
        /// actions a control takes, help texts), rows that are the same in a row become one line (a ruler's
        /// fifteen markers), the indentation is one space a level, a long text keeps its start and its end,
        /// and the whole stops at `limit` characters.
        static func brief(_ tree: String, limit: Int) -> String {
            // A row starts a line with "- " after its indentation; a text of several lines goes on below it.
            var rows: [(indent: Int, number: Int?, text: String)] = []
            for line in tree.split(separator: "\n", omittingEmptySubsequences: false) {
                let indent = line.prefix { $0 == " " }.count
                let rest = line.dropFirst(indent)
                if let mark = rest.first, "-~+".contains(mark), rest.dropFirst().first == " " {
                    var text = String(rest)
                    var number: Int?
                    if let match = try? #/^([-~+]) \[(\d+)\] /#.prefixMatch(in: text) {
                        number = Int(match.2)
                        text = String(match.1) + " " + String(text[match.range.upperBound...])
                    }
                    rows.append((indent, number, text))
                } else if rows.isEmpty {
                    rows.append((0, nil, String(line)))
                } else {
                    rows[rows.count - 1].text += "\n" + line
                }
            }
            // The menu bar's names are of no use in a list: a menu command goes by its path.
            if let bar = rows.firstIndex(where: { $0.text.contains("AXMenuBar ") || $0.text.hasSuffix("AXMenuBar") }) {
                var end = bar + 1
                while end < rows.count, rows[end].indent > rows[bar].indent { end += 1 }
                rows.removeSubrange(bar..<end)
            }
            let unit = rows.map(\.indent).filter { $0 > 0 }.min() ?? 2
            var lines: [String] = []
            var place = 0
            while place < rows.count {
                let row = rows[place]
                let text = plain(row.text)
                var end = place + 1
                while end < rows.count, rows[end].indent == row.indent, rows[end].number != nil, row.number != nil, plain(rows[end].text) == text { end += 1 }
                let pad = String(repeating: " ", count: row.indent / max(unit, 1))
                let mark = String(text.prefix(2)), words = String(text.dropFirst(2))
                if end - place >= 3, let from = row.number, let to = rows[end - 1].number {
                    lines.append("\(pad)\(mark)[\(from)–\(to)] \(words) ×\(end - place)")
                    place = end
                } else {
                    lines.append(pad + mark + (row.number.map { "[\($0)] " } ?? "") + words)
                    place += 1
                }
            }
            var kept: [String] = [], used = 0
            for (index, line) in lines.enumerated() {
                guard used + line.count <= limit || index == 0 else {
                    kept.append("(… \(lines.count - index) more lines are not shown. To find a control or a text among them, look with cua_computer(query=\"word|word\").)")
                    break
                }
                kept.append(line)
                used += line.count + 1
            }
            return kept.joined(separator: "\n")
        }

        /// A row without what only a program can use, and with a long text cut in the middle. The service
        /// ends a row with one bracket of such things: [id=… help="…" enabled=false actions=[…] custom_actions=[…]].
        private static func plain(_ row: String) -> String {
            var text = row
            if text.hasSuffix("]"), let start = text.ranges(of: #/ \[\w+=/#).last {
                let inner = text[start.upperBound...].dropLast()
                let key = String(text[start]).dropFirst(2).dropLast()
                // What follows the first key, cut where the next key starts.
                var parts: [(key: String, value: String)] = []
                var name = String(key), from = inner.startIndex
                for match in inner.matches(of: #/ (\w+)=/#) {
                    parts.append((name, String(inner[from..<match.range.lowerBound])))
                    name = String(match.1)
                    from = match.range.upperBound
                }
                parts.append((name, String(inner[from...])))
                let kept = parts.filter { !["id", "help", "actions", "custom_actions"].contains($0.key) }.map { "\($0.key)=\($0.value)" }
                text = String(text[..<start.lowerBound]) + (kept.isEmpty ? "" : " [" + kept.joined(separator: " ") + "]")
            }
            if text.count > 700 {
                text = String(text.prefix(450)) + " … (\(text.count - 600) characters left out) … " + String(text.suffix(150))
            }
            return text
        }
    }

    /// The short of a window's list, as the model gets it.
    static func brief(_ tree: String, limit: Int = viewLimit) -> String { Work.brief(tree, limit: limit) }
}
