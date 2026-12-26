//
//  DesktopScreenModel.swift
//  Linda
//
//  Models that work a screen from pictures alone. They don't call tools: they get a screenshot and answer in a
//  text form of their own, with points on the picture they saw. Linda sends the screenshot, reads the answer,
//  turns its points into points of Cua Driver's picture and has Cua Driver act.
//
//  UI-TARS 1.5 (ByteDance-Seed/UI-TARS-1.5-7B) is the first. Its prompt, actions and coordinates are taken from
//  its own repository (github.com/bytedance/UI-TARS: codes/ui_tars/prompt.py, action_parser.py and
//  README_coordinates.md). Another such model is a new case of `DesktopModelMode` with its own prompt and reader.
//

import Foundation
import CoreGraphics

/// How the model chosen for desktop control works the screen.
nonisolated enum DesktopModelMode: String, CaseIterable, Sendable {
    /// Linda decides from the model's name.
    case automatic
    /// It calls Cua Driver's tools, as most chat models do.
    case tools
    /// It reads screenshots and answers in UI-TARS's own form.
    case uiTars

    static let key = "desktop.modelMode"

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .tools: "Tool calls"
        case .uiTars: "Screenshots (UI-TARS)"
        }
    }

    /// The way a model works by its name, when the name tells.
    static func detected(id: String, name: String) -> DesktopModelMode {
        let text = (id + " " + name).lowercased().replacingOccurrences(of: "_", with: "-")
        return text.contains("ui-tars") || text.contains("uitars") ? .uiTars : .tools
    }

    /// This choice for that model: never `.automatic`.
    func resolved(id: String, name: String) -> DesktopModelMode {
        self == .automatic ? Self.detected(id: id, name: name) : self
    }
}

/// What a screen-only model wants done next, in terms Cua Driver has.
nonisolated enum ScreenStep: Equatable {
    /// Actions for Cua Driver's `computer`, with points of its picture.
    case actions([JSONValue])
    case wait
    case finished(String)
    /// The model gave up and asked for the person, whom it can't reach from here.
    case askedUser
    /// Something Cua Driver can't do; the text tells the model what to do instead.
    case unsupported(String)
}

nonisolated enum UITars {
    /// The picture's widest side Linda asks Cua Driver for: a multiple of the model's 28-pixel patches.
    static let pictureWidth = 1288
    /// How many pictures stay in the conversation (the model's own agent keeps the last few).
    static let keptPictures = 3

    /// COMPUTER_USE_DOUBAO from codes/ui_tars/prompt.py, with the language filled in and one note added: the
    /// model learnt its shortcuts on Windows and Linux, so it is told that this is a Mac.
    static func prompt(_ instruction: String) -> String {
        """
        You are a GUI agent. You are given a task and your action history, with screenshots. You need to perform the next action to complete the task.

        ## Output Format
        ```
        Thought: ...
        Action: ...
        ```

        ## Action Space

        click(point='<point>x1 y1</point>')
        left_double(point='<point>x1 y1</point>')
        right_single(point='<point>x1 y1</point>')
        drag(start_point='<point>x1 y1</point>', end_point='<point>x2 y2</point>')
        hotkey(key='ctrl c') # Split keys with a space and use lowercase. Also, do not use more than 3 keys in one hotkey action.
        type(content='xxx') # Use escape characters \\', \\", and \\n in content part to ensure we can parse the content in normal python string format. If you want to submit your input, use \\n at the end of content.
        scroll(point='<point>x1 y1</point>', direction='down or up or right or left') # Show more information on the `direction` side.
        wait() #Sleep for 5s and take a screenshot to check for any changes.
        finished(content='xxx') # Use escape characters \\', \\", and \\n in content part to ensure we can parse the content in normal python string format.


        ## Note
        - Use English in `Thought` part.
        - Write a small plan and finally summarize your next action (with its target element) in one sentence in `Thought` part.
        - The computer is a Mac. Its shortcuts use cmd where Windows and Linux use ctrl: hotkey(key='cmd c') copies and hotkey(key='cmd v') pastes.

        ## User Instruction
        \(instruction)
        """
    }

    // MARK: Reading an answer

    enum Action: Equatable {
        case click(CGPoint), doubleClick(CGPoint), rightClick(CGPoint)
        case drag(CGPoint, CGPoint)
        case hotkey([String])
        case type(String)
        case scroll(CGPoint?, String)
        case wait
        case finished(String)
        /// `call_user()`: the model can't go on by itself and asks for the person.
        case callUser
        /// An action in the model's own form that Linda has no way to send, by its name: `hover`, `press`,
        /// `long_press` and the like.
        case unknown(String)
    }

    /// The thought and the action of an answer such as "Thought: … Action: click(point='<point>197 525</point>')".
    /// Points come in any of the forms the model's versions write: `<point>x y</point>`, `(x,y)`,
    /// `<|box_start|>(x,y)<|box_end|>`, or a box `[x1, y1, x2, y2]`, which counts as its middle.
    static func parse(_ answer: String) -> (thought: String, action: Action)? {
        // The action is where a line starts with "Action:". The words inside a sentence of the thought only
        // count when no line does.
        guard let marker = answer.range(of: #"(?m)^[ \t]*Action:"#, options: .regularExpression) ?? answer.range(of: "Action:") else { return nil }
        var thought = String(answer[..<marker.lowerBound])
        if let start = thought.range(of: "Thought:") { thought = String(thought[start.upperBound...]) }
        var call = answer[marker.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        // Only the first action of an answer is done, whether the next one follows a blank line or has an
        // "Action:" line of its own: the model is meant to look again after each.
        if let next = call.range(of: #"\n\n|\n[ \t]*(?:Action|Thought):"#, options: .regularExpression) { call = String(call[..<next.lowerBound]) }
        call = call.trimmingCharacters(in: CharacterSet(charactersIn: "` \n"))
        guard let open = call.firstIndex(of: "("), let close = call.lastIndex(of: ")"), open < close else { return nil }
        let name = call[..<open].trimmingCharacters(in: .whitespaces).lowercased()
        let arguments = Self.arguments(String(call[call.index(after: open)..<close]))
        func point(_ keys: String...) -> CGPoint? { keys.lazy.compactMap { arguments[$0].flatMap(Self.point) }.first }
        let action: Action
        switch name {
        case "click", "left_single":
            guard let p = point("point", "start_box") else { return nil }
            action = .click(p)
        case "left_double", "double_click":
            guard let p = point("point", "start_box") else { return nil }
            action = .doubleClick(p)
        case "right_single", "right_click":
            guard let p = point("point", "start_box") else { return nil }
            action = .rightClick(p)
        case "drag", "select":
            guard let from = point("start_point", "start_box"), let to = point("end_point", "end_box") else { return nil }
            action = .drag(from, to)
        case "hotkey":
            let keys = (arguments["key"] ?? arguments["hotkey"] ?? "").lowercased().split(whereSeparator: { " +".contains($0) }).map(String.init)
            guard !keys.isEmpty else { return nil }
            action = .hotkey(keys)
        case "type":
            action = .type(arguments["content"] ?? "")
        case "scroll":
            guard let direction = arguments["direction"]?.lowercased(), ["up", "down", "left", "right"].contains(direction) else { return nil }
            action = .scroll(point("point", "start_box"), direction)
        case "wait": action = .wait
        case "finished": action = .finished(arguments["content"] ?? "")
        case "call_user": action = .callUser
        default:
            // A call by a name Linda doesn't know is still an answer in the model's form: the model is told
            // that it can't be done and picks another. Words before a bracket are not.
            guard name.range(of: #"^[a-z][a-z0-9_]*$"#, options: .regularExpression) != nil else { return nil }
            action = .unknown(name)
        }
        return (thought.trimmingCharacters(in: .whitespacesAndNewlines), action)
    }

    /// `key='value'` pairs of a call, with the escapes of a Python string undone.
    static func arguments(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        let pattern = #"(\w+)\s*=\s*(?:'((?:\\.|[^'\\])*)'|"((?:\\.|[^"\\])*)")"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return out }
        let whole = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            let range = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 3)
            out[whole.substring(with: match.range(at: 1))] = unescaped(whole.substring(with: range))
        }
        return out
    }

    static func unescaped(_ text: String) -> String {
        var out = "", escaped = false
        for character in text {
            if escaped {
                out.append(character == "n" ? "\n" : character == "t" ? "\t" : character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                out.append(character)
            }
        }
        return out
    }

    /// The point a value names: two numbers, or the middle of a box of four.
    static func point(_ value: String) -> CGPoint? {
        guard let regex = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#) else { return nil }
        let whole = value as NSString
        let numbers = regex.matches(in: value, range: NSRange(location: 0, length: whole.length)).compactMap { Double(whole.substring(with: $0.range)) }
        switch numbers.count {
        case 2: return CGPoint(x: numbers[0], y: numbers[1])
        case 4: return CGPoint(x: (numbers[0] + numbers[2]) / 2, y: (numbers[1] + numbers[3]) / 2)
        default: return nil
        }
    }

    // MARK: Coordinates

    static let factor = 28.0, minPixels = 100.0 * 28 * 28, maxPixels = 16384.0 * 28 * 28

    /// The size the model sees a picture at (`smart_resize` of the model's code): both sides a multiple of 28
    /// and the pixel count kept within the model's range. Its points are in this size.
    static func seenSize(_ picture: CGSize) -> CGSize {
        let width = Double(picture.width), height = Double(picture.height)
        guard width > 0, height > 0 else { return picture }
        var w = max(factor, (width / factor).rounded() * factor), h = max(factor, (height / factor).rounded() * factor)
        if w * h > maxPixels {
            let beta = (width * height / maxPixels).squareRoot()
            w = (width / beta / factor).rounded(.down) * factor
            h = (height / beta / factor).rounded(.down) * factor
        } else if w * h < minPixels {
            let beta = (minPixels / (width * height)).squareRoot()
            w = (width * beta / factor).rounded(.up) * factor
            h = (height * beta / factor).rounded(.up) * factor
        }
        return CGSize(width: w, height: h)
    }

    /// A point of the model's as a point of the picture Linda sent, which is what Cua Driver takes. Cua Driver
    /// turns its picture's points into the screen's, so a 2x display needs nothing more here.
    static func picturePoint(_ point: CGPoint, picture: CGSize) -> [Int] {
        let seen = seenSize(picture)
        guard seen.width > 0, seen.height > 0 else { return [0, 0] }
        let x = (Double(point.x) / Double(seen.width) * Double(picture.width)).rounded()
        let y = (Double(point.y) / Double(seen.height) * Double(picture.height)).rounded()
        return [Int(min(max(x, 0), Double(picture.width) - 1)), Int(min(max(y, 0), Double(picture.height) - 1))]
    }

    // MARK: To Cua Driver

    static let keys: [String: String] = [
        "enter": "enter", "return": "enter", "tab": "tab", "esc": "escape", "escape": "escape", "space": "space",
        "backspace": "backspace", "delete": "delete", "del": "delete", "home": "home", "end": "end",
        "pageup": "pageup", "page_up": "pageup", "pgup": "pageup", "pagedown": "pagedown", "page_down": "pagedown", "pgdn": "pagedown",
        "up": "up", "down": "down", "left": "left", "right": "right",
        "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right",
    ]
    static let shortcuts = ["a": "select_all", "f": "find", "s": "save", "z": "undo"]
    static let commandKeys: Set<String> = ["ctrl", "control", "cmd", "command", "meta", "win"]

    /// A combination as the Mac has it. The model learnt its shortcuts on Windows and Linux and answers
    /// `ctrl c` for copy, which as the Control key does nothing here or something else (Control-K deletes to
    /// the end of the line). So ctrl before a letter is sent as cmd, with shift or option kept beside it. A
    /// combination that names cmd is already the Mac's, and ctrl with any other key (ctrl tab) is the same on both.
    static func onMac(_ keys: [String]) -> [String] {
        guard let key = keys.last, key.count == 1, ("a"..."z").contains(key), keys.contains("ctrl"), !keys.contains("cmd") else { return keys }
        return keys.map { $0 == "ctrl" ? "cmd" : $0 }
    }

    static func step(_ action: Action, picture: CGSize) -> ScreenStep {
        func at(_ point: CGPoint) -> JSONValue { .array(picturePoint(point, picture: picture).map { .number(Double($0)) }) }
        switch action {
        case .click(let p): return .actions([["click": ["point": at(p)]]])
        case .doubleClick(let p): return .actions([["double_click": ["point": at(p)]]])
        case .rightClick(let p): return .actions([["right_click": ["point": at(p)]]])
        case .drag(let from, let to):
            return .actions([["drag": .array((picturePoint(from, picture: picture) + picturePoint(to, picture: picture)).map { .number(Double($0)) })]])
        case .hotkey(let pressed):
            if pressed.count == 1, let key = keys[pressed[0]] { return .actions([["key": .string(key)]]) }
            if pressed.count == 2, commandKeys.contains(pressed[0]), let shortcut = shortcuts[pressed[1]] {
                return .actions([["shortcut": .string(shortcut)]])
            }
            // Any other combination goes to the CuaDriver app's service (CuaCommands.swift).
            if let keys = CuaCommand.combination(.array(pressed.map { .string($0) })) {
                return .actions([["keys": .array(onMac(keys).map { .string($0) })]])
            }
            return .unsupported("\(pressed.joined(separator: " ")) is not a key combination: name one key, with the modifiers held before it.")
        case .type(let content):
            // "\n" at the end of the content means: press enter after typing.
            let submits = content.hasSuffix("\n")
            let text = submits ? String(content.dropLast()) : content
            var actions: [JSONValue] = text.isEmpty ? [] : [["type": ["value": .string(text)]]]
            if submits { actions.append(["key": "enter"]) }
            return actions.isEmpty ? .wait : .actions(actions)
        case .scroll(let point, let direction):
            let p = picturePoint(point ?? CGPoint(x: seenSize(picture).width / 2, y: seenSize(picture).height / 2), picture: picture)
            return .actions([["scroll": ["x": .number(Double(p[0])), "y": .number(Double(p[1])), "direction": .string(direction), "amount": 5]]])
        case .wait: return .wait
        case .finished(let content): return .finished(content)
        case .callUser: return .askedUser
        case .unknown(let name):
            let instead = ["press", "keydown", "release", "keyup"].contains(name) ? " To press a key or a combination use hotkey(key='...')."
                : name == "hover" ? " To reach a control, click it." : ""
            return .unsupported("\(name) can't be done on this Mac, so nothing was sent.\(instead) Choose another action from the Action Space.")
        }
    }
}
