//
//  CuaCommands.swift
//  Linda
//
//  What Linda asks of the CuaDriver app's service beside its small set of tools (`apps`, `computer`): a command
//  of the menu bar, a key combination, a place for a window, the app at the front, a web address loaded in a
//  browser, and a click that moves the real pointer. The service is the part of Cua Driver that holds the Mac's permissions. `cua-driver mcp
//  --foreground` does not go through it: it runs the whole driver in the helper Linda started, inside Linda's
//  sandbox, where no other app can be read or pressed (his chats of 2026-12-24 got zero controls from every
//  window that way). So Linda never starts that, and sends these to the service instead.
//

import CoreGraphics
import Foundation
import ImageIO

nonisolated enum CuaCommand: Equatable {
    case menu([String])
    case keys([String])
    case place(Place)
    /// A web address to load in the chosen browser's window.
    case open(String)
    /// A click by position that goes through the front: `kind` is click, double_click or right_click.
    case click(kind: String, x: Int, y: Int)
    case drag([Int])

    enum Place: String, CaseIterable {
        case left, right, top, bottom, full, center

        /// "left half", "Left", "maximize", "fullscreen" as the models write them.
        init?(_ text: String) {
            let word = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " half", with: "").replacingOccurrences(of: "_half", with: "")
                .replacingOccurrences(of: "-half", with: "")
            switch word {
            case "fill", "maximize", "maximise", "max", "fullscreen", "full screen", "full_screen", "whole": self = .full
            case "centre", "middle": self = .center
            default:
                guard let place = Place(rawValue: word) else { return nil }
                self = place
            }
        }

        var said: String {
            switch self {
            case .left, .right, .top, .bottom: "on the \(rawValue) half of the screen"
            case .full: "over the whole screen"
            case .center: "in the middle of the screen"
            }
        }

        /// The window's new frame inside a screen's usable area (below the menu bar, beside the Dock).
        func frame(in area: CGRect) -> CGRect {
            let halfWidth = (area.width / 2).rounded(.down), halfHeight = (area.height / 2).rounded(.down)
            switch self {
            case .left: return CGRect(x: area.minX, y: area.minY, width: halfWidth, height: area.height)
            case .right: return CGRect(x: area.minX + halfWidth, y: area.minY, width: area.width - halfWidth, height: area.height)
            case .top: return CGRect(x: area.minX, y: area.minY, width: area.width, height: halfHeight)
            case .bottom: return CGRect(x: area.minX, y: area.minY + halfHeight, width: area.width, height: area.height - halfHeight)
            case .full: return area
            case .center:
                let width = (area.width * 0.7).rounded(.down), height = (area.height * 0.8).rounded(.down)
                return CGRect(x: area.minX + ((area.width - width) / 2).rounded(.down), y: area.minY + ((area.height - height) / 2).rounded(.down),
                              width: width, height: height)
            }
        }
    }

    // MARK: What the models write

    static let modifiers = ["cmd": "cmd", "command": "cmd", "⌘": "cmd", "meta": "cmd", "super": "cmd",
                            "shift": "shift", "⇧": "shift",
                            "option": "option", "opt": "option", "alt": "option", "⌥": "option",
                            "ctrl": "ctrl", "control": "ctrl", "⌃": "ctrl", "fn": "fn"]
    /// Names the models use for a key that Cua Driver calls something else.
    static let keyNames = ["return": "enter", "esc": "escape", "del": "delete", "page_up": "pageup", "page_down": "pagedown",
                           "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right", "spacebar": "space"]
    /// Shortcuts by name, beside the four Cua Driver's own `shortcut` takes.
    static let named = ["copy": ["cmd", "c"], "paste": ["cmd", "v"], "cut": ["cmd", "x"], "redo": ["cmd", "shift", "z"],
                        "new": ["cmd", "n"], "open": ["cmd", "o"], "close": ["cmd", "w"], "quit": ["cmd", "q"],
                        "new_tab": ["cmd", "t"], "new_window": ["cmd", "n"], "print": ["cmd", "p"], "reload": ["cmd", "r"],
                        "address": ["cmd", "l"], "address_bar": ["cmd", "l"]]

    /// The keys of a combination, modifiers first: from ["cmd", "n"], ["cmd+n"], "cmd+shift+n", "Cmd-N" or "⌘N".
    /// Nil when it names no key.
    static func combination(_ value: JSONValue?) -> [String]? {
        if let list = value?.array {
            let parts = list.compactMap(\.string)
            // A list of one element that holds the whole combination is read as the text it is.
            if parts.count == 1, let whole = combination(.string(parts[0])) { return whole }
            return ordered(parts)
        }
        guard let text = value?.string else { return nil }
        var spaced = text
        for symbol in ["⌘", "⇧", "⌥", "⌃"] { spaced = spaced.replacingOccurrences(of: symbol, with: symbol + "+") }
        // "cmd-n" is a combination; a lone "-" is the minus key.
        return ordered(spaced.split(whereSeparator: { $0 == "+" || $0 == " " || $0 == "," }).flatMap { piece -> [String] in
            let inner = piece.split(separator: "-", omittingEmptySubsequences: true).map(String.init)
            return inner.count > 1 && inner.dropLast().allSatisfy { modifiers[$0.lowercased()] != nil } ? inner : [String(piece)]
        })
    }

    /// The modifiers of a combination, then its one key, by the names Cua Driver has for them.
    private static func ordered(_ parts: [String]) -> [String]? {
        var held: [String] = [], keys: [String] = []
        for part in parts.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) where !part.isEmpty {
            if let modifier = modifiers[part] {
                if !held.contains(modifier) { held.append(modifier) }
            } else { keys.append(keyNames[part] ?? part) }
        }
        guard keys.count == 1 else { return nil }
        return held + keys
    }

    /// A menu path from ["File", "Save"], "File > Save" or ["File > Save"], with ›, → and -> read like >.
    static func path(_ value: JSONValue?) -> [String]? {
        let labels: [String]
        if let list = value?.array?.compactMap(\.string), list.count != 1 {
            labels = list
        } else if let text = value?.array?.first?.string ?? value?.string {
            // One element is never a whole path (it would name a menu, not a command), so it is split as well.
            labels = text.replacingOccurrences(of: "->", with: ">")
                .split(whereSeparator: { $0 == ">" || $0 == "›" || $0 == "→" || $0 == "▸" }).map(String.init)
        } else { return nil }
        let trimmed = labels.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A web address from "https://example.com/page", "example.com" or {"url": ...}. Nil for anything else: text
    /// with a space or a line break in it would be searched for, or sent before it was whole.
    static func address(_ value: JSONValue?) -> String? {
        guard let raw = value?.string ?? value?["url"]?.string ?? value?["address"]?.string else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        var full = text
        // A scheme is the letters before a "://" at the very start; one further on is part of the page's own address.
        let schemed = text.range(of: "://").map { mark in
            mark.lowerBound > text.startIndex && text[..<mark.lowerBound].allSatisfy { $0.isASCII && $0.isLetter }
        } ?? false
        if !schemed {
            // Without a scheme the host is what stands before the path. A colon in it is only a port's
            // ("javascript:..." is no address), while one further on ("/wiki/Category:Mountains") is the page's.
            let host = text.prefix { !"/?#".contains($0) }.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if host.count > 1 {
                guard !host[1].isEmpty, host[1].allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            }
            let labels = host[0].lowercased().split(separator: ".", omittingEmptySubsequences: false)
            let numbers: [Int] = labels.compactMap { label in label.allSatisfy { $0.isASCII && $0.isNumber } ? Int(label) : nil }
            // A word alone ("back", "TextEdit") is no address: a host is a name with a dot and letters after
            // the last one, or this Mac, or four numbers. The last two are asked without TLS, as they answer.
            let local = labels == ["localhost"] || (labels.count == 4 && numbers.count == 4 && numbers.allSatisfy { $0 <= 255 })
            let named = labels.count > 1 && labels.last?.contains(where: \.isLetter) == true
                && labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
            guard local || named else { return nil }
            full = (local ? "http://" : "https://") + text
        }
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false else { return nil }
        return full
    }

    /// The actions of a call: a list of them, one action by itself, or either of those written as a string of
    /// JSON. Empty when the call has none, and nil when `actions` is anything else.
    static func list(_ actions: JSONValue?) -> [JSONValue]? {
        guard let actions, !actions.isNull else { return [] }
        if let list = actions.array { return list }
        if actions.object != nil { return [actions] }
        guard case .string(let text) = actions, let decoded = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
        if let list = decoded.array { return list }
        return decoded.object != nil ? [decoded] : nil
    }

    /// Actions as the models write them, put right before anything is sent: an action written as a string of
    /// JSON (Muse-Glimmer did that, and Cua Driver sent nothing), and a key that is really a combination.
    static func normalized(_ actions: [JSONValue]) -> [JSONValue] {
        actions.map { action in
            var action = action
            if let text = action.string, let decoded = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), decoded.object != nil {
                action = decoded
            }
            guard let (kind, body) = action.object?.first.map({ ($0.key, $0.value) }), action.object?.count == 1 else { return action }
            switch kind {
            case "key":
                guard let name = body.string else { return action }
                let plain = keyNames[name.lowercased()] ?? name.lowercased()
                if CuaWire.keys.contains(plain) { return ["key": .string(plain)] }
                if let keys = combination(body) { return ["keys": .array(keys.map { .string($0) })] }
            case "shortcut":
                guard let name = body.string else { return action }
                if CuaWire.shortcuts.contains(name.lowercased()) { return ["shortcut": .string(name.lowercased())] }
                if let keys = named[name.lowercased().replacingOccurrences(of: " ", with: "_")] ?? combination(body) {
                    return ["keys": .array(keys.map { .string($0) })]
                }
            case "hotkey", "combo", "press":
                if let keys = combination(body) { return ["keys": .array(keys.map { .string($0) })] }
            case "navigate", "goto", "open_url", "url":
                return ["open": body]
            default: break
            }
            return action
        }
    }

    /// The keys of the actions the service does, in the order an action is asked for them.
    static let kinds = ["menu", "keys", "place", "open", "click", "double_click", "right_click", "drag"]

    /// The command an action is, when it is one the service does and not Cua Driver's small set of tools. A
    /// click by position is one only in the foreground, where it is to move the real pointer.
    static func command(for action: JSONValue, foreground: Bool) -> CuaCommand? {
        // Asked by name: a dictionary has no first key, so an action with a second key in it went either way.
        guard let object = action.object, let kind = kinds.first(where: { object[$0] != nil }), let body = object[kind] else { return nil }
        switch kind {
        case "menu": return path(body).map { .menu($0) }
        case "keys": return combination(body).map { .keys($0) }
        case "place": return (body.string ?? body["place"]?.string).flatMap { Place($0) }.map { .place($0) }
        case "open": return address(body).map { .open($0) }
        case "click", "double_click", "right_click":
            guard foreground, let point = (body["point"]?.array ?? body.array)?.compactMap(\.int), point.count == 2 else { return nil }
            return .click(kind: kind, x: point[0], y: point[1])
        case "drag":
            guard foreground, let points = body.array?.compactMap(\.int), points.count == 4 else { return nil }
            return .drag(points)
        default: return nil
        }
    }

    // MARK: What the service is asked

    /// The label Linda's calls to the service carry, so a click finds the picture taken just before it. Cua Driver
    /// writes it under its cursor, so it is Linda's name as Linda writes it.
    static let session = "Linda"

    /// The service's tools and arguments for this command on a window, in the order they are sent; none when it
    /// can't be asked. `size` is the size of the picture the points were read from; `frame` is where a placed
    /// window goes.
    func calls(pid: Int, window: Int, foreground: Bool, size: (width: Int, height: Int)? = nil, frame: CGRect? = nil) -> [(tool: String, arguments: [String: JSONValue])] {
        var arguments: [String: JSONValue] = ["pid": .number(Double(pid)), "window_id": .number(Double(window)), "session": .string(Self.session)]
        let delivery: JSONValue = foreground ? "foreground" : "background"
        func space() { if let size { arguments["coordinate_space"] = ["width": .number(Double(size.width)), "height": .number(Double(size.height))] } }
        switch self {
        case .menu(let path):
            arguments["path"] = .array(path.map { .string($0) })
            arguments["delivery_mode"] = delivery
            return [("invoke_menu", arguments)]
        case .keys(let keys):
            arguments["delivery_mode"] = delivery
            if keys.count == 1 {
                arguments["key"] = .string(keys[0])
                return [("press_key", arguments)]
            }
            arguments["keys"] = .array(keys.map { .string($0) })
            return [("hotkey", arguments)]
        case .open(let address):
            // ⌘L gives the address field the keyboard in every browser; setting the field's text does not, so
            // an Enter after it went to the page (his long test spent fifty steps on three addresses).
            arguments["delivery_mode"] = delivery
            var field = arguments, typing = arguments, load = arguments
            field["keys"] = ["cmd", "l"]
            typing["text"] = .string(address)
            load["key"] = "return"
            return [("hotkey", field), ("type_text", typing), ("press_key", load)]
        case .place:
            guard let frame else { return [] }
            arguments["x"] = .number(frame.minX)
            arguments["y"] = .number(frame.minY)
            arguments["width"] = .number(frame.width)
            arguments["height"] = .number(frame.height)
            return [("set_window_frame", arguments)]
        case .click(let kind, let x, let y):
            arguments["x"] = .number(Double(x))
            arguments["y"] = .number(Double(y))
            arguments["delivery_mode"] = "foreground"
            space()
            if kind == "double_click" { arguments["count"] = 2 }
            return [(kind == "right_click" ? "right_click" : "click", arguments)]
        case .drag(let points):
            arguments["from_x"] = .number(Double(points[0]))
            arguments["from_y"] = .number(Double(points[1]))
            arguments["to_x"] = .number(Double(points[2]))
            arguments["to_y"] = .number(Double(points[3]))
            arguments["delivery_mode"] = "foreground"
            space()
            return [("drag", arguments)]
        }
    }

    /// A click or a drag by position.
    var isPoint: Bool {
        switch self {
        case .click, .drag: true
        default: false
        }
    }

    /// The command in the model's words, for the line that says how it went.
    var said: String {
        switch self {
        case .menu(let path): "menu \(path.joined(separator: " › "))"
        case .keys(let keys): "keys \(keys.joined(separator: "+"))"
        case .place(let place): "window \(place.said)"
        case .open(let address): "open \(address)"
        case .click(let kind, let x, let y): "\(kind) at \(x), \(y)"
        case .drag(let points): "drag from \(points[0]), \(points[1]) to \(points[2]), \(points[3])"
        }
    }

    // MARK: What Cua Driver's answers name

    /// The app a choice named: "Selected Safari (pid 30684)." or a list's "Selected: 30684."
    static func selected(_ text: String) -> Int? {
        first(#"Selected [^\n]*?\(pid (\d+)\)"#, in: text) ?? first(#"Selected: (\d+)"#, in: text)
    }

    /// The window a view shows: "window_id=48018 pid=30684 size=1024x672".
    static func viewed(_ text: String) -> (window: Int, pid: Int, width: Int, height: Int)? {
        guard let match = try? #/window_id=(\d+) pid=(\d+) size=(\d+)x(\d+)/#.firstMatch(in: text),
              let window = Int(match.1), let pid = Int(match.2), let width = Int(match.3), let height = Int(match.4) else { return nil }
        return (window, pid, width, height)
    }

    /// The window a view shows, by the line every view has: "Current view 4 · window 48670". The line with
    /// window_id, pid and size only comes with a few answers (a query nothing matched), so going by that one
    /// alone left Linda without the window the model looks at, and a command went to the app's frontmost
    /// window: with two Safari windows, ⌘W meant for the empty one closed the tabs of the other.
    static func shown(_ text: String) -> Int? {
        first(#"(?m)^Current view \d+ · window (\d+)"#, in: text)
    }

    /// A data: picture's size in pixels.
    static func pictureSize(_ url: String) -> (width: Int, height: Int)? {
        guard let comma = url.firstIndex(of: ","), let data = Data(base64Encoded: String(url[url.index(after: comma)...])),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    private static func first(_ pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    /// A window of an app as the service's `list_windows` gives it. The title is nil when it gave none.
    nonisolated struct Window: Equatable, Sendable {
        var id: Int
        var bounds: CGRect
        var title: String?
    }

    /// The windows of an app that a command can go to, from the service's `list_windows`, the frontmost first:
    /// the ordinary windows and dialogs (layer 8, as an Open panel can be) on screen. `among` keeps it to those
    /// windows.
    static func windows(in listed: JSONValue?, among: Set<Int>? = nil) -> [Window] {
        let found = (listed?["windows"]?.array ?? []).enumerated().compactMap { place, window -> (window: Window, z: Int, place: Int)? in
            guard [0, 8].contains(window["layer"]?.int ?? -1), window["is_on_screen"]?.bool != false, window["kind"]?.isNull ?? true,
                  let id = window["window_id"]?.int, among?.contains(id) ?? true else { return nil }
            let bounds = window["bounds"]
            let frame = CGRect(x: bounds?["x"]?.double ?? 0, y: bounds?["y"]?.double ?? 0,
                               width: bounds?["width"]?.double ?? 0, height: bounds?["height"]?.double ?? 0)
            return (Window(id: id, bounds: frame, title: window["title"]?.string), window["z_index"]?.int ?? -1, place)
        }
        // The highest z_index is the frontmost; windows without one keep the order they were listed in.
        return found.sorted { $0.z != $1.z ? $0.z > $1.z : $0.place < $1.place }.map { $0.window }
    }

    /// The window of an app that a command goes to: the one the model was shown last, and nil when that one is
    /// no longer there, because the app's frontmost window may then be one the model never saw. When none was
    /// shown yet it is the frontmost.
    static func window(in listed: JSONValue?, last: Int?, among: Set<Int>? = nil) -> (id: Int, bounds: CGRect)? {
        let all = windows(in: listed, among: among)
        guard let chosen = last == nil ? all.first : all.first(where: { $0.id == last }) else { return nil }
        return (chosen.id, chosen.bounds)
    }

    /// Windows in a line for the model: 48020 "Untitled 2", 48031 "K2 - Wikipedia".
    static func listing(_ windows: [Window], titles: Bool = true) -> String {
        windows.map { window in
            guard titles, let title = window.title, !title.isEmpty else { return String(window.id) }
            return "\(window.id) \"\(title.replacingOccurrences(of: "\n", with: " ").prefix(60))\""
        }.joined(separator: ", ")
    }

    /// Cua Driver's "2/2 OK, 0 unattempted." at the head of an answer, with the actions Linda kept for the next
    /// call counted in: the model sent them in the same list.
    static func counted(_ text: String, waiting: Int) -> String {
        guard waiting > 0, let match = try? #/(\d+)/(\d+) OK, (\d+) unattempted\./#.prefixMatch(in: text),
              let ok = Int(match.1), let all = Int(match.2), let left = Int(match.3) else { return text }
        return "\(ok)/\(all + waiting) OK, \(left + waiting) unattempted." + String(text[match.range.upperBound...])
    }

    /// A view's "Windows: {...}" line with only the windows in `kept`. Linda's own green border and banner are
    /// windows of Linda too, and Cua Driver showed the banner instead of the chat.
    static func keepingWindows(_ kept: Set<Int>, in text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix("Windows: "), let listed = try? JSONDecoder().decode(JSONValue.self, from: Data(line.dropFirst(9).utf8)),
                  let windows = listed.object else { return String(line) }
            let own = windows.filter { Int($0.key).map(kept.contains) == true }
            guard own.count < windows.count, let data = try? JSONEncoder().encode(JSONValue.object(own)) else { return String(line) }
            return "Windows: " + String(decoding: data, as: UTF8.self)
        }.joined(separator: "\n")
    }
}

/// What Linda remembers of the connection between calls: the chosen app, the window last shown, and the size of
/// the picture a model's points are read from.
nonisolated struct CuaTrack: Equatable, Sendable {
    var pid: Int?
    var window: Int?
    var pictureWidth: Int?
    var pictureHeight: Int?
    /// The service's name for its last reading of the shown window: a row of it is "<snapshot>:<row>".
    var snapshot: String?
    /// How many views Linda has numbered in this task.
    var view = 0
    /// Windows seen to be an open dialog, where a file is chosen: there only a file's path chooses one.
    var pickers: Set<Int> = []
    /// The skills a call's answer has carried in this reply.
    var noted: Set<String> = []
}

/// What a call works with: Cua Driver's small set of tools and the service's own, both reached through the
/// CuaDriver app, and what only Linda knows of this Mac. Tests put their own in.
nonisolated struct CuaHands: Sendable {
    /// `apps` or `computer`: answers `text` and `images`, or `error`.
    var tools: @Sendable (String, [String: JSONValue]) async -> JSONValue
    /// One of the service's own tools: answers `text` and `structured`, or `error`.
    var service: @Sendable (String, [String: JSONValue]) async -> JSONValue
    /// The usable part of the screen a window is on (below the menu bar, beside the Dock), as the service counts.
    var area: @Sendable (CGRect) async -> CGRect?
    /// Linda's own process, its main window and its ordinary windows: its green border and Stop bar are windows
    /// of Linda too.
    var own: @Sendable () async -> (pid: Int, main: Int?, ordinary: Set<Int>)
    /// How long a command gets to show before the window is read again.
    var settle = Duration.milliseconds(500)
    /// Whether one of an app's menus is open on the screen now.
    var menuOpen: @Sendable (Int) async -> Bool = { _ in false }
    /// Whether an app is a web browser.
    var browser: @Sendable (Int) async -> Bool = { _ in true }
    /// Whether an app is the one at the front, where keys typed in the foreground go.
    var isFront: @Sendable (Int) async -> Bool = { _ in true }
    /// Whether something is at a path, and nil where this Mac won't tell Linda.
    var exists: @Sendable (String) -> Bool? = CuaHands.onDisk
    /// The person's home folder, which "~" stands for. Linda's own home is its container.
    var home: @Sendable () -> String = CuaHands.personsHome
    /// The skills the request's guide already carries.
    var told: @Sendable () -> Set<String> = { DesktopSkill.told }

    static func onDisk(_ path: String) -> Bool? {
        var info = stat()
        if stat(path, &info) == 0 { return true }
        return errno == ENOENT || errno == ENOTDIR ? false : nil
    }

    static func personsHome() -> String {
        if let entry = getpwuid(getuid()), let folder = entry.pointee.pw_dir { return String(cString: folder) }
        return NSHomeDirectory()
    }
}

/// One call of the Linda Computer Use tool, done with Cua Driver: which of the two sets of tools each part goes to.
nonisolated enum CuaRouter {
    static let noApp = "No app is chosen. Choose one with cua_apps (select a listed app or launch one), then send this again."
    static let noWindow = "This app has no window on screen now, and Cua Driver reaches an app's menus, keys and windows through one of its windows. Open one first: launching the app again with cua_apps usually brings one, and a dialog counts."
    /// What waits for the next call. The two sets of tools take a list each, so a list is done up to where the
    /// kind changes; what is of one kind does go together.
    static let apart = "not attempted: menu commands, key combinations, window placements and addresses to open cannot share a list with clicks and typing by row. Send the rest together in your next call, with the new view number."
    static let noBrowser = "Nothing was sent. {\"open\"} loads a web address in a browser, and the chosen app is not one. Choose the browser with cua_apps first, then send this again."
    /// In the foreground the keys of an address go to whichever app is at the front, which may be one of the
    /// person's own by then.
    static let notFront = "the browser is not at the front (the user may have switched apps), so nothing was typed. Choose it again with cua_apps and send this again."
    /// A command of the menu bar or a key combination can open or close a window, and what follows it in a list
    /// was written for the windows as they were: an address after ⌘N would be typed into the window before it.
    static let windowsChanged = "The app's windows changed (one opened or closed), so the rest was not sent; the view below shows the window now in front; send the rest in your next call."
    /// The app's frontmost window may be one the model never saw, so nothing goes to it in place of the one
    /// that is gone.
    static func shownGone(_ window: Int) -> String {
        "Nothing was sent: the window you were shown (\(window)) is no longer there. The app's windows now are below. Look at the one you mean with cua_computer (window=id) and send this again."
    }
    /// What stands before the view of the app's frontmost window, when the window Cua Driver would have shown
    /// is gone: a click on New Document closes the Open window it was in.
    static let nextWindow = "The window you were in can't be read any more; it has most likely closed. The view below is of the app's window that is in front now."
    /// A window the model asked for that Cua Driver's small tools can't show, a panel for one (TextEdit's Table).
    static func cantShow(_ window: Int, others: [CuaCommand.Window]) -> String {
        "Window \(window) can't be shown: it is a panel Cua Driver doesn't read, or it is closed. "
            + (others.isEmpty ? "The app has no other window on the screen."
               : "The app's windows that can be, the frontmost first: \(CuaCommand.listing(others, titles: false)). Look at one with cua_computer (window=id). What a panel sets can often be done with a menu command or typed instead.")
    }
    /// The app's only window gave nothing to read just now.
    static let notReadYet = "The window gave nothing to read just now; it may still be opening. Look again with cua_computer, and with wait_ms if it stays so."

    /// What Cua Driver said when it found the window gone, and nil when it showed a window: a view is the app's
    /// own text, which may have those words in it.
    static func gone(_ answer: JSONValue) -> String? {
        if let error = answer["error"]?.string { return CuaWire.windowGone(error) ? error : nil }
        guard let text = answer["text"]?.string, CuaCommand.shown(text) == nil, CuaWire.windowGone(text) else { return nil }
        return text
    }

    /// What Cua Driver said before it found the window gone: how the actions went.
    static func outcome(beforeGone text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.prefix { !CuaWire.windowGone(String($0)) }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What Cua Driver adds to a choice, which Linda has done already when the window comes with the answer.
    static let observeAdvice = "Observe it with computer({})."
    /// A menu that hangs open stops its app from answering: in his long test a path that named only the Format
    /// menu was sent, the menu stayed open, and every call after it ran into the limit.
    static let menuClosedHint = "That path opened a menu and left it open instead of picking a command, so its last name is a menu and not a command. Linda closed the menu again. Send the path down to the command itself, or do the step another way."
    static let menuStuckHint = "One of the app's menus is open on the screen, and the app does not answer while it is. Linda tried to close it and could not. Do not send anything more to this app: stop here and tell the user that a menu is open in it, and that pressing Escape or clicking an empty spot on the Mac closes it."
    static let menuWasOpenHint = "One of the app's menus was open on the screen, which stops the app from answering. Linda closed it. Look at the window again before you act."

    /// What Linda answers to a menu path that stops at the menu's own name, without sending it: picking it only
    /// opens the menu, which then hangs open.
    static func menuOnly(_ path: [String]) -> String? {
        guard path.count == 1 else { return nil }
        return "Nothing was sent. [\"\(path[0])\"] names a menu, not a command in it. A path goes from the menu's name down to the command, like [\"\(path[0])\", \"the command's exact name\"], and Linda does not open a menu only to show it, because an app stops answering while one of its menus hangs open. If you do not know the command's exact name, do the step another way: with a control in the window's list, with a key combination, or by typing."
    }
    /// Refusals of a click by position that say nothing was sent, so it may go the other way instead.
    static let unsent = ["screenshot_context_missing", "window_never_read", "px_capture_unavailable", "px_frame_mismatch", "stale_capture", "capture_"]

    static func usage(_ tool: String) -> String {
        switch tool {
        case "menu": "cua_menu needs the path of the menu command, from the menu's name to the item: path=[\"File\", \"Save\"]."
        case "keys": "cua_keys needs one key with the modifiers held before it: keys=[\"cmd\", \"n\"]."
        case "open": "{\"open\"} takes one web address with nothing else in it: {\"open\": \"https://example.com/page\"}."
        case "actions": "actions takes a list of actions, each an object with one key: actions=[{\"click\": {\"row\": 2}}, {\"key\": \"enter\"}]. Leave actions out to look at the window."
        default: "cua_window needs place: one of \(CuaCommand.Place.allCases.map(\.rawValue).joined(separator: ", "))."
        }
    }

    static func run(tool: String, arguments: [String: JSONValue], foreground: Bool, track: inout CuaTrack, hands: CuaHands) async -> JSONValue {
        let answer: JSONValue
        switch tool {
        case "apps": answer = await apps(arguments, foreground: foreground, track: &track, hands: hands)
        case "menu", "keys", "window":
            let action: JSONValue = tool == "menu" ? ["menu": arguments["path"] ?? .null]
                : tool == "keys" ? ["keys": arguments["keys"] ?? .null] : ["place": arguments["place"] ?? .null]
            guard let command = CuaCommand.command(for: action, foreground: foreground) else { return ["error": .string(usage(tool))] }
            if case .menu(let path) = command, let refusal = menuOnly(path) { return ["error": .string(refusal)] }
            answer = await perform([command], rest: 0, look: CuaWire.prepared(tool: "computer", arguments: [:]), foreground: foreground,
                                   track: &track, hands: hands) ?? ["error": .string(noWindow)]
        default: answer = await computer(arguments, foreground: foreground, track: &track, hands: hands)
        }
        return await unstuck(answer, track: track, foreground: foreground, hands: hands)
    }

    // MARK: A menu left open

    /// When Cua Driver took too long and one of the app's menus hangs open, that is why: Linda says so, and tries
    /// to close it, instead of leaving the model to send more into an app that can't answer.
    static func unstuck(_ answer: JSONValue, track: CuaTrack, foreground: Bool, hands: CuaHands) async -> JSONValue {
        guard let error = answer["error"]?.string, CuaWire.timedOut(error), !error.contains(menuStuckHint), let pid = track.pid,
              await hands.menuOpen(pid) else { return answer }
        let closed = await closeMenu(pid: pid, window: track.window, foreground: foreground, hands: hands)
        return ["error": .string(error + " " + (closed ? menuWasOpenHint : menuStuckHint))]
    }

    /// Presses Escape on an app whose menu hangs open, and once more when one is still there: a path that
    /// stopped at a submenu leaves the menu it is in open behind it. True when no menu of the app is open afterwards.
    static func closeMenu(pid: Int, window: Int?, foreground: Bool, hands: CuaHands) async -> Bool {
        var arguments: [String: JSONValue] = ["pid": .number(Double(pid)), "key": "escape", "session": .string(CuaCommand.session)]
        // The foreground way needs a window to go to.
        if let window {
            arguments["window_id"] = .number(Double(window))
            arguments["delivery_mode"] = foreground ? "foreground" : "background"
        }
        for _ in 0..<2 {
            _ = await hands.service("press_key", arguments)
            if await menuGone(pid: pid, within: hands.settle, hands: hands) { return true }
        }
        return false
    }

    /// Whether a menu command that Cua Driver reported as done left a menu open: a menu that was picked from
    /// closes within the moment its fading takes, so one that is still there after two waits hangs. Only asked
    /// when no menu of the app was on the screen before the command.
    static func leftMenuOpen(pid: Int, hands: CuaHands) async -> Bool {
        !(await menuGone(pid: pid, within: hands.settle * 2, hands: hands))
    }

    /// Whether no menu of an app is on the screen within a time: looked for at once, so a command that opened
    /// none costs no wait, and then every tenth of a second.
    static func menuGone(pid: Int, within limit: Duration, hands: CuaHands) async -> Bool {
        let step = Duration.milliseconds(100)
        var waited = Duration.zero
        while await hands.menuOpen(pid) {
            guard waited < limit else { return false }
            try? await Task.sleep(for: step)
            waited += step
        }
        return true
    }

    // MARK: Choosing an app

    private static func apps(_ arguments: [String: JSONValue], foreground: Bool, track: inout CuaTrack, hands: CuaHands) async -> JSONValue {
        let prepared = CuaWire.prepared(tool: "apps", arguments: arguments)
        var answer = await hands.tools("apps", prepared)
        guard let text = answer["text"]?.string else { return explained(answer, foreground: foreground) }
        let chooses = prepared["select"] != nil || prepared["launch"] != nil
        let named = CuaCommand.selected(text) ?? (chooses ? prepared["select"]?.int : nil)
        if let named, named != track.pid || chooses { track = CuaTrack(pid: named) }
        // In the foreground a chosen app comes to the front and stays there, so the person can watch.
        var fronting: String?, slow = false
        if foreground, chooses, let pid = track.pid {
            let listed = await hands.service("list_windows", ["pid": .number(Double(pid)), "session": .string(CuaCommand.session)])
            let window = CuaCommand.window(in: listed["structured"], last: nil)?.id
            let refusal = await front(pid, window: window, hands: hands)
            fronting = refusal == nil ? "It is at the front now." : CuaWire.focusNote
            slow = refusal.map { CuaWire.timedOut($0) } ?? false
            answer = ["text": .string(text + " " + (fronting ?? "")), "images": answer["images"] ?? []]
        }
        // The chosen app's window comes with the choice, so that seeing it takes no call of its own. An app that
        // was just launched may have no window yet: the choice is then answered as it is. One that took too long
        // to come to the front is not asked for its window as well.
        guard chooses, named != nil, !slow else { return answer }
        let view = await look(CuaWire.prepared(tool: "computer", arguments: [:]), track: &track, hands: hands)
        guard let seen = view["text"]?.string, !seen.isEmpty else { return answer }
        let chose = text.replacingOccurrences(of: " " + observeAdvice, with: "").replacingOccurrences(of: observeAdvice, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ["text": .string([chose, fronting].compactMap { $0 }.joined(separator: " ") + "\nIts window now:\n" + seen),
                "images": view["images"] ?? []]
    }

    /// Brings an app (and its window) to the front, to stay. Nil when it came; otherwise what Cua Driver said
    /// when it couldn't confirm that.
    static func front(_ pid: Int, window: Int?, hands: CuaHands) async -> String? {
        var arguments: [String: JSONValue] = ["pid": .number(Double(pid)), "session": .string(CuaCommand.session)]
        if let window { arguments["window_id"] = .number(Double(window)) }
        return (await hands.service("bring_to_front", arguments))["error"]?.string
    }

    // MARK: Seeing and acting

    private static func computer(_ arguments: [String: JSONValue], foreground: Bool, track: inout CuaTrack, hands: CuaHands,
                                 clicksInFront: Bool = true) async -> JSONValue {
        var arguments = CuaWire.prepared(tool: "computer", arguments: arguments)
        // Actions that can't be read are not answered with a look: the model would take them for done.
        guard let given = CuaCommand.list(arguments["actions"]) else { return ["error": .string("Nothing was sent. " + usage("actions"))] }
        let actions = CuaCommand.normalized(given)
        guard !actions.isEmpty else {
            arguments["actions"] = nil
            let answer = await look(arguments, track: &track, hands: hands)
            if arguments["stop"]?.bool == true { track = CuaTrack() }
            return explained(answer, foreground: foreground)
        }
        if let refusal = CuaWire.refusal(actions: actions) { return ["error": .string(refusal)] }
        let commands = actions.map { CuaCommand.command(for: $0, foreground: foreground && clicksInFront) }
        // The actions that go the same way as the first one; what follows them waits for the next call.
        let run = commands.prefix { ($0 == nil) == (commands[0] == nil) }.count
        if commands[0] != nil {
            // `query` goes with the look, so one call can open a page and read the part of it that is asked for.
            let looking = arguments.filter { ["format", "max_width", "image_only", "query"].contains($0.key) }
            if let answer = await perform(commands.prefix(run).compactMap { $0 }, rest: actions.count - run, look: looking,
                                          foreground: foreground, track: &track, hands: hands) {
                return answer
            }
            // Nothing was sent: the click goes the way it does in the background.
            return await computer(arguments, foreground: foreground, track: &track, hands: hands, clicksInFront: false)
        }
        arguments["actions"] = .array(Array(actions.prefix(run)))
        var raw = await hands.tools("computer", arguments)
        note(raw, track: &track)
        // The actions were sent, and the window they were sent in is gone when Cua Driver reads it again: how
        // they went is kept, and the app's window in front now is shown in place of "missing driver data".
        if let said = gone(raw), track.pid != nil {
            let went = outcome(beforeGone: said)
            let view = await look(arguments.filter { ["format", "max_width", "image_only", "query"].contains($0.key) }, track: &track, hands: hands)
            if var seen = view["text"]?.string {
                // Said once: the look says it itself when it had to ask for the app's windows.
                if !seen.hasPrefix(nextWindow) { seen = nextWindow + "\n" + seen }
                raw = ["text": .string(went.isEmpty ? seen : went + "\n" + seen), "images": view["images"] ?? []]
            } else if let error = view["error"]?.string, !CuaWire.windowGone(error) {
                raw = ["error": .string(went.isEmpty ? error : went + "\n" + error)]
            }
        }
        // Cua Driver's refusal is explained before Linda's own words are added to it: they are no part of what
        // it refused, and a word of theirs was once read as its reason.
        let answer = explained(raw, foreground: foreground)
        let waiting = actions.count - run
        guard waiting > 0 else { return answer }
        // What waits is said first, where it is read before the window's long list, and counted in.
        let said = "The last \(waiting) of your \(actions.count) actions were " + apart + "\n"
        if let text = answer["text"]?.string {
            return ["text": .string(said + CuaCommand.counted(text, waiting: waiting)), "images": answer["images"] ?? []]
        }
        if let error = answer["error"]?.string { return ["error": .string(said + CuaCommand.counted(error, waiting: waiting))] }
        return answer
    }

    /// A look at the chosen app's window. For Linda itself that is its main window, whatever Cua Driver would
    /// pick: in his chat it showed the Stop bar instead of the chat.
    private static func look(_ arguments: [String: JSONValue], track: inout CuaTrack, hands: CuaHands) async -> JSONValue {
        var arguments = arguments
        var mine: Set<Int>?
        if let pid = track.pid, arguments["stop"] == nil {
            let own = await hands.own()
            if own.pid == pid {
                mine = own.ordinary
                if arguments["window"] == nil, let main = own.main { arguments["window"] = .number(Double(main)) }
            }
        }
        var answer = await hands.tools("computer", arguments)
        if let pid = track.pid, arguments["stop"] == nil {
            answer = await regained(answer, asked: arguments, pid: pid, hands: hands)
        }
        if let mine {
            if let text = answer["text"]?.string {
                answer = ["text": .string(CuaCommand.keepingWindows(mine, in: text)), "images": answer["images"] ?? []]
            }
        }
        note(answer, track: &track)
        return answer
    }

    /// Cua Driver answers "missing driver data" for a window that is gone, and for one its small tools can't
    /// read. That was passed on as "the app has no window", also when the app had one: in his fourth long run
    /// a click on New Document closed TextEdit's Open window, the model was told that TextEdit had no window
    /// while the new document was open, and it lost its way from there. So the app is asked for its windows:
    /// with none the answer stays as it is, and otherwise the model gets the one in front, or is told which
    /// windows there are when it asked for one that can't be shown.
    private static func regained(_ answer: JSONValue, asked: [String: JSONValue], pid: Int, hands: CuaHands) async -> JSONValue {
        guard gone(answer) != nil else { return answer }
        // A window that opens in place of the closed one takes a moment to be there.
        try? await Task.sleep(for: hands.settle)
        let found = await windows(of: pid, hands: hands)
        guard found.error == nil, let usual = found.usual else { return answer }
        if let wanted = asked["window"]?.int {
            if wanted != usual.id || found.all.count > 1 {
                return ["error": .string(cantShow(wanted, others: found.all.filter { $0.id != wanted }))]
            }
            return ["error": .string(notReadYet)]
        }
        var again = asked
        again["window"] = .number(Double(usual.id))
        let second = await hands.tools("computer", again)
        guard let text = second["text"]?.string, gone(second) == nil else { return ["error": .string(notReadYet)] }
        return ["text": .string(nextWindow + "\n" + text), "images": second["images"] ?? []]
    }

    /// Keeps what an answer of Cua Driver's shows: the window, and the size of its picture.
    private static func note(_ answer: JSONValue, track: inout CuaTrack) {
        guard let text = answer["text"]?.string ?? answer["error"]?.string else { return }
        let viewed = CuaCommand.viewed(text)
        if let viewed {
            if track.pid == nil { track.pid = viewed.pid }
            guard viewed.pid == track.pid else { return }
        }
        // Most views name their window only in the line they start with, and they are views of the chosen app.
        guard let window = viewed?.window ?? (track.pid == nil ? nil : CuaCommand.shown(text)) else { return }
        let picture = (answer["images"]?.array ?? []).compactMap(\.string).last.flatMap { CuaCommand.pictureSize($0) }
        // An answer without a picture leaves the model with the picture it has of this window, and a point it
        // reads from that one is measured by that one's size, not by the window's.
        if picture != nil || window != track.window || track.pictureWidth == nil || track.pictureHeight == nil {
            track.pictureWidth = picture?.width ?? viewed?.width
            track.pictureHeight = picture?.height ?? viewed?.height
        }
        track.window = window
    }

    /// Cua Driver's refusal with what the model should do about it.
    static func explained(_ answer: JSONValue, foreground: Bool) -> JSONValue {
        guard let error = answer["error"]?.string else { return answer }
        return ["error": .string(CuaWire.explained(error, foreground: foreground))]
    }

    /// The windows of an app that a command can go to, the frontmost first, and the one a command goes to when
    /// the model was shown none: the frontmost, and for Linda itself its main window. `mine` is Linda's ordinary
    /// windows when the app is Linda: its green border and Stop bar are windows of Linda too, and are left out.
    static func windows(of pid: Int, hands: CuaHands) async -> (all: [CuaCommand.Window], usual: CuaCommand.Window?, mine: Set<Int>?, error: String?) {
        let own = await hands.own()
        let listed = await hands.service("list_windows", ["pid": .number(Double(pid)), "session": .string(CuaCommand.session)])
        if let error = listed["error"]?.string { return ([], nil, nil, error) }
        let mine = own.pid == pid ? own.ordinary : nil
        let all = CuaCommand.windows(in: listed["structured"], among: mine)
        let main = mine == nil ? nil : all.first(where: { $0.id == own.main })
        return (all, main ?? all.first, mine, nil)
    }

    /// Whether an app is at the front, asked once more after a moment when it is not: Linda hears of a new app
    /// at the front a little after it is one.
    static func atFront(_ pid: Int, hands: CuaHands) async -> Bool {
        if await hands.isFront(pid) { return true }
        try? await Task.sleep(for: hands.settle / 2)
        return await hands.isFront(pid)
    }

    /// Waits for the page an address loads, which shows in its window's title. The app's windows are asked for
    /// every half wait, sixteen times at most, and the new title is given once it was the same twice in a row,
    /// which is never sooner than one whole wait after Return. Nil when the title stayed as it was.
    static func loaded(pid: Int, window: Int, before: String?, hands: CuaHands) async -> String? {
        // With no title to tell a new page by, a page gets the time it got before titles were read.
        guard let before else {
            try? await Task.sleep(for: hands.settle * 4)
            return nil
        }
        var last: String?
        for _ in 0..<16 {
            try? await Task.sleep(for: hands.settle / 2)
            let listed = await hands.service("list_windows", ["pid": .number(Double(pid)), "session": .string(CuaCommand.session)])
            guard listed["error"] == nil else { return nil }
            let title = CuaCommand.windows(in: listed["structured"]).first(where: { $0.id == window })?.title
            if let title, !title.isEmpty, title != before, title == last { return title }
            last = title
        }
        return nil
    }

    /// Does commands through the service, one after the other until one fails, then reads the window again.
    /// Nil when the first is a click by position that the service would not send: nothing was done then.
    private static func perform(_ commands: [CuaCommand], rest: Int, look looking: [String: JSONValue], foreground: Bool,
                                track: inout CuaTrack, hands: CuaHands) async -> JSONValue? {
        guard let pid = track.pid else { return ["error": .string(noApp)] }
        let session: JSONValue = .string(CuaCommand.session)
        var found = await windows(of: pid, hands: hands)
        if let error = found.error { return ["error": .string(CuaWire.explained(error, foreground: foreground))] }
        guard let usual = found.usual else { return ["error": .string(noWindow)] }
        var looking = looking
        // The window the model was shown. Of Linda's own that is an ordinary one only: its main window stands
        // in for the green border and the Stop bar.
        var shown = track.window
        if let mine = found.mine, let window = shown, !mine.contains(window) { shown = nil }
        if let shown, !found.all.contains(where: { $0.id == shown }) {
            // The command was written for a window that is gone, so it goes to none: the model gets the app's
            // windows as they are, and the one in front, to say which it means.
            looking["window"] = .number(Double(usual.id))
            let view = await look(looking, track: &track, hands: hands)
            var text = shownGone(shown)
            if let seen = view["text"]?.string, !seen.isEmpty {
                // Titles are the app's own words, and what an app says comes after the view's first line.
                text += "\n" + seen + "\nThe app's windows now, the frontmost first: " + CuaCommand.listing(found.all) + "."
            } else {
                text += " They are, the frontmost first: " + CuaCommand.listing(found.all, titles: false) + "."
                if let error = view["error"]?.string { text += " The one in front could not be read: " + CuaWire.explained(error, foreground: foreground) }
            }
            return ["error": .string(text)]
        }
        let target = found.all.first(where: { $0.id == shown }) ?? usual
        let pointed = commands.contains(where: \.isPoint)
        let size = track.pictureWidth.flatMap { width in track.pictureHeight.map { (width: width, height: $0) } }
        if pointed, size == nil || target.id != track.window { return nil }
        // In the foreground the app is at the front for what acts on it; a window is placed where it is.
        if foreground, commands.contains(where: { if case .place = $0 { false } else { true } }) {
            // An app that doesn't answer this won't answer what follows either: one wait, not three.
            if let refusal = await front(pid, window: target.id, hands: hands), CuaWire.timedOut(refusal) { return ["error": .string(refusal)] }
        }
        // `failed`: a command was refused, which makes the answer an error. `frozen` and `late`: the app answers
        // nothing more, behind a menu that hangs open or after taking too long. `settled`: what the last command
        // did has had its time to show already.
        var lines: [String] = [], done = 0, failed = false, frozen = false, late = false, settled = false
        var stopped: String?, titles: [String] = []
        for (index, command) in commands.enumerated() {
            var frame: CGRect?
            if case .open = command {
                guard await hands.browser(pid) else {
                    lines.append("\(index + 1). \(command.said) error: \(noBrowser)")
                    failed = true
                    break
                }
                if foreground, !(await atFront(pid, hands: hands)) {
                    lines.append("\(index + 1). \(command.said) error: \(notFront)")
                    failed = true
                    break
                }
            }
            if case .place(let place) = command {
                guard let area = await hands.area(target.bounds) else {
                    lines.append("\(index + 1). \(command.said) error: Linda could not tell the size of the screen.")
                    failed = true
                    break
                }
                frame = place.frame(in: area)
            }
            if command.isPoint {
                // A click by position needs the service to have seen the window it goes to, in this session.
                let read = await hands.service("get_window_state", ["pid": .number(Double(pid)), "window_id": .number(Double(target.id)),
                                                                    "include_accessibility_tree": false, "screenshot_format": "jpeg", "session": session])
                if let error = read["error"]?.string {
                    // The other way would wait as long again on an app that took too long over this.
                    late = CuaWire.timedOut(error)
                    if index == 0, !late { return nil }
                    lines.append("\(index + 1). \(command.said) error: \(error)")
                    failed = true
                    break
                }
            }
            let calls = command.calls(pid: pid, window: target.id, foreground: foreground, size: size, frame: frame)
            guard !calls.isEmpty else {
                failed = true
                break
            }
            // A menu of the app that is on the screen before the command is not one the command left open.
            var menuBefore = false
            if case .menu = command { menuBefore = await hands.menuOpen(pid) }
            var answer: JSONValue = .null
            for (step, call) in calls.enumerated() {
                // What a step did (the address field taking the keyboard) is there before the next one is sent.
                if step > 0 { try? await Task.sleep(for: hands.settle / 2) }
                answer = await hands.service(call.tool, call.arguments)
                if answer["error"] != nil { break }
            }
            if let error = answer["error"]?.string {
                if command.isPoint, index == 0, unsent.contains(where: { error.localizedCaseInsensitiveContains($0) }) { return nil }
                lines.append("\(index + 1). \(command.said) error: \(CuaWire.explained(CuaWire.serviceRefusal(error, foreground: foreground), foreground: foreground))")
                late = CuaWire.timedOut(error)
                failed = true
                break
            }
            if case .menu = command, !menuBefore, await leftMenuOpen(pid: pid, hands: hands) {
                let closed = await closeMenu(pid: pid, window: target.id, foreground: foreground, hands: hands)
                lines.append("\(index + 1). \(command.said) error: \(closed ? menuClosedHint : menuStuckHint)")
                frozen = !closed
                failed = true
                break
            }
            done += 1
            settled = false
            if case .open = command {
                let before = found.all.first(where: { $0.id == target.id })?.title
                if let title = await loaded(pid: pid, window: target.id, before: before, hands: hands) {
                    let name = " (titled \"\(title.replacingOccurrences(of: "\n", with: " ").prefix(120))\")"
                    titles.append(name)
                    lines.append("\(index + 1). \(command.said) done: the page loaded\(name).")
                } else {
                    lines.append("\(index + 1). \(command.said) done: the address was typed into the address field and Return was pressed. The view below may still show the page before it; look again once it has loaded.")
                }
                settled = true
                continue
            }
            let detail = (answer["text"]?.string ?? "").split(separator: "\n").first.map { ": " + String($0.prefix(200)) } ?? ""
            lines.append("\(index + 1). \(command.said) done\(detail)")
            // A menu command or a key combination can open or close a window. What follows in the list was
            // written for the windows as they were, so it is only sent while they are the same ones.
            switch command {
            case .menu, .keys: break
            default: continue
            }
            guard index + 1 < commands.count else { break }
            try? await Task.sleep(for: hands.settle)
            settled = true
            let now = await windows(of: pid, hands: hands)
            if let error = now.error {
                stopped = "The app's windows could not be listed after that, so the rest was not sent: " + CuaWire.explained(error, foreground: foreground)
                late = CuaWire.timedOut(error)
                failed = true
                break
            }
            if Set(now.all.map(\.id)) != Set(found.all.map(\.id)) {
                stopped = windowsChanged
                looking["window"] = now.usual.map { JSONValue.number(Double($0.id)) }
                break
            }
            found = now
        }
        // What was done gets a moment to show before the window is read: half of it for a window that was only
        // placed, and none when nothing was done or the moment has passed already.
        if done > 0, !settled, !late, !frozen {
            let placed = commands.allSatisfy { if case .place = $0 { true } else { false } }
            try? await Task.sleep(for: placed ? hands.settle / 2 : hands.settle)
        }
        // An app behind a menu that hangs open answers no look either, and one that took too long over a command
        // would take as long over the look.
        let view: JSONValue = frozen || late ? .null : await look(looking, track: &track, hands: hands)
        // The count is of the whole list the model sent, with what Linda kept for the next call.
        let all = commands.count + rest
        var text = "\(done)/\(all) OK, \(all - lines.count) unattempted.\n" + lines.joined(separator: "\n")
        // A page's title is the page's own words. In an error they are left out: what stands before the view
        // there is read as Linda's and Cua Driver's account of what went wrong.
        if failed { for title in titles { text = text.replacingOccurrences(of: title, with: "") } }
        if let stopped { text += "\n" + stopped }
        if rest > 0 { text += "\nThe last \(rest) of your \(all) actions were " + apart }
        if let seen = view["text"]?.string, !seen.isEmpty { text += "\n" + seen }
        else if let error = view["error"]?.string { text += "\nThe window could not be read afterwards: " + CuaWire.explained(error, foreground: foreground) }
        if failed { return ["error": .string(text)] }
        return ["text": .string(text), "images": view["images"] ?? []]
    }
}
