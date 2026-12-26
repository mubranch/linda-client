//
//  DesktopTool.swift
//  Linda
//
//  A desktop tool's calls as a reply shows them: what each did, and the screenshot it returned. Open Terminal's
//  `manage_desktop` (Tether) and Cua Driver's `apps` and `computer` (through the Linda Computer Use tool).
//

import Foundation
import CoreGraphics

enum DesktopTool {
    static let name = "manage_desktop"

    /// Whose tool an output item calls, or nil when it isn't a use of a screen. Both are read whatever is
    /// chosen in Settings, so a chat from before the choice changed still shows what was done.
    static func driver(of item: JSONValue) -> DesktopDriver? {
        guard ["function_call", "tool"].contains(item["type"]?.string ?? "") else { return nil }
        let name = item["name"]?.string ?? ""
        if name == Self.name || name.hasSuffix("_" + Self.name) { return .tether }
        return CuaTool.driverTool(name) == nil ? nil : .cua
    }

    /// Whether an output item is the model using a machine's screen.
    static func isCall(_ item: JSONValue) -> Bool { driver(of: item) != nil }

    /// Whose tool a reply used last.
    static func driver(in items: [JSONValue]) -> DesktopDriver? {
        items.last { isCall($0) }.flatMap { driver(of: $0) }
    }

    /// One thing a call did on the screen, from its arguments.
    struct Action: Equatable {
        /// "Clicked", "Typed", "Took a screenshot".
        var verb: String
        /// "Clicking", for the line shown while it runs.
        var active: String
        /// What it acted on: "at 400, 300", "“hello”", "command+c".
        var target: String

        var text: String { target.isEmpty ? verb : "\(verb) \(target)" }
        var activeText: String { target.isEmpty ? active : "\(active) \(target)" }
    }

    /// What a call did, in order. A call that only looks is one "Took a screenshot".
    static func actions(of item: JSONValue) -> [Action] {
        if driver(of: item) == .cua {
            return cuaActions(tool: CuaTool.driverTool(item["name"]?.string ?? "") ?? "computer",
                              arguments: SubAgent.json(item["arguments"]))
        }
        return actions(arguments: SubAgent.json(item["arguments"]))
    }

    // MARK: Cua Driver

    /// What a call of Cua Driver's `apps` or `computer` did, in order. `computer` with no actions only looks.
    static func cuaActions(tool: String, arguments: JSONValue?) -> [Action] {
        guard let arguments, arguments.object != nil else {
            return [Action(verb: "Used the desktop", active: "Using the desktop", target: "")]
        }
        if tool == "task" {
            return [Action(verb: "Worked on the Mac", active: "Working on the Mac", target: (arguments["task"]?.string).map { "“\(shortened($0))”" } ?? "")]
        }
        // The tool's own functions for what is an action of `computer` on an older copy of it.
        if tool == "menu" { return [cuaAction(["menu": arguments["path"] ?? .null])] }
        if tool == "keys" { return [cuaAction(["keys": arguments["keys"] ?? .null])] }
        if tool == "window" { return [cuaAction(["place": arguments["place"] ?? .null])] }
        if tool == "apps" {
            if let name = arguments["launch"]?.string, !name.isEmpty {
                return [Action(verb: "Opened", active: "Opening", target: name)]
            }
            if arguments["select"]?.int != nil { return [Action(verb: "Chose an app", active: "Choosing an app", target: "")] }
            return [Action(verb: "Listed the apps", active: "Listing the apps", target: "")]
        }
        let list = arguments["actions"]?.array ?? []
        if list.isEmpty {
            if arguments["stop"]?.bool == true { return [Action(verb: "Let go of the app", active: "Letting go of the app", target: "")] }
            if arguments["window"]?.int != nil { return [Action(verb: "Switched window", active: "Switching window", target: "")] }
            // A look is the list of controls; a picture comes only when the model asks for one.
            if arguments["screenshot"]?.bool == true { return [Action(verb: "Took a screenshot", active: "Taking a screenshot", target: "")] }
            return [Action(verb: "Looked at the app", active: "Looking at the app", target: "")]
        }
        return CuaCommand.normalized(list).map { cuaAction($0) }
    }

    /// A control as Cua Driver takes it: a row of the last view, a name or a point; bare or as a one-key object.
    private static func cuaControl(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let point = value["point"]?.array ?? value.array, point.count == 2, let x = point[0].int, let y = point[1].int {
            return "at \(x), \(y)"
        }
        if let name = value["name"]?.string ?? value.string, !name.isEmpty { return "“\(shortened(name, limit: 40))”" }
        if let row = value["row"]?.int ?? value.int { return "control \(row)" }
        return ""
    }

    private static func cuaAction(_ value: JSONValue) -> Action {
        guard let (kind, body) = value.object?.first.map({ ($0.key, $0.value) }) else {
            return Action(verb: "Used the desktop", active: "Using the desktop", target: "")
        }
        func text(_ body: JSONValue) -> String { "“\(shortened(body["value"]?.string ?? body.array?.last?.string ?? ""))”" }
        switch kind {
        case "click": return Action(verb: "Clicked", active: "Clicking", target: cuaControl(body))
        case "double_click": return Action(verb: "Double-clicked", active: "Double-clicking", target: cuaControl(body))
        case "right_click": return Action(verb: "Right-clicked", active: "Right-clicking", target: cuaControl(body))
        case "hover": return Action(verb: "Moved the pointer", active: "Moving the pointer", target: cuaControl(body).replacingOccurrences(of: "at ", with: "to "))
        case "type": return Action(verb: "Typed", active: "Typing", target: text(body))
        case "set": return Action(verb: "Entered", active: "Entering", target: text(body))
        case "insert": return Action(verb: "Typed", active: "Typing", target: "“\(shortened(body.string ?? ""))”")
        case "key", "shortcut": return Action(verb: "Pressed", active: "Pressing", target: body.string ?? "")
        case "menu":
            return Action(verb: "Chose", active: "Choosing", target: (CuaCommand.path(body) ?? []).joined(separator: " › "))
        case "keys":
            return Action(verb: "Pressed", active: "Pressing", target: (CuaCommand.combination(body) ?? []).joined(separator: "+"))
        case "place":
            let place = (body.string ?? body["place"]?.string).flatMap { CuaCommand.Place($0) }
            return Action(verb: "Put the window", active: "Putting the window", target: place?.said ?? "")
        case "open":
            return Action(verb: "Opened", active: "Opening", target: shortened(CuaCommand.address(body) ?? body.string ?? "", limit: 60))
        case "scroll":
            let direction = body["direction"]?.string ?? body.array?.dropFirst(2).first?.string ?? "down"
            return Action(verb: "Scrolled \(direction)", active: "Scrolling \(direction)", target: "")
        case "drag":
            let p = (body.array ?? []).compactMap(\.int)
            return Action(verb: "Dragged", active: "Dragging", target: p.count == 4 ? "from \(p[0]), \(p[1]) to \(p[2]), \(p[3])" : "")
        case "expect": return Action(verb: "Waited for", active: "Waiting for", target: "“\(shortened(body.string ?? ""))”")
        case "file":
            let path = body.string ?? body["path"]?.string ?? ""
            return Action(verb: "Went to the file", active: "Going to the file", target: shortened((path as NSString).lastPathComponent, limit: 60))
        default: return Action(verb: "Used the desktop", active: "Using the desktop", target: kind)
        }
    }

    // MARK: Tether

    static func actions(arguments: JSONValue?) -> [Action] {
        // Arguments still being written (the call is streaming) say nothing yet.
        guard let arguments, arguments.object != nil else {
            return [Action(verb: "Used the desktop", active: "Using the desktop", target: "")]
        }
        let list = arguments["actions"]?.array ?? []
        if arguments["method"]?.string != "update" || list.isEmpty {
            return [Action(verb: "Took a screenshot", active: "Taking a screenshot", target: "")]
        }
        return list.map { action($0) }
    }

    private static func action(_ value: JSONValue) -> Action {
        func point(_ x: String, _ y: String) -> String? {
            guard let x = value[x]?.int, let y = value[y]?.int else { return nil }
            return "\(x), \(y)"
        }
        let at = point("x", "y").map { "at \($0)" } ?? ""
        let button = value["button"]?.string ?? "left"
        switch value["action"]?.string ?? "" {
        case "click":
            switch button {
            case "right": return Action(verb: "Right-clicked", active: "Right-clicking", target: at)
            case "middle": return Action(verb: "Middle-clicked", active: "Middle-clicking", target: at)
            default: return Action(verb: "Clicked", active: "Clicking", target: at)
            }
        case "double_click":
            return Action(verb: "Double-clicked", active: "Double-clicking", target: at)
        case "move":
            return Action(verb: "Moved the pointer", active: "Moving the pointer", target: point("x", "y").map { "to \($0)" } ?? "")
        case "drag":
            let from = point("x", "y").map { "from \($0)" }, to = point("to_x", "to_y").map { "to \($0)" }
            return Action(verb: "Dragged", active: "Dragging", target: [from, to].compactMap { $0 }.joined(separator: " "))
        case "scroll":
            let direction = value["direction"]?.string ?? "down"
            return Action(verb: "Scrolled \(direction)", active: "Scrolling \(direction)", target: at)
        case "type":
            return Action(verb: "Typed", active: "Typing", target: "“\(shortened(value["text"]?.string ?? ""))”")
        case "key":
            return Action(verb: "Pressed", active: "Pressing", target: value["key"]?.string ?? "")
        case let other:
            return Action(verb: "Used the desktop", active: "Using the desktop", target: other)
        }
    }

    /// Typed text on one line, cut to a readable length.
    static func shortened(_ text: String, limit: Int = 60) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > limit ? line.prefix(limit) + "…" : line
    }

    /// The screenshots a call returned, as addresses the app can load: a file on the server
    /// (`/api/v1/files/<id>/content`, which is how a saved chat keeps them) or the picture itself as a
    /// `data:` address (a chat that isn't saved). Open WebUI hands them to the model as `input_image` parts
    /// of the call's output; older replies carry them as the output's `files`.
    static func screenshots(of item: JSONValue, in items: [JSONValue]) -> [String] {
        guard let id = item["call_id"]?.string ?? item["id"]?.string,
              let output = items.first(where: { $0["type"]?.string == "function_call_output" && $0["call_id"]?.string == id })
        else { return [] }
        let parts = (output["output"]?.array ?? []).compactMap { part -> String? in
            guard part["type"]?.string == "input_image" else { return nil }
            return part["image_url"]?.string ?? part["image_url"]?["url"]?.string
        }
        let files = (output["files"]?.array ?? []).compactMap { file -> String? in
            file["type"]?.string == "image" ? file["url"]?.string : nil
        }
        return (parts + files).filter { !$0.isEmpty }
    }

    /// What the call answered besides the picture, when it says something: an error, most of the time.
    /// The server's stand-in for a picture ("manage_desktop: Image file read successfully.") says nothing.
    static func note(of item: JSONValue, in items: [JSONValue]) -> String? {
        guard let text = SubAgent.output(for: item, in: items)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, !text.hasSuffix("Image file read successfully."), text != "[image]" else { return nil }
        // Cua Driver answers every look with the list of controls: that is for the model. Only an error is shown.
        if driver(of: item) == .cua, !text.hasPrefix("Error") { return nil }
        return text
    }

    /// Whether a reply used a machine's screen.
    static func used(in items: [JSONValue]) -> Bool { items.contains { isCall($0) } }

    /// Whether a use of the desktop is running now (a call without its answer yet): a reply stopped then
    /// could leave an action half done.
    static func actionRunning(in items: [JSONValue]) -> Bool {
        let answered = Set(items.filter { $0["type"]?.string == "function_call_output" }.compactMap { $0["call_id"]?.string })
        return items.contains { item in
            guard isCall(item), item["status"]?.string == "in_progress" else { return false }
            guard let id = item["call_id"]?.string ?? item["id"]?.string else { return true }
            return !answered.contains(id)
        }
    }

    /// What the model is doing on the screen right now, for the Stop bar: the running call's first action,
    /// or the last call's when none runs.
    static func currentAction(in items: [JSONValue]) -> String? {
        let calls = items.filter { isCall($0) }
        guard let call = calls.last(where: { $0["status"]?.string == "in_progress" }) ?? calls.last else { return nil }
        let running = call["status"]?.string == "in_progress"
        let actions = actions(of: call)
        guard let shown = running ? actions.first : actions.last else { return nil }
        return running ? shown.activeText : shown.text
    }
}

/// A note the person gives the model while it uses the screen ("steering"). Open WebUI has no way to put a
/// message into a running reply, so the note is sent as a message of its own: the reply is stopped between
/// two uses of the desktop, never in the middle of one, and the note follows as the next turn.
nonisolated enum DesktopSteer {
    /// The longest a note waits for the running use of the desktop to finish before the reply is stopped anyway.
    static let longestWait: TimeInterval = 10
    /// A recording shorter than this is a key touched by accident, not a note.
    static let shortestRecording: TimeInterval = 0.4

    enum Step: Equatable {
        /// No reply is running: the note is just sent.
        case send
        /// A use of the desktop is running: wait for it to finish.
        case wait
        /// Between two uses of the desktop, or waited long enough: stop the reply, then send the note.
        case stop
    }

    /// What to do next with a note, asked again until it isn't `wait`.
    static func step(streaming: Bool, actionRunning: Bool, waited: TimeInterval, longestWait: TimeInterval = longestWait) -> Step {
        guard streaming else { return .send }
        return actionRunning && waited < longestWait ? .wait : .stop
    }

    /// What was said or typed, as it is sent: the person's own words, trimmed; nil when there is nothing to send.
    static func note(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// What the bar is doing.
    enum Mode: Equatable {
        /// The model works; the bar offers Steer, the microphone and Stop.
        case working
        /// Steer was asked for: the reply is being stopped between two uses of the desktop.
        case pausing
        /// The reply is stopped and the text field has the keyboard.
        case typing
        /// The microphone records while the key is held; the model keeps working.
        case listening
        /// What was said is being turned into text.
        case transcribing
        /// The note waits for the running use of the desktop to finish, then goes out.
        case sending(String)
        /// Esc in the text field: the reply stopped for it is being asked to go on.
        case resuming
    }

    /// The bar's first line.
    static func title(_ mode: Mode) -> String {
        switch mode {
        case .working: "Linda is using this Mac"
        case .pausing: "Pausing…"
        case .typing: "Paused"
        case .listening: "Listening"
        case .transcribing: "Transcribing…"
        case .sending: "Sending"
        case .resuming: "Continuing…"
        }
    }

    /// Whether the bar must stay up although no reply is running: between stopping one and the note starting the next.
    static func holdsBar(_ mode: Mode) -> Bool { mode != .working }

    /// Whether ending the typed note without sending asks the model to go on: only when opening the field stopped a reply.
    static func resumesOnCancel(stoppedReply: Bool) -> Bool { stoppedReply }
}

/// What the live card's header and the screen's own window say is going on.
nonisolated enum DesktopStatus {
    /// The connection to the screen, as far as the words go.
    enum Screen: Equatable { case connecting, reconnecting, live, failed }

    /// One line: who has the screen and, while the model works, what it is doing on it
    /// ("Linda is working · Clicking at 400, 300"). A screen nobody is using is just "Live".
    static func text(controlling: Bool, screen: Screen, working: Bool, action: String? = nil) -> String {
        if controlling { return "You're in control" }
        switch screen {
        case .failed: return "Can't show the screen"
        case .connecting: return "Connecting…"
        case .reconnecting: return "Reconnecting…"
        case .live:
            guard working else { return "Live" }
            guard let action, !action.isEmpty else { return "Linda is working" }
            return "Linda is working · \(action)"
        }
    }

    /// The keys that hand control back, as a hint shows them.
    static let handBackKeys = ["⌃", "⌘", "esc"]

    /// Under the screen while the person is in control: where their input goes, and what taking over did.
    /// Taking over stops the reply (it is not paused), and Hand Back sends a message asking the model to go on.
    static func controlNote(device: String, stoppedReply: Bool) -> String {
        let goes = "Your clicks, scrolling and typing go to \(device)."
        return stoppedReply ? goes + " Linda's reply was stopped. Hand Back asks Linda to look at the screen again and continue." : goes
    }

    /// The window's subtitle: the status, and while in control the way out by keyboard.
    static func windowSubtitle(controlling: Bool, stoppedReply: Bool, status: String) -> String {
        guard controlling else { return status }
        return status + (stoppedReply ? " · Reply stopped" : "") + " · ⌃⌘Esc hands back"
    }
}

/// Sizes of the screen's card in a reply and of its own window.
nonisolated enum DesktopLayout {
    /// The tallest the screen gets in a reply.
    static let cardMaxHeight: CGFloat = 360
    /// The narrowest the screen's own window gets.
    static let windowMinWidth: CGFloat = 480

    /// Width over height; a screen of no known size counts as 16:10.
    static func aspect(_ picture: CGSize) -> CGFloat {
        picture.width > 0 && picture.height > 0 ? picture.width / picture.height : 1.6
    }

    /// How wide the card is, and the one-line rows that stand in for it, so folding it doesn't move the reply.
    static func cardWidth(picture: CGSize) -> CGFloat { (cardMaxHeight * aspect(picture)).rounded() }

    /// The window's content for a picture: as wide as it was (never under the minimum), in the picture's shape,
    /// and no larger than the room the screen leaves.
    static func windowContent(picture: CGSize, width: CGFloat, fitting room: CGSize) -> CGSize {
        let aspect = aspect(picture)
        var wide = max(windowMinWidth, width)
        if room.width > 0, room.height > 0 { wide = min(wide, room.width, room.height * aspect) }
        return CGSize(width: wide.rounded(), height: (wide / aspect).rounded())
    }
}
