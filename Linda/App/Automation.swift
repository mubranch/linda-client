#if DEBUG && os(macOS)
import AppKit
import SwiftUI
import CoreSpotlight

/// DEBUG only, and off unless Linda is launched with `-LindaAutomation <port>`: drives the running app
/// from a script, for automated UI testing on a Mac where XCUITest or computer use can't send input.
/// Nothing here is compiled into Release builds.
///
/// Linda is the client: it long-polls `http://127.0.0.1:<port>/next` for a command (`{"_rid", "cmd", ...}`)
/// and posts the answer to `/result`, so the app opens no port of its own and needs no new entitlement
/// (and a script never has to reach into its sandbox container). `Tools/linda_ui.py` runs that broker.
/// Input is sent as real AppKit events inside the app (key and mouse events to its window), and buttons
/// are pressed through the app's own accessibility tree, so the views' code paths run as when a person
/// types and clicks.
@MainActor
enum Automation {
    private static weak var app: AppModel?
    private static var loop: Task<Void, Never>?

    /// The broker's port, from `-LindaAutomation <port>` (or `LINDA_AUTOMATION=<port>`); nil leaves automation off.
    static var port: Int? {
        let value = UserDefaults.standard.integer(forKey: "LindaAutomation")
        if value > 0 { return value }
        return ProcessInfo.processInfo.environment["LINDA_AUTOMATION"].flatMap(Int.init)
    }

    /// Whether this launch is driven by the hook (read once: views ask it as they're built).
    static let isOn = port != nil

    static func start(_ app: AppModel) {
        guard let port, loop == nil else { return }
        self.app = app
        print("LindaAutomation: polling 127.0.0.1:\(port)")
        // The checkout's branch in each window's title ("Linda — mac-ui-tests"), so a test run's window
        // can't be taken for another checkout's Linda under test at the same time.
        if let branch = UserDefaults.standard.string(forKey: "LindaBranch"), !branch.isEmpty {
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    for window in NSApp.windows where window.isVisible && !(window is NSPanel) {
                        let title = window.title.isEmpty || window.title.hasPrefix("Linda") ? "Linda — \(branch)" : window.title
                        if !window.title.contains(branch) { window.title = title.contains(branch) ? title : "\(title) — \(branch)" }
                    }
                }
            }
        }
        // A context menu (or any pop-up NSMenu) that opens is kept, so `openMenu` and `pickMenu` can read and choose from it.
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
            guard let menu = note.object as? NSMenu, menu !== NSApp.mainMenu, menu.supermenu == nil else { return }
            MainActor.assumeIsolated { openMenus.append(menu) }
        }
        NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated { openMenus.removeAll { $0 === menu } }
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90
        let session = URLSession(configuration: config)
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        loop = Task { @MainActor in
            while !Task.isCancelled {
                do {
                    var request = URLRequest(url: base.appendingPathComponent("next"))
                    request.setValue("\(pid)", forHTTPHeaderField: "X-Linda-Pid")
                    let (data, response) = try await session.data(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                    let answer = run(data)
                    var post = URLRequest(url: base.appendingPathComponent("result"))
                    post.httpMethod = "POST"
                    post.httpBody = try JSONSerialization.data(withJSONObject: answer)
                    _ = try await session.data(for: post)
                    // Actions that open a modal loop (a menu, an alert) run after the answer is sent.
                    let later = deferred
                    deferred = []
                    // A run loop block, not the main queue: a menu's tracking loop started from it would hold
                    // the main queue (and so this loop) until the menu closes.
                    for action in later { RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { action() } } }
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    private static func run(_ data: Data) -> [String: Any] {
        var response: [String: Any]
        let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        do {
            response = try handle(request)
            response["ok"] = true
        } catch {
            response = ["ok": false, "error": "\(error)"]
        }
        response["_rid"] = request["_rid"] ?? NSNull()
        return response
    }

    private static var deferred: [() -> Void] = []
    /// Pop-up menus open now (a context menu), the newest last.
    private static var openMenus: [NSMenu] = []

    private static func menuItems(_ menu: NSMenu) -> [[String: Any]] {
        menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map { item in
            var d: [String: Any] = ["title": item.title, "enabled": item.isEnabled]
            if item.state == .on { d["checked"] = true }
            if let sub = item.submenu { d["items"] = menuItems(sub) }
            return d
        }
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: Commands

    /// The screenshot `desktopTurn` was last asked to fetch.
    private static var desktopShot: String?
    private static var screenAnswers: [Bool] = []

    private static func handle(_ r: [String: Any]) throws -> [String: Any] {
        guard let cmd = r["cmd"] as? String else { throw Failure("missing cmd") }
        switch cmd {
        case "ping":
            return ["pid": Int(ProcessInfo.processInfo.processIdentifier), "markers": AutomationRegistry.debugCounts,
                    "windowNumber": mainWindow?.windowNumber ?? 0]
        case "activate":
            NSApp.activate(ignoringOtherApps: true)
            mainWindow?.makeKeyAndOrderFront(nil)
            return [:]
        case "state":
            return state()
        case "tree":
            let windows = r["all"] as? Bool == true ? NSApp.windows.filter(\.isVisible) : [mainWindow].compactMap { $0 }
            let depth = r["depth"] as? Int ?? 60
            return ["windows": windows.map { w in
                ["title": w.title, "class": String(describing: type(of: w)), "key": w.isKeyWindow,
                 "tree": node(w, depth: depth) ?? [:]] as [String: Any]
            }]
        case "find":
            if r["id"] != nil || r["prefix"] != nil {
                return ["elements": try marks(r).map(describe)]
            }
            return ["elements": try matches(r).map { info($0.element) }]
        case "press", "click", "focus", "hover":
            // A uiTestID view is clicked at its centre (Buttons, rows with tap gestures and fields alike);
            // other elements found by label are pressed through accessibility.
            if r["id"] != nil || r["prefix"] != nil {
                let mark = try one(marks(r), r)
                guard let window = mark.window else { throw Failure("not in a window") }
                let b = mark.bounds
                let local = CGPoint(x: b.midX + (r["dx"] as? Double ?? 0), y: b.midY + (r["dy"] as? Double ?? 0))
                let point = mark.convert(local, to: nil)
                if r["hitTest"] as? Bool == true {
                    var chain: [String] = []
                    var v = window.contentView?.superview?.hitTest(point)
                    while let view = v { chain.append(String(describing: type(of: view))); v = view.superview }
                    return ["chain": chain]
                }
                if cmd == "hover" {
                    move(to: point, in: window)
                } else {
                    let count = r["count"] as? Int ?? 1, right = r["right"] as? Bool == true
                    // extend "cmd" or "shift": a list row is added to the picked rows as a ⌘-click or Shift-click adds it.
                    let extend = r["extend"] as? String
                    clickedWindow = window
                    deferred.append {
                        click(at: point, in: window, count: count, right: right, listRow: isListRow(mark.markerID), extend: extend)
                        // A text field in a panel that isn't key (a popover, while Linda is in the background)
                        // can miss the click's focus; give it the focus as the click would.
                        if !right, !(window.firstResponder is NSTextView),
                           let field = window.contentView?.superview?.hitTest(point) as? NSTextField, field.isEditable {
                            window.makeFirstResponder(field)
                        }
                    }
                }
                return ["element": describe(mark)]
            }
            let (element, _) = try one(matches(r), r)
            guard let ax = element as? NSAccessibilityProtocol else { throw Failure("not accessible") }
            deferred.append { _ = ax.accessibilityPerformPress() }
            return ["element": info(element)]
        case "type":
            guard let text = r["text"] as? String else { throw Failure("missing text") }
            // Every character's real key (with Shift where it needs it); one with no key on the map is refused
            // rather than sent as another key's code.
            let keys = try text.map { ch -> (Character, UInt16, Bool) in
                guard let key = key(for: ch) else { throw Failure("no key for \(String(reflecting: String(ch))) in the hook's map") }
                return (ch, key.code, key.shift)
            }
            for (ch, code, shift) in keys { try sendKey(characters: String(ch), keyCode: code, modifiers: shift ? .shift : []) }
            return [:]
        case "key":
            guard let name = r["key"] as? String else { throw Failure("missing key") }
            let mods = modifierFlags(r["modifiers"] as? [String] ?? [])
            let (chars, code) = try namedKey(name)
            let repeatCount = r["repeat"] as? Int ?? 1
            for _ in 0..<repeatCount { try sendKey(characters: chars, keyCode: code, modifiers: mods) }
            return [:]
        case "menu":
            guard let path = r["path"] as? [String], !path.isEmpty else { throw Failure("missing path") }
            var menu = NSApp.mainMenu
            for (i, title) in path.enumerated() {
                guard let item = menu?.items.first(where: { $0.title == title }) else { throw Failure("no menu item \(title)") }
                if i == path.count - 1 {
                    let parent = menu!
                    let index = parent.index(of: item)
                    deferred.append { parent.performActionForItem(at: index) }
                } else {
                    menu = item.submenu
                }
            }
            return [:]
        case "openMenu":
            // The open context menu's items (with their submenus), or nil when none is open.
            guard let menu = openMenus.last else { return ["menu": NSNull()] }
            return ["menu": menuItems(menu)]
        case "pickMenu":
            // Chooses an item of the open context menu by its titles (["Move to Folder", "Work"]), or closes it with no path.
            guard let root = openMenus.last else { throw Failure("no menu is open") }
            let path = r["path"] as? [String] ?? []
            // It's closing: forget it now, so the next `openMenu` doesn't answer with it before its end note arrives.
            openMenus.removeAll { $0 === root }
            if path.isEmpty {
                root.cancelTracking()
                return [:]
            }
            var menu = root
            for (i, title) in path.enumerated() {
                guard let item = menu.items.first(where: { $0.title == title }) else {
                    throw Failure("no item \(title) in \(menu.items.map(\.title))")
                }
                if i == path.count - 1 {
                    guard item.isEnabled else { throw Failure("\(title) is disabled") }
                    let parent = menu, index = menu.index(of: item)
                    root.cancelTracking()
                    deferred.append { parent.performActionForItem(at: index) }
                } else {
                    guard let sub = item.submenu else { throw Failure("\(title) has no submenu") }
                    menu = sub
                }
            }
            return [:]
        case "replaceText":
            // Replaces all the text of the focused field as typing or pasting would (the field's own editing path).
            guard let editor = eventWindow?.firstResponder as? NSTextView, let text = r["text"] as? String else {
                throw Failure("no text has the focus")
            }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            return ["length": (editor.string as NSString).length]
        case "selectAll":
            // Select All in the focused text (the Edit menu's item, sent as AppKit sends it).
            guard let editor = eventWindow?.firstResponder as? NSTextView else { throw Failure("no text has the focus") }
            editor.selectAll(nil)
            return ["length": editor.selectedRange().length]
        case "snapshot":
            // A PNG of the main window (or the visible window whose class name contains `window`), as base64.
            let target = (r["window"] as? String).flatMap { name in
                NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)) == name }
                    ?? NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains(name) }
            } ?? (r["sheet"] as? Bool == true ? mainWindow?.attachedSheet : mainWindow)
            guard let window = target, let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("no window") }
            view.cacheDisplay(in: view.bounds, to: rep)
            // `real=true`: the window server's picture of this window (an app may capture its own windows), with glass.
            if r["all"] as? Bool == true, let image = Self.windowServerImage(all: window, union: r["union"] as? Bool == true) {
                guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw Failure("no image") }
                return ["png": png.base64EncodedString()]
            }
            // `each=true`: every visible window of the app on its own, back to front, with its frame (top-left origin
            // on the main screen), for putting sheets, panels and open menus over the main window's picture.
            if r["each"] as? Bool == true {
                let height = NSScreen.screens.first?.frame.height ?? 0
                let visible = NSApp.windows.filter { $0.isVisible && !String(describing: type(of: $0)).contains("StatusBar") && $0.frame.width > 40 }
                    .sorted { ($0.level.rawValue, -$0.orderedIndex) < ($1.level.rawValue, -$1.orderedIndex) }
                return ["windows": visible.compactMap { w -> [String: Any]? in
                    guard let image = Self.windowServerImage(w),
                          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
                    return ["class": String(describing: type(of: w)), "main": w === window, "level": w.level.rawValue,
                            "frame": [w.frame.minX, height - w.frame.maxY, w.frame.width, w.frame.height], "png": png.base64EncodedString()]
                }]
            }
            // `above=true`: the screen as the window server draws it within this window's frame: the window and every
            // window of the app over it (popovers, sheets, menus), so glass shows what is behind it.
            if r["above"] as? Bool == true, let image = Self.windowServerImage(above: window) {
                guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw Failure("no image") }
                return ["png": png.base64EncodedString()]
            }
            if r["real"] as? Bool == true, let image = Self.windowServerImage(window) {
                let real = NSBitmapImageRep(cgImage: image)
                guard let png = real.representation(using: .png, properties: [:]) else { throw Failure("no image") }
                return ["png": png.base64EncodedString()]
            }
            // `sidebar=true`: the glass sidebar column comes out blank in cacheDisplay, so draw its widest
            // container narrower than the window on top, where it sits.
            if r["sidebar"] as? Bool == true, let outline = window.contentView.flatMap({ Self.firstOutline(in: $0) }) {
                var column: NSView = outline
                while let parent = column.superview, parent.frame.width < view.bounds.width - 1 { column = parent }
                if let part = column.bitmapImageRepForCachingDisplay(in: column.bounds) {
                    column.cacheDisplay(in: column.bounds, to: part)
                    let frame = column.convert(column.bounds, to: view)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    let flipped = view.isFlipped ? NSRect(x: frame.minX, y: view.bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame
                    part.draw(in: flipped)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            guard let png = rep.representation(using: .png, properties: [:]) else { throw Failure("no image") }
            return ["png": png.base64EncodedString()]
        case "newChat":
            app?.newChat()
            return [:]
        case "resizeWindow":
            // Screenshots: gives the main window (or the visible one whose class name contains `window`) a size in points.
            let target = (r["window"] as? String).flatMap { name in
                NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains(name) }
            } ?? mainWindow
            guard let window = target, let width = r["width"] as? Int, let height = r["height"] as? Int else { throw Failure("missing width or height") }
            let top = window.frame.maxY
            window.setFrame(NSRect(x: window.frame.minX, y: top - CGFloat(height), width: CGFloat(width), height: CGFloat(height)), display: true, animate: false)
            return ["frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height]]
        case "windows":
            // Every visible window: its class name, title and frame.
            return ["windows": NSApp.windows.filter(\.isVisible).map { w in
                ["class": String(describing: type(of: w)), "title": w.title, "frame": [w.frame.minX, w.frame.minY, w.frame.width, w.frame.height],
                 "sheet": w.attachedSheet != nil] as [String: Any]
            }]
        case "fakeTodos":
            // Board shots: the new chat shows a reply being written with a to-do list, `done` of its six items
            // finished. `open` shows the whole list.
            guard let app, let chat = app.draft else { throw Failure("no chat") }
            var question = ChatMessage(id: "q1", parentId: nil, role: "user",
                                       content: "Compare three home battery options for a 6 kW solar roof and recommend one.")
            question.childrenIds = ["a1"]
            var reply = ChatMessage(id: "a1", parentId: "q1", role: "assistant",
                                    content: "I\u{2019}ll work through this in steps: usable capacity first, then cost for each kilowatt-hour, the warranty terms, and what an installer here would charge.\n\nSo far the three candidates hold 13.5, 10 and 9.6 kWh.")
            if r["long"] as? Bool == true {
                // Enough text to sit behind the open list.
                reply.content += "\n\n" + (1...14).map { "Option \($0) holds \(9 + $0) kWh, costs about $\(6 + $0),400 installed and carries a \(8 + $0 % 5)-year warranty; the installer nearest here quotes \(2 + $0 % 4) weeks for the work and asks for a site visit first." }.joined(separator: "\n\n")
            }
            reply.done = false
            chat.seed([question, reply], chatId: nil)
            let steps = ["List the three candidates and their capacity", "Check prices and cost for each kilowatt-hour",
                         "Compare warranties", "Read installer quotes for this area", "Work out payback time", "Write the recommendation"]
            let done = r["done"] as? Int ?? 2
            chat.todosForTesting(steps.enumerated().map { i, s in
                TodoItem(id: "\(i)", content: s, status: i < done ? "completed" : i == done ? "in_progress" : "pending")
            })
            chat.streamForTesting("a1")
            return ["todos": chat.todos.count]
        case "computerUse":
            // Shots and tests of the chat settings' Screen row. `driver` (tether or cua) is the choice in
            // Settings › Computer Use and is saved like a pick there, so put it back after; `cuaTool` true shows
            // the Linda Computer Use tool as installed, `machines` ([[id, name]]) replaces the machine list until
            // it next loads, `machine` ("" for none) is the new chat's, `screen` picks this Mac (true) or None. Answers what the row is.
            guard let app, let chat = app.draft else { throw Failure("no chat") }
            if let driver = (r["driver"] as? String).flatMap(DesktopDriver.init(rawValue:)) { app.desktopDriver = driver }
            if let on = r["cuaTool"] as? Bool {
                app.setToolsForTesting(app.tools.filter { $0.id != CuaTool.id } + (on ? [ToolItem(id: CuaTool.id, name: CuaTool.name)] : []))
            }
            if let list = r["machines"] as? [[String]] {
                app.setMachinesForTesting(list.compactMap { $0.count == 2 ? Machine(id: $0[0], name: $0[1]) : nil })
            }
            if let machine = r["machine"] as? String { chat.machineId = machine.isEmpty ? nil : machine }
            if let screen = r["screen"] as? Bool { chat.setTool(CuaTool.id, on: screen) }
            let row = ChatComputerUse.row(driver: app.desktopDriver, cuaActive: app.cuaActive, machineId: chat.machineId) { id in
                app.machines.first { $0.id == id }?.displayName ?? app.deviceNames[id] ?? "Your device"
            }
            return ["driver": app.desktopDriver.rawValue, "cuaActive": app.cuaActive, "machine": chat.machineId ?? "",
                    "row": row.map { $0 == .thisMac ? "thisMac" : "device" } ?? "", "screen": chat.usesThisMacsScreen, "tools": app.chatTools.map(\.id),
                    "toolIds": chat.activeToolIds(models: [chat.composer.model] + chat.composer.also).sorted()]
        case "fakeScreenAsk":
            // Shots and tests: a reply being written asks for this Mac's screen, as a call for Cua Driver makes
            // it ask (`forChat` false leaves out "for this chat"). `again` asks once more for the same reply
            // without a new chat. Nothing is sent and Cua Driver isn't called; `screenAnswers` lists the answers.
            guard let app, let chat = app.draft else { throw Failure("no chat") }
            if r["again"] as? Bool != true {
                var question = ChatMessage(id: "q1", parentId: nil, role: "user", content: "Put my notes into a new TextEdit document")
                question.childrenIds = ["a1"]
                var reply = ChatMessage(id: "a1", parentId: "q1", role: "assistant", content: "I'll open TextEdit and start a new document.")
                reply.done = false
                chat.sendsNothingForTesting = true
                chat.seed([question, reply], chatId: nil)
                chat.streamForTesting("a1")
                Self.screenAnswers = []
            }
            chat.askForScreen(messageId: r["message"] as? String ?? "a1", forChat: r["forChat"] as? Bool ?? true) { Self.screenAnswers.append($0) }
            return ["asked": chat.pendingQuestion != nil, "answers": Self.screenAnswers]
        case "screenAnswers":
            return ["answers": Self.screenAnswers]
        case "approvalMode":
            // The Tool Permissions choice of the chats (full, ask or auto; "" forgets it). It is the person's own
            // saved choice: the answer has the one before, to put back.
            let before = UserDefaults.standard.string(forKey: ToolApprovalMode.storageKey)
            if let value = r["value"] as? String {
                if value.isEmpty { UserDefaults.standard.removeObject(forKey: ToolApprovalMode.storageKey) }
                else { UserDefaults.standard.set(value, forKey: ToolApprovalMode.storageKey) }
            }
            return ["before": before ?? "", "enabled": app?.toolPermissionsEnabled ?? false]
        case "machinePick":
            // The machine pick remembered for new chats (never, none or a machine's id), and the new chat's
            // machine. `value` stores a pick, as the person's own choice: the answer has the one before.
            func text(_ pick: MachineDefault.Pick) -> String {
                switch pick { case .never: "never"; case .none: "none"; case .machine(let id): id }
            }
            let before = MachineDefault.stored()
            if let value = r["value"] as? String {
                MachineDefault.store(value == "never" ? .never : value == "none" ? .none : .machine(value))
            }
            let settingBefore = MachineDefault.setting().raw
            if let setting = r["setting"] as? String {
                // "automatic" or "", "none", or a machine's id: Settings › General › Default machine.
                UserDefaults.standard.set(setting == "automatic" ? "" : setting, forKey: MachineDefault.settingKey)
                app?.applyDefaultMachine()
            }
            return ["before": text(before), "settingBefore": settingBefore, "newChat": app?.draft.machineId ?? "",
                    "machines": (app?.machines ?? []).map { ["id": $0.id, "url": $0.url ?? "", "own": $0.isServersOwn, "loopback": $0.isLoopback] }]
        case "approvals":
            // What waits for the person in the chat on screen: the question card, and tool calls the server
            // saved as waiting (Tool Permissions). `answer` (allow, deny or chat) answers the card, or the
            // first waiting call when there is no card.
            guard let chat = currentChat else { throw Failure("no chat") }
            let calls: [(message: String, call: String, name: String)] = chat.messages.values.flatMap { message in
                message.output.compactMap { item in
                    guard item["type"]?.string == "function_call", item["status"]?.string == "pending", item["approved"]?.bool != true,
                          let id = item["call_id"]?.string ?? item["id"]?.string else { return nil }
                    return (message.id, id, item["name"]?.string ?? "tool")
                }
            }
            if let answer = r["answer"] as? String {
                if let question = chat.pendingQuestion {
                    if answer == "chat", let name = question.toolName { chat.allowForChat(name) } else { chat.answer(.bool(answer == "allow")) }
                } else if let call = calls.first {
                    if answer == "chat" { chat.allowForChat(call.name) }
                    else { Task { await chat.resolveToolCall(messageId: call.message, callId: call.call, approve: answer == "allow") } }
                } else { throw Failure("nothing waits") }
            }
            return ["question": chat.pendingQuestion?.title ?? "", "calls": calls.map { ["name": $0.name, "call": $0.call] }]
        case "fakeQueue":
            // Shots: the new chat shows a reply being written with `texts` queued above the chat bar, as the
            // server holds them. Nothing is sent, whatever is pressed.
            guard let app, let chat = app.draft else { throw Failure("no chat") }
            var question = ChatMessage(id: "q1", parentId: nil, role: "user", content: "Plan a weekend in Lisbon for two")
            question.childrenIds = ["a1"]
            var reply = ChatMessage(id: "a1", parentId: "q1", role: "assistant",
                                    content: "Saturday starts in Alfama while the streets are still quiet. Take tram 28 up to the Miradouro da Gra\u{E7}a, walk down past the cathedral, and stop for lunch near the river before the afternoon at the tile museum.")
            reply.done = false
            chat.sendsNothingForTesting = true
            chat.seed([question, reply], chatId: nil)
            chat.queued = (r["texts"] as? [String] ?? ["Add a day trip to Sintra"]).map {
                ChatController.Queued(text: $0, attachments: [], model: "", codeInterpreter: false, state: .server)
            }
            chat.streamForTesting("a1")
            return ["queued": chat.queued.count]
        case "fakeDesktopReply":
            // Tests: the new chat shows a reply that used `machine`'s screen, with `shots` as its screenshots.
            // `server` reads the live screen from a stand-in server; `show` acts as if the reply were being written
            // (the live card for another Mac, the Stop bar for this one); `hideStopBar` takes the bar away. `unsaved`
            // leaves the chat without an id, so the real server shows the machine's screen (it refuses a chat it doesn't know).
            // `working` leaves the reply being written, a fourth call running (the chat is then not a saved one, so
            // Stop asks nothing of the server); `end` ends it, as the server's last event does.
            guard let app, let chat = app.draft, let machine = r["machine"] as? String else { throw Failure("no machine") }
            if r["hideStopBar"] as? Bool == true { app.desktop.replyEnded(chat: chat); return [:] }
            if r["end"] as? Bool == true {
                chat.streamForTesting(nil)
                return ["streaming": chat.isStreaming]
            }
            if r["state"] as? Bool == true {
                let session = app.desktop.session(for: chat)
                return ["streaming": chat.isStreaming, "stopBar": app.desktop.stopBarShown,
                        "stopBarShortcut": app.desktop.stopBarHasShortcut,
                        "folded": session?.folded ?? false, "controlling": session?.controlling ?? false,
                        "poppedOut": session?.poppedOut ?? false, "streamRunning": session?.stream.isRunning ?? false,
                        "phase": session.map { String(describing: $0.stream.phase) } ?? "",
                        "windows": NSApp.windows.filter(\.isVisible).map { w in
                            ["class": String(describing: type(of: w)), "title": w.title, "subtitle": w.subtitle,
                             "frame": NSStringFromRect(w.frame), "content": NSStringFromSize(w.contentView?.frame.size ?? .zero),
                             "toolbar": w.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [],
                             "aspect": NSStringFromSize(w.contentAspectRatio), "autosave": w.frameAutosaveName] as [String: Any]
                        }]
            }
            let working = r["working"] as? Bool == true
            DesktopCenter.testServer = (r["server"] as? String).flatMap(URL.init(string:))
            chat.machineId = machine
            chat.sendsNothingForTesting = true
            chat.seed(DesktopCenter.testReply(shots: r["shots"] as? [String] ?? [], working: working),
                      chatId: working || r["unsaved"] as? Bool == true ? nil : "uitest-desktop")
            if working { chat.streamForTesting("a1") }
            if r["show"] as? Bool == true { app.desktop.replyUsedDesktop(chat: chat, messageId: "a1") }
            return ["thisMac": app.desktop.isThisMac(machine, app: app)]
        case "steerBar":
            // The bar shown while the model uses this Mac. `look` puts it in a mode as it is drawn (working, pausing,
            // typing, listening, transcribing, sending, resuming) with `text` as the note; `shared` lets pictures of
            // the screen show it (false: hidden from them again). `steer`, `send` (with `text`), `cancel`, `note`
            // (a note sent as a spoken one is, with `text`) and `stop` do what the bar's controls do. The answer is
            // the bar's state.
            guard let app else { throw Failure("no app") }
            let bar = app.desktop.steerBar
            if let shared = r["shared"] as? Bool { bar.setSharing(shared ? .readOnly : .none) }
            let text = r["text"] as? String ?? ""
            if let look = r["look"] as? String {
                let modes: [String: DesktopSteer.Mode] = ["working": .working, "pausing": .pausing, "typing": .typing,
                                                          "listening": .listening, "transcribing": .transcribing,
                                                          "sending": .sending(text), "resuming": .resuming]
                guard let mode = modes[look] else { throw Failure("no such mode") }
                bar.showForTesting(mode, text: text)
            }
            if r["steer"] as? Bool == true { bar.beginTyping() }
            if r["send"] as? Bool == true { bar.state.text = text; bar.sendTyped() }
            if r["cancel"] as? Bool == true { bar.cancelTyping() }
            if r["note"] as? Bool == true, let chat = currentChat {
                bar.showForTesting(.sending(text), text: "")
                Task { await chat.steer(text); bar.showForTesting(.working, text: "") }
            }
            if r["stop"] as? Bool == true { bar.stop() }
            return ["shown": bar.isShown, "mode": String(describing: bar.state.mode), "key": bar.isKeyForTesting,
                    "hotKeys": bar.hasShortcut, "linda": NSApp.isActive, "problem": bar.state.problem ?? ""]
        case "desktopTurn":
            // A real reply that uses the desktop: `machine` and `model` set the current chat's; the answer is what
            // the desktop was asked to do so far, whether the Stop bar shows, and the reply's desktop calls as the
            // server sent them (long strings cut).
            guard let app, let chat = currentChat else { throw Failure("no chat") }
            if let machine = r["machine"] as? String { chat.machineId = machine }
            if let model = r["model"] as? String { chat.composer.model = model }
            func cut(_ v: JSONValue) -> JSONValue {
                switch v {
                case .string(let s): return .string(s.count > 300 ? String(s.prefix(300)) + "… (\(s.count))" : s)
                case .array(let a): return .array(a.map(cut))
                case .object(let o): return .object(o.mapValues(cut))
                default: return v
                }
            }
            let calls = chat.path.flatMap(\.output).filter { item in
                DesktopTool.isCall(item) || item["type"]?.string == "function_call_output"
            }.map { DesktopCenter.text(cut($0)) }
            // `shot`: the last screenshot a call returned is fetched, and given (as base64) by a later call.
            if r["shot"] as? Bool == true, let api = app.api {
                let links = chat.path.flatMap { message in
                    message.output.filter { DesktopTool.isCall($0) }.flatMap { DesktopTool.screenshots(of: $0, in: message.output) }
                }
                if let link = links.last {
                    Task { desktopShot = (try? await api.markdownImage(link))?.base64EncodedString() }
                }
            }
            return ["trace": app.desktop.trace, "stopBar": app.desktop.stopBarShown, "calls": calls,
                    "machine": chat.machineId ?? "", "model": chat.composer.model, "chatId": chat.chatId ?? "",
                    "shot": desktopShot ?? ""]
        case "desktopProbe":
            // Connects to the screen of `machine` and reports what the stream has sent so far (see DesktopCenter.probe).
            guard let app, let machine = r["machine"] as? String else { throw Failure("no machine") }
            return app.desktop.probe(machine, app: app, picture: r["picture"] as? Bool == true, stop: r["stop"] as? Bool == true,
                                     drop: r["drop"] as? Bool == true, move: r["move"] as? [Int],
                                     key: r["key"] as? String, down: r["down"] as? Bool)
        case "desktopLive":
            // The current chat's screen, for the live test (Tools/desktop_live_test.py): who has the controls, and the
            // input sent to the machine so far (`clear` empties that list first). `frame` and `screenFrame` place the
            // main window and the screen's own window ([x, y, width, height], counted from the screen's top left; the
            // screen's window is not held to the picture's shape, so it can be given bars beside the picture).
            guard let app, let chat = currentChat else { throw Failure("no chat") }
            let top = NSScreen.screens.first?.frame.height ?? 0
            func place(_ window: NSWindow?, _ value: Any?) {
                guard let window, let f = (value as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), f.count == 4 else { return }
                window.setFrame(NSRect(x: f[0], y: top - f[1] - f[3], width: f[2], height: f[3]), display: true)
            }
            func rect(_ r: NSRect) -> [Int] { [Int(r.minX), Int(top - r.maxY), Int(r.width), Int(r.height)] }
            let screenWindow = NSApp.windows.first { $0.isVisible && $0.frameAutosaveName.hasPrefix("DesktopScreen ") }
            place(mainWindow, r["frame"])
            place(screenWindow, r["screenFrame"])
            let session = app.desktop.session(for: chat)
            if r["clear"] as? Bool == true { session?.stream.sentForTesting = [] }
            var out: [String: Any] = [
                "active": NSApp.isActive, "streaming": chat.isStreaming, "chatId": chat.chatId ?? "",
                "session": session != nil, "controlling": session?.controlling ?? false,
                "stoppedReply": session?.stoppedReply ?? false, "folded": session?.folded ?? false,
                "poppedOut": session?.poppedOut ?? false, "phase": session.map { String(describing: $0.stream.phase) } ?? "",
                "picture": [Int(session?.stream.pictureSize.width ?? 0), Int(session?.stream.pictureSize.height ?? 0)],
                "frames": session?.stream.framesDrawn ?? 0, "sent": session?.stream.sentForTesting ?? [],
                "status": session?.statusText ?? "", "stopBar": app.desktop.stopBarShown,
                "stopBarShortcut": app.desktop.stopBarHasShortcut, "forcedLive": DesktopCenter.forcesLive,
                "screens": NSScreen.screens.map { rect($0.frame) }, "visible": NSScreen.screens.map { rect($0.visibleFrame) },
            ]
            if let mainWindow { out["window"] = rect(mainWindow.frame) }
            if let screenWindow {
                out["screenWindow"] = rect(screenWindow.frame)
                out["screenWindowKey"] = screenWindow.isKeyWindow
                // Its toolbar's buttons, and `toolbar`: a click on the one with that label.
                let items = screenWindow.toolbar?.items ?? []
                out["toolbar"] = items.map { ["label": $0.label, "enabled": $0.isEnabled, "shown": $0.view?.window != nil] as [String: Any] }
                if let label = r["toolbar"] as? String {
                    guard let view = items.first(where: { $0.label == label })?.view, let window = view.window else {
                        throw Failure("no toolbar button \(label): \(items.map(\.label))")
                    }
                    let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                    clickedWindow = window
                    deferred.append { click(at: point, in: window, count: 1, right: false, listRow: false) }
                }
            }
            return out
        case "flags":
            // A modifier key going down or up, as the keyboard reports it (a flagsChanged event; `key` and `type` send
            // none): `key` is shift, cmd, ctrl or option, `modifiers` the ones held after it.
            let codes: [String: UInt16] = ["shift": 56, "cmd": 55, "command": 55, "ctrl": 59, "control": 59, "option": 58, "alt": 58]
            guard let code = codes[(r["key"] as? String ?? "").lowercased()] else { throw Failure("missing key (shift, cmd, ctrl, option)") }
            guard let window = eventWindow else { throw Failure("no window") }
            guard let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero,
                                               modifierFlags: modifierFlags(r["modifiers"] as? [String] ?? []),
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                               keyCode: code) else { throw Failure("bad key event") }
            if NSApp.isActive { NSApp.sendEvent(event) } else { window.sendEvent(event) }
            return [:]
        case "expandSidebarSections":
            // Opens every folded sidebar section (Folders, Pinned), as remembered in sidebar.collapsed.
            UserDefaults.standard.set("", forKey: "sidebar.collapsed")
            return [:]
        case "setSidebarCollapsed":
            // Folds the sidebar sections named in `keys` ("pinned", "folders", "date.Today"…) and opens the rest.
            let keys = (r["keys"] as? [String] ?? []).sorted()
            UserDefaults.standard.set(keys.joined(separator: ","), forKey: "sidebar.collapsed")
            return [:]
        case "sidebarRowViews":
            // The sidebar outline's row views as AppKit holds them: a shown view that belongs to no row (row -1) or two
            // views for one row are rows drawn over each other, which uiTestID markers don't show.
            guard let outline = mainWindow?.contentView.flatMap({ Self.firstOutline(in: $0) }) else { throw Failure("no sidebar outline") }
            let views: [[String: Any]] = outline.subviews.compactMap { $0 as? NSTableRowView }.filter { !$0.isHidden && $0.alphaValue > 0 }.map {
                ["row": outline.row(for: $0), "frame": [Int($0.frame.minX), Int($0.frame.minY), Int($0.frame.width), Int($0.frame.height)]]
            }
            var result: [String: Any] = ["rows": outline.numberOfRows, "views": views]
            if r["png"] as? Bool == true, let rep = outline.bitmapImageRepForCachingDisplay(in: outline.visibleRect) {
                outline.cacheDisplay(in: outline.visibleRect, to: rep)
                result["png"] = rep.representation(using: .png, properties: [:])?.base64EncodedString()
            }
            return result
        case "transcript":
            // The conversation's scroll view: where it is in the window (top-left points), how far it's scrolled,
            // and every message row laid out in it, with whether it shows in the visible part.
            guard let scroll = transcriptScrollView() else { throw Failure("no conversation on screen") }
            let h = scroll.window?.contentView?.bounds.height ?? 0
            let frame = scroll.convert(scroll.bounds, to: nil)
            let visible = CGRect(x: frame.minX, y: h - frame.maxY, width: frame.width, height: frame.height)
            let clip = scroll.contentView.bounds, doc = scroll.documentView?.frame ?? .zero
            let rows = AutomationRegistry.live.filter { $0.markerID.hasPrefix("message.") && $0.isDescendant(of: scroll) }
                .map { v -> [String: Any] in
                    var d = describe(v)
                    let f = v.convert(v.bounds, to: nil)
                    let top = CGRect(x: f.minX, y: h - f.maxY, width: f.width, height: f.height)
                    d["visible"] = top.intersects(visible)
                    return d
                }
            return ["frame": [Int(visible.minX), Int(visible.minY), Int(visible.width), Int(visible.height)],
                    "offset": Int(clip.minY), "visibleHeight": Int(clip.height), "contentHeight": Int(doc.height), "rows": rows]
        case "drag":
            // A mouse drag over the marker `id`, from (dx, dy) to (toDx, toDy) points from its centre, in steps.
            let mark = try one(marks(r), r)
            guard let window = mark.window else { throw Failure("not in a window") }
            let b = mark.bounds
            let from = mark.convert(CGPoint(x: b.midX + (r["dx"] as? Double ?? 0), y: b.midY + (r["dy"] as? Double ?? 0)), to: nil)
            let to = mark.convert(CGPoint(x: b.midX + (r["toDx"] as? Double ?? 0), y: b.midY + (r["toDy"] as? Double ?? 0)), to: nil)
            let steps = max(2, r["steps"] as? Int ?? 8)
            clickNumber += 1
            let number = clickNumber
            func send(_ type: NSEvent.EventType, _ point: CGPoint) {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1,
                                              pressure: type == .leftMouseUp ? 0 : 1) {
                    window.sendEvent(e)
                }
            }
            deferred.append {
                send(.leftMouseDown, from)
                for i in 1...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
                }
                send(.leftMouseUp, to)
            }
            return [:]
        case "wheel":
            // A scroll-wheel event over the conversation (or the marker `id`), `dy` points: positive scrolls
            // down towards newer messages, as a trackpad does.
            guard var window = mainWindow else { throw Failure("no window") }
            var point: CGPoint
            if r["id"] != nil || r["prefix"] != nil {
                let mark = try one(marks(r), r)
                // (offsetX, offsetY) points from the marker's centre; the marker may be in another window (the desktop screen's own).
                point = mark.convert(CGPoint(x: mark.bounds.midX + (r["offsetX"] as? Double ?? 0),
                                             y: mark.bounds.midY + (r["offsetY"] as? Double ?? 0)), to: nil)
                window = mark.window ?? window
            } else {
                guard let scroll = transcriptScrollView() else { throw Failure("no conversation on screen") }
                point = scroll.convert(CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
            }
            let dy = r["dy"] as? Double ?? 0
            let screen = window.convertPoint(toScreen: point)
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-dy), wheel2: 0, wheel3: 0)
            else { throw Failure("no scroll event") }
            cg.location = CGPoint(x: screen.x, y: primaryHeight - screen.y)
            guard let event = NSEvent(cgEvent: cg) else { throw Failure("no scroll event") }
            // A machine's screen gets the event itself, at the place asked for: an event made this way belongs to no
            // window, so its place in the window is moved to `point` first (the view sends the place along).
            if let view = window.contentView?.superview?.hitTest(point) as? DesktopScreenNSView {
                let at = event.locationInWindow
                cg.location = CGPoint(x: cg.location.x + point.x - at.x, y: cg.location.y - (point.y - at.y))
                guard let placed = NSEvent(cgEvent: cg) else { throw Failure("no scroll event") }
                view.scrollWheel(with: placed)
                return ["at": [placed.locationInWindow.x, placed.locationInWindow.y], "asked": [point.x, point.y]]
            }
            window.sendEvent(event)
            return [:]
        case "scroll":
            // Scrolls the conversation: `to` top or bottom, or by `dy` points (positive goes down), as the scroll wheel does.
            guard let scroll = transcriptScrollView(), let doc = scroll.documentView else { throw Failure("no conversation on screen") }
            let clip = scroll.contentView
            let maxY = max(0, doc.frame.height - clip.bounds.height)
            var y = clip.bounds.minY
            switch r["to"] as? String {
            case "top": y = doc.isFlipped ? 0 : maxY
            case "bottom": y = doc.isFlipped ? maxY : 0
            default: y += CGFloat(r["dy"] as? Double ?? 0) * (doc.isFlipped ? 1 : -1)
            }
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(max(0, y), maxY)))
            scroll.reflectScrolledClipView(clip)
            return ["offset": Int(clip.bounds.minY), "max": Int(maxY), "flipped": doc.isFlipped]
        case "renameChat":
            guard let id = r["id"] as? String, let title = r["title"] as? String, let app else { throw Failure("missing id or title") }
            Task { await app.rename(id, to: title) }
            return [:]
        case "fakeCitedReply":
            // Tests: the new chat shows a reply that cites web pages, so the inline citations can be seen. In memory only.
            guard let app, let chat = app.draft else { throw Failure("no new chat") }
            let pages = ["https://www.lenovo.com/us/en/thinkpad", "https://www.apple.com/macbook-pro", "https://en.wikipedia.org/wiki/Laptop",
                         "https://www.theverge.com/laptops", "https://www.bbc.co.uk/news/technology"]
            let sources: [JSONValue] = pages.map { page in
                .object(["source": .object(["name": .string(page)]), "document": .array([.string("A passage from the page.")]),
                         "metadata": .array([.object(["source": .string(page), "name": .string(page)])])])
            }
            var question = ChatMessage(id: "q1", parentId: nil, role: "user", content: "Which laptop should I buy for local models?")
            question.childrenIds = ["a1"]
            var reply = ChatMessage(id: "a1", parentId: "q1", role: "assistant", content: """
                Memory matters more than the processor for local models: the whole model has to fit in it. [1][2][3][4][5]

                A ThinkPad with 64 GB runs mid-size models at a usable speed. [1] A MacBook Pro shares its memory with the graphics chip, so larger models fit. [2][3]

                - Battery life drops sharply while a model is answering. [4]
                - Prices change often, so check before you buy. [5][1]
                """)
            reply.sources = sources
            // `content` (with `question`) shows any reply instead, without sources.
            if let content = r["content"] as? String {
                reply.content = content
                if r["keepSources"] as? Bool != true { reply.sources = [] }
                question.content = r["question"] as? String ?? question.content
            }
            chat.seed([question, reply], chatId: "uitest-cited")
            return ["sources": sources.count]
        case "openSettings":
            guard let app else { throw Failure("no app") }
            if let name = r["pane"] as? String {
                guard let pane = SettingsPane(rawValue: name) else { throw Failure("no pane \(name)") }
                app.openSettings(pane)
            } else {
                app.showingSettings = false
            }
            return [:]
        case "modals":
            return ["open": openModals()]
        case "dismissAll":
            // Closes whatever an earlier test left open, so it can't block the next: menus, the palettes, Settings,
            // popovers and alerts or sheets (by their Cancel, Close, Done or OK button).
            let before = openModals()
            for menu in openMenus { menu.cancelTracking() }
            openMenus.removeAll()
            if let app {
                app.showingSettings = false
                app.workspaceEditor = nil
            }
            for window in NSApp.windows where window.isVisible {
                if let sheet = window.attachedSheet {
                    func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(buttons) }
                    let all = sheet.contentView.map(buttons) ?? []
                    if let button = all.first(where: { ["Cancel", "Close", "Done", "OK"].contains($0.title) })
                        ?? (all.count == 1 ? all.first : nil) {
                        button.performClick(nil)
                    }
                    if window.attachedSheet === sheet { window.endSheet(sheet, returnCode: .cancel) }
                }
                let kind = String(describing: type(of: window))
                if kind.contains("Popover") { window.close() }
                // A context menu's window that stayed on screen after its menu closed: it takes the key window and with
                // it the keys a later test types.
                if kind.contains("PopupMenuWindow"), openMenus.isEmpty { window.orderOut(nil) }
            }
            return ["closed": before]
        case "spotlight":
            // What Spotlight holds of Linda's for a query, by title or text (the app's own items only), and opening one as a pick does.
            if let id = r["open"] as? String {
                // `open` is a chat's id; `automation` is an automation's id.
                var target = ChatSpotlight.Target.chat(id)
                if let automation = r["automation"] as? String { target = .automation(automation) }
                let activity = NSUserActivity(activityType: CSSearchableItemActionType)
                activity.userInfo = [CSSearchableItemActivityIdentifier: ChatSpotlight.identifier(target)]
                guard let picked = ChatSpotlight.target(of: activity) else { throw Failure("not a Spotlight result") }
                app?.open(picked)
                return ["opened": ChatSpotlight.identifier(picked)]
            }
            let text = (r["query"] as? String ?? "").replacingOccurrences(of: "\"", with: "")
            let context = CSSearchQueryContext(); context.fetchAttributes = ["title"]
            let query = CSSearchQuery(queryString: "title == \"*\(text)*\"cd || textContent == \"*\(text)*\"cd", queryContext: context)
            // The answer comes later: ask again with `read` for what has been found.
            if r["read"] as? Bool == true { return ["titles": spotlightFound, "done": spotlightDone, "index": ChatSpotlight.lastResult, "error": spotlightError] }
            spotlightFound = []; spotlightDone = false
            query.foundItemsHandler = { items in
                let titles = items.map { $0.attributeSet.title ?? "" }
                DispatchQueue.main.async { spotlightFound += titles }
            }
            query.completionHandler = { error in DispatchQueue.main.async { spotlightDone = true; spotlightError = error.map { "\($0)" } ?? "" } }
            query.start()
            spotlightQuery = query
            return [:]
        case "selectChat":
            guard let id = r["id"] as? String else { throw Failure("missing id") }
            app?.selection = .chat(id)
            return [:]
        case "history":
            // Shots: Back or Forward (`go`: "back" or "forward"), as the toolbar's arrows and the View menu do it.
            guard let app else { throw Failure("no app") }
            if r["go"] as? String == "back" { app.goBack() } else if r["go"] as? String == "forward" { app.goForward() }
            return ["canGoBack": app.canGoBack, "canGoForward": app.canGoForward]
        case "sidebarWidth":
            // Shots: drags the main window's sidebar divider to `width` points (the split view keeps it within its limits).
            guard let window = mainWindow, let width = r["width"] as? Int else { throw Failure("missing width") }
            func splits(_ view: NSView) -> [NSSplitView] {
                ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splits)
            }
            // The sidebar's split view: side by side, with the sidebar as its first, narrower part.
            guard let root = window.contentView?.superview ?? window.contentView,
                  let s = splits(root).first(where: { $0.isVertical && $0.arrangedSubviews.count > 1 && $0.arrangedSubviews[0].frame.width < 500 })
            else { throw Failure("no split view") }
            s.setPosition(CGFloat(width), ofDividerAt: 0)
            s.layoutSubtreeIfNeeded()
            return ["width": s.arrangedSubviews[0].frame.width]
        case "setAppearance":
            // Shots: "light", "dark" or "system", as Settings sets it (and saved like it); answers with the one before.
            guard let app, let value = r["value"] as? String, ["light", "dark", "system"].contains(value) else { throw Failure("value: light, dark or system") }
            let before = app.appearance
            app.appearance = value
            return ["before": before]
        case "setTheme":
            // Picks the color theme by `id` (`AppTheme.all`); "" or no id is the system look.
            guard let app else { throw Failure("no app") }
            let id = r["id"] as? String ?? ""
            guard id.isEmpty || AppTheme.named(id) != nil else {
                throw Failure("no theme \(id): one of \(AppTheme.all.map(\.id).joined(separator: ", "))")
            }
            app.look.themeID = id
            return ["theme": id]
        case "setText":
            guard let chat = currentChat else { throw Failure("no chat on screen") }
            chat.composer.text = r["text"] as? String ?? ""
            return [:]
        case "expandFolder":
            // Opens or closes a folder in the sidebar (its row's tap gesture doesn't take synthetic clicks).
            guard let id = r["id"] as? String, let app else { throw Failure("missing id") }
            app.setFolderExpanded(id, r["expanded"] as? Bool ?? true)
            return [:]
        case "fakeSubAgentThread":
            // Tests: shows a sub-agent thread of the open chat as if the server listed it (`id` is a chat to
            // open as its thread); `clear` removes them.
            guard let app, let chatId = app.currentChatId else { throw Failure("no open chat") }
            let chat = app.controller(for: chatId)
            if r["clear"] as? Bool == true { chat.testChildren = []; return [:] }
            guard let id = r["id"] as? String else { throw Failure("missing id") }
            chat.testChildren.append(ChatChild(id: id, title: r["title"] as? String ?? "UITest sub-agent", type: "subagent",
                                               status: r["status"] as? String ?? "running", createdAt: Int(Date().timeIntervalSince1970)))
            return [:]
        case "pluginIconLinks":
            // Tests: the icon link each plugin and filter in the tools menu has, by id ("" for none).
            guard let app else { throw Failure("no app") }
            var links: [String: String] = [:]
            for tool in app.tools { links[tool.id] = app.api.flatMap(tool.iconURL)?.absoluteString ?? "" }
            for model in app.models { for filter in model.filters { links[filter.id] = filter.icon?.absoluteString ?? "" } }
            return links
        case "automations":
            // Tests: the automations the page has, and reads them again with `refresh`.
            guard let app else { throw Failure("no app") }
            if r["refresh"] as? Bool == true { Task { await app.automations.refresh(api: app.api) }; return [:] }
            func run(_ run: AutomationRun) -> [String: Any] {
                ["id": run.id, "succeeded": run.succeeded, "chatId": run.chatId ?? NSNull()]
            }
            var items: [[String: Any]] = []
            for item in app.automations.items {
                var d: [String: Any] = ["id": item.id, "name": item.name, "isActive": item.isActive]
                d["schedules"] = item.schedules
                d["prompt"] = item.action.prompt ?? ""
                d["model"] = item.action.modelId ?? ""
                d["newChat"] = { if case .prompt(_, _, let target) = item.action { return target.newChat }; return true }()
                d["runs"] = (app.automations.runs[item.id] ?? []).map(run)
                d["lastRun"] = item.lastRun.map(run) ?? NSNull()
                items.append(d)
            }
            let notices = AutomationWatcher.shared.posted.map { ["title": $0.title, "body": $0.body, "chatId": $0.chatId ?? NSNull()] as [String: Any] }
            return ["loaded": app.automations.loaded, "unavailable": app.automations.unavailable,
                    "running": Array(app.automations.running), "items": items, "notices": notices,
                    "frontmost": NSApp.isActive, "lastCheck": AutomationWatcher.shared.lastCheck]
        case "createAutomation":
            // Tests: makes a "UITest" automation that runs by hand, with the open model; its id on a later `poll`.
            if r["poll"] as? Bool == true {
                guard let result = createdAutomation else { return ["pending": true] }
                createdAutomation = nil
                return result
            }
            guard let app, let api = app.api else { throw Failure("no app") }
            createdAutomation = nil
            var form = AutomationForm()
            form.name = r["name"] as? String ?? "UITest automation"
            form.prompt = r["prompt"] as? String ?? "UITest. Reply with one word."
            form.modelId = r["model"] as? String ?? app.selectedModelId
            form.schedule = r["schedule"] as? String
            Task {
                do {
                    guard let item = try await api.createAutomation(form) else { createdAutomation = ["error": "not created"]; return }
                    AutomationWatcher.shared.noteNew(item.id)
                    app.automations.replace(item)
                    createdAutomation = ["id": item.id]
                } catch { createdAutomation = ["error": error.localizedDescription] }
            }
            return [:]
        case "deleteAutomation":
            guard let app, let id = r["id"] as? String else { throw Failure("missing id") }
            Task { await app.automations.delete(id, api: app.api) }
            return [:]
        case "dropOnSplit":
            // Tests: drops sidebar chat rows on the split view's empty pane, with the payload a drag from the
            // sidebar carries (synthetic events can't start a drag session).
            guard let app else { throw Failure("no app") }
            guard let ids = r["ids"] as? [String] else { throw Failure("missing ids") }
            return ["accepted": app.dropIntoSplit(ids.map(SidebarDrag.payload))]
        case "shareFolderLocally":
            // Tests: shows one of the person's folders as shared with them by someone else, read-only unless
            // `write`, until the folder list next loads (no such folder can be made with one account).
            guard let id = r["id"] as? String, let app else { throw Failure("missing id") }
            app.showFolderAsSharedForTesting(id, owner: r["owner"] as? String ?? "Someone", writeAccess: r["write"] as? Bool ?? false)
            return [:]
        case "deleteFolder":
            // Clean-up after tests: deletes a folder (its chats move out of it).
            guard let id = r["id"] as? String, let app else { throw Failure("missing id") }
            Task { await app.deleteFolder(id) }
            return [:]
        case "testChats":
            // Chats created since `since` (seconds) whose first question starts with `prefix` ("UITest"), in any
            // list (active, pinned, folders, archived), for a test run's sweep: generated titles drop the prefix.
            guard let api = app?.api, let prefix = r["prefix"] as? String else { throw Failure("missing prefix") }
            let since = r["since"] as? Int ?? 0
            if r["poll"] as? Bool == true {
                guard let found = testChatsFound else { return ["pending": true] }
                testChatsFound = nil
                return ["chats": found]
            }
            testChatsFound = nil
            Task {
                var found: [[String: Any]] = []
                var seen = Set<String>()
                let lists = [try? await api.chats(includeFolders: true), try? await api.pinnedChats(), try? await api.archivedChats()]
                for chat in lists.compactMap({ $0 }).joined() where chat.createdAt >= since && seen.insert(chat.id).inserted {
                    guard let record = try? await api.chat(chat.id) else { continue }
                    let messages = record.chat["history"]?["messages"]?.object?.values.map { $0 } ?? []
                    let first = messages.first { $0["role"]?.string == "user" && ($0["parentId"] == nil || $0["parentId"]?.isNull == true) }
                    if first?["content"]?.string?.hasPrefix(prefix) == true { found.append(["id": chat.id, "title": chat.title]) }
                }
                testChatsFound = found
            }
            return ["pending": true]
        case "createChat":
            // Saves a chat with one question and no reply (no model call), for tests that need many chats quickly.
            // Answers with the new id on a later `poll`.
            if r["poll"] as? Bool == true {
                guard let id = createdChatId else { return ["pending": true] }
                createdChatId = nil
                return ["id": id]
            }
            guard let app, let api = app.api, let question = r["question"] as? String else { throw Failure("missing question") }
            let title = r["title"] as? String ?? question
            createdChatId = nil
            Task {
                let id = UUID().uuidString.lowercased(), now = Int(Date().timeIntervalSince1970)
                let message: JSONValue = .object([
                    "id": .string(id), "role": .string("user"), "content": .string(question),
                    "parentId": .null, "childrenIds": .array([]), "timestamp": .number(Double(now)),
                ])
                var messages = [id: message], list = [message], current = id
                // With `reply`, the chat also has that answer (a made-up one).
                if let reply = r["reply"] as? String {
                    let answer = UUID().uuidString.lowercased()
                    let question: JSONValue = .object([
                        "id": .string(id), "role": .string("user"), "content": .string(question),
                        "parentId": .null, "childrenIds": .array([.string(answer)]), "timestamp": .number(Double(now)),
                    ])
                    let made: JSONValue = .object([
                        "id": .string(answer), "role": .string("assistant"), "content": .string(reply), "done": .bool(true),
                        "parentId": .string(id), "childrenIds": .array([]), "timestamp": .number(Double(now)),
                    ])
                    messages = [id: question, answer: made]
                    list = [question, made]
                    current = answer
                }
                let chat: JSONValue = .object([
                    "title": .string(title), "models": .array([]),
                    "history": .object(["messages": .object(messages), "currentId": .string(current)]),
                    "messages": .array(list), "timestamp": .number(Double(now * 1000)),
                ])
                let created = try? await api.createChat(chat)
                await app.reloadChats()
                createdChatId = created?.id ?? ""
            }
            return ["pending": true]
        case "deleteChat":
            guard let id = r["id"] as? String, let app else { throw Failure("missing id") }
            Task { await app.delete(id) }
            return [:]
        default:
            throw Failure("unknown cmd \(cmd)")
        }
    }

    // MARK: App state

    private static var currentChat: ChatController? {
        guard let app else { return nil }
        switch app.selection {
        case .newChat?: return app.draft
        case .chat(let id)?: return app.controller(for: id)
        default: return nil
        }
    }

    private static func state() -> [String: Any] {
        guard let app else { return [:] }
        var out: [String: Any] = [:]
        out["phase"] = "\(app.phase)"
        out["active"] = NSApp.isActive
        switch app.selection {
        case .chat(let id)?: out["selection"] = "chat:" + id
        case let other?: out["selection"] = "\(other)"
        case nil: out["selection"] = NSNull()
        }
        out["selectedModel"] = app.selectedModelId
        // Which build this is: its executable and when it was built, so a test run says what it tested.
        if let exe = Bundle.main.executableURL {
            let built = (try? FileManager.default.attributesOfItem(atPath: exe.path)[.modificationDate] as? Date) ?? nil
            out["build"] = ["executable": exe.path, "builtAt": built?.timeIntervalSince1970 ?? 0,
                            "pid": Int(ProcessInfo.processInfo.processIdentifier)]
        }
        out["models"] = app.models.map(\.id)
        func row(_ c: ChatSummary) -> [String: Any] {
            ["id": c.id, "title": c.title, "updatedAt": c.updatedAt, "createdAt": c.createdAt, "lastReadAt": c.lastReadAt ?? NSNull(), "unread": app.isUnread(c), "working": app.isWorking(c.id)]
        }
        out["sidebarChats"] = app.sidebarChats.prefix(60).map(row)
        out["pinned"] = app.pinned.map(row)
        out["recentChats"] = app.recentChats.prefix(20).map(row)
        out["modals"] = openModals()
        out["lastKeys"] = keyLog
        out["focusedText"] = (eventWindow?.firstResponder as? NSTextView)?.string ?? NSNull()
        out["sidebarPicked"] = app.sidebarPicked.sorted()
        func searchFields(_ v: NSView) -> [NSSearchField] { (v as? NSSearchField).map { [$0] } ?? v.subviews.flatMap(searchFields) }
        out["searchFieldText"] = (mainWindow?.contentView?.superview).map { searchFields($0).map(\.stringValue) } ?? []
        out["folders"] = app.folders.map { f -> [String: Any] in
            ["id": f.id, "name": f.name, "expanded": f.isExpanded, "parentId": f.parentId ?? NSNull(),
             "shared": f.isShared, "writeAccess": f.writeAccess, "symbol": f.symbol,
             "chats": (app.folderChats[f.id] ?? []).map(row)]
        }
        out["lastError"] = app.lastError ?? NSNull()
        out["firstResponder"] = mainWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? NSNull()
        out["eventWindow"] = eventWindow.map { "\(type(of: $0)) \($0.firstResponder.map { String(describing: type(of: $0)) } ?? "-") \(($0.firstResponder as? NSTextView)?.string ?? "")" } ?? NSNull()
        if let editor = (NSApp.keyWindow ?? mainWindow)?.firstResponder as? NSTextView {
            let range = editor.selectedRange()
            out["textSelection"] = ["location": range.location, "length": range.length, "text": editor.string]
        }
        if let chat = currentChat {
            var c: [String: Any] = [
                "chatId": chat.chatId ?? NSNull(),
                "title": chat.title,
                "isStreaming": chat.isStreaming,
                "isLoading": chat.isLoading,
                "composerText": chat.composer.text,
                "composerModel": chat.composer.model,
                "imageGeneration": chat.imageGeneration,
                // What a message sent now would carry as tool_ids and filter_ids.
                "toolIds": chat.activeToolIds(models: [chat.composer.model] + chat.composer.also).sorted(),
                "filterIds": chat.activeFilterIds(models: [chat.composer.model] + chat.composer.also).sorted(),
                "composerAlso": chat.composer.also,
                "streamingPeers": Array(chat.streamingPeers),
                "editing": chat.composer.editing?.id ?? NSNull(),
                "queued": chat.queued.map { ["text": $0.text, "state": "\($0.state)"] },
                "queueHeld": chat.queueHeld,
                "lastError": chat.lastError ?? NSNull(),
            ]
            c["messages"] = chat.path.map { m -> [String: Any] in
                [
                    "id": m.id, "role": m.role, "content": m.content, "text": m.text, "done": m.done, "followUps": m.followUps.count,
                    "error": m.error ?? NSNull(), "rating": m.rating ?? NSNull(),
                    "ratingReason": m.ratingReason ?? NSNull(), "ratingComment": m.ratingComment ?? NSNull(), "ratingScore": m.ratingScore ?? NSNull(), "model": m.model ?? NSNull(),
                    "parentId": m.parentId ?? NSNull(), "childrenIds": m.childrenIds,
                    "models": m.models, "modelIdx": m.modelIdx ?? NSNull(),
                    "imageFiles": m.replyFiles.filter { $0["type"]?.string == "image" }.count,
                ]
            }
            // The side-by-side replies of the last question asked of several models, each column's shown version.
            if let reply = chat.path.last(where: { !$0.isUser }), let columns = chat.replyColumns(around: reply) {
                c["columns"] = columns.map { entry -> [String: Any] in
                    ["modelIdx": entry.column.modelIdx, "model": entry.column.model, "ids": entry.column.ids,
                     "shown": entry.shown.id, "done": entry.shown.done, "text": entry.shown.text,
                     "followed": entry.shown.id == reply.id]
                }
            }
            c["subAgents"] = SubAgentThread.threads(in: chat).map { t -> [String: Any] in
                ["id": t.id, "title": t.title, "status": "\(t.status)"]
            }
            out["chat"] = c
        }
        out["panel"] = [
            "open": app.hasPanel, "collapsed": app.panelCollapsed, "title": app.panelTitle,
            "subAgents": app.openSubAgents.map { ["parentChatId": $0.parentChatId ?? NSNull(), "threadId": $0.threadId ?? NSNull(), "isSplit": $0.isSplit, "isNew": $0.isNew] as [String: Any] } ?? NSNull(),
        ] as [String: Any]
        return out
    }

    /// The scroll view holding the open chat's message rows (the one around the chat bar's view as a fallback).
    private static func transcriptScrollView() -> NSScrollView? {
        let markers = AutomationRegistry.live.filter { $0.markerID.hasPrefix("message.") || $0.markerID == "chat.field" }
        for marker in markers {
            var v: NSView? = marker.superview
            while let view = v {
                if let scroll = view as? NSScrollView, scroll.frame.width > 300 { return scroll }
                v = view.superview
            }
        }
        return nil
    }

    // MARK: Accessibility tree

    /// What is open over the window that a test may have left: sheets and alerts, popovers, the palettes, Settings.
    private static func openModals() -> [String] {
        var open: [String] = []
        for window in NSApp.windows where window.isVisible {
            if let sheet = window.attachedSheet {
                // An alert's own words, so a test that leaves one says which.
                func texts(_ v: NSView) -> [String] {
                    ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(texts)
                }
                let words = sheet.contentView.map(texts)?.filter { !$0.isEmpty }.joined(separator: " / ") ?? ""
                open.append("sheet \(type(of: sheet)) \"\(sheet.title)\"" + (words.isEmpty ? "" : " (\(words))"))
            }
            let kind = String(describing: type(of: window))
            if kind.contains("Popover") { open.append("popover") }
            if window.level.rawValue > NSWindow.Level.normal.rawValue, !(window is NSPanel), window.canBecomeKey {
                open.append("window \(kind) \"\(window.title)\"")
            }
        }
        if NSApp.modalWindow != nil { open.append("modal \(NSApp.modalWindow!.title)") }
        if !openMenus.isEmpty { open.append("menu") }
        if let app {
            if app.showingSettings { open.append("Settings") }
            if app.workspaceEditor != nil { open.append("editor palette") }
        }
        return open
    }

    /// CGWindowListCreateImage is unavailable in the macOS 15 SDK but still exported; looked up at run time.
    static func windowServerImage(_ window: NSWindow) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        // .null rect, optionIncludingWindow (8), boundsIgnoreFraming (1)
        return fn(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue()
    }

    static func windowServerImage(above window: NSWindow) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let screen = NSScreen.screens.first else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        let frame = window.frame
        let bounds = CGRect(x: frame.minX, y: screen.frame.height - frame.maxY, width: frame.width, height: frame.height)
        // optionOnScreenAboveWindow (2) | optionIncludingWindow (8), bestResolution (8)
        return fn(bounds, 2 | 8, UInt32(window.windowNumber), 8)?.takeRetainedValue()
    }

    /// The window server's picture of every visible window of the app together (sheets, panels and open menus over the
    /// main window), cut to the main window's frame, or to all of them with `union`.
    static func windowServerImage(all main: NSWindow, union: Bool) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let screen = NSScreen.screens.first else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        let windows = NSApp.windows.filter { $0.isVisible && !String(describing: type(of: $0)).contains("StatusBar") && $0.frame.width > 40 }
        var frame = main.frame
        if union { for w in windows { frame = frame.union(w.frame) } }
        let bounds = CGRect(x: frame.minX, y: screen.frame.height - frame.maxY, width: frame.width, height: frame.height)
        var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        guard let array = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        // boundsIgnoreFraming (1) | bestResolution (8)
        return fn(bounds, array, 9)?.takeRetainedValue()
    }

    private static func firstOutline(in view: NSView) -> NSOutlineView? {
        if let outline = view as? NSOutlineView { return outline }
        for sub in view.subviews { if let found = firstOutline(in: sub) { return found } }
        return nil
    }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }
            ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible && !($0 is NSPanel) && $0.contentView != nil && $0.canBecomeMain }
    }

    private static func children(_ element: Any) -> [Any] {
        (element as? NSAccessibilityProtocol)?.accessibilityChildren() ?? []
    }

    private static func info(_ element: Any) -> [String: Any] {
        guard let ax = element as? NSAccessibilityProtocol else { return [:] }
        var d: [String: Any] = [:]
        if let role = ax.accessibilityRole() { d["role"] = role.rawValue }
        if let id = ax.accessibilityIdentifier(), !id.isEmpty { d["id"] = id }
        if let label = ax.accessibilityLabel(), !label.isEmpty { d["label"] = label }
        if let title = ax.accessibilityTitle(), !title.isEmpty { d["title"] = title }
        if let help = ax.accessibilityHelp(), !help.isEmpty { d["help"] = help }
        if let value = ax.accessibilityValue() {
            if let s = value as? String { d["value"] = s } else if let n = value as? NSNumber { d["value"] = n }
        }
        if !ax.isAccessibilityEnabled() { d["enabled"] = false }
        if ax.isAccessibilitySelected() { d["selected"] = true }
        let f = ax.accessibilityFrame()
        if f != .zero { d["frame"] = [Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)] }
        return d
    }

    private static func node(_ element: Any, depth: Int) -> [String: Any]? {
        var d = info(element)
        if depth > 0 {
            let kids = children(element).compactMap { node($0, depth: depth - 1) }
            if !kids.isEmpty { d["children"] = kids }
        }
        return d.isEmpty ? nil : d
    }

    private static func walk(_ element: Any, depth: Int = 0, _ visit: (Any) -> Void) {
        guard depth < 80 else { return }
        visit(element)
        for child in children(element) { walk(child, depth: depth + 1, visit) }
    }

    /// Elements matching `id` (exact), `label` (exact, or `contains` for a substring), `role` and `value`,
    /// in all visible windows (panels and sheets too); `within` narrows to descendants of an element with that id.
    private static var spotlightFound: [String] = []
    private static var spotlightDone = false
    private static var spotlightError = ""
    private static var spotlightQuery: CSSearchQuery?

    private static func matches(_ r: [String: Any]) throws -> [(element: Any, window: NSWindow)] {
        let id = r["id"] as? String
        let label = r["label"] as? String
        let contains = r["contains"] as? String
        let role = r["role"] as? String
        let within = r["within"] as? String
        guard id != nil || label != nil || contains != nil || role != nil else { throw Failure("give id, label, contains or role") }
        var found: [(Any, NSWindow)] = []
        let windows = NSApp.windows.filter(\.isVisible).sorted { a, b in (a is NSPanel ? 0 : 1) < (b is NSPanel ? 0 : 1) }
        for window in windows {
            var roots: [Any] = [window]
            if let within {
                roots = []
                walk(window) { if (($0 as? NSAccessibilityProtocol)?.accessibilityIdentifier()) == within { roots.append($0) } }
            }
            for root in roots {
                walk(root) { element in
                    let d = info(element)
                    if let id, d["id"] as? String != id { return }
                    if let role, d["role"] as? String != role { return }
                    let texts = [d["label"], d["title"], d["value"], d["help"]].compactMap { $0 as? String }
                    if let label, !texts.contains(label) { return }
                    if let contains, !texts.contains(where: { $0.localizedCaseInsensitiveContains(contains) }) { return }
                    found.append((element, window))
                }
            }
        }
        return found
    }

    private static func one<T>(_ found: [T], _ r: [String: Any]) throws -> T {
        if found.isEmpty { throw Failure("nothing matches \(r.filter { $0.key != "cmd" })") }
        let index = r["index"] as? Int ?? 0
        let i = index < 0 ? found.count + index : index
        guard found.indices.contains(i) else { throw Failure("only \(found.count) match") }
        return found[i]
    }

    /// `uiTestID` markers on screen whose id is `id`, or starts with `prefix`; `within` keeps those inside
    /// the marker with that id (a message row, the sidebar).
    private static func marks(_ r: [String: Any]) throws -> [AutomationMarker.MarkerView] {
        let id = r["id"] as? String, prefix = r["prefix"] as? String
        let live = AutomationRegistry.live
        var found = live.filter { v in
            if let id { return v.markerID == id }
            if let prefix { return v.markerID.hasPrefix(prefix) }
            return false
        }
        if let within = r["within"] as? String {
            if let container = live.first(where: { $0.markerID == within }) {
                let frame = AutomationRegistry.screenFrame(container).insetBy(dx: -1, dy: -1)
                found = found.filter { $0.scope == within || frame.contains(AutomationRegistry.screenFrame($0)) }
            } else if live.contains(where: { $0.scope == within }) {
                // A group with no view of its own around its rows (a list section): its rows carry its name.
                found = found.filter { $0.scope == within }
            } else {
                throw Failure("no \(within) on screen")
            }
        }
        return found
    }

    private static func describe(_ v: AutomationMarker.MarkerView) -> [String: Any] {
        let f = v.convert(v.bounds, to: nil)
        let h = v.window?.contentView?.bounds.height ?? 0
        return ["id": v.markerID, "scope": v.scope ?? NSNull(), "frame": [Int(f.minX), Int(h - f.maxY), Int(f.width), Int(f.height)],
                "window": v.window.map { String(describing: type(of: $0)) } ?? ""]
    }

    // MARK: Events

    /// Where keys go: an alert or sheet over the window when one is up (its text field), else the key window.
    private static var eventWindow: NSWindow? {
        let window = NSApp.keyWindow
            ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeKey && $0.level.rawValue > NSWindow.Level.normal.rawValue }
            ?? mainWindow
        if let sheet = window?.attachedSheet { return sheet }
        // A popover or menu panel (Retry's "Suggest a change") whose text field was just clicked: it isn't key
        // while Linda is in the background, but its field has the focus.
        if let popover = clickedWindow, popover !== window, popover.isVisible, popover.firstResponder is NSTextView {
            return popover
        }
        // A machine's screen in its own window, clicked while the person has its controls: it isn't key while
        // Linda is in the background, but it is where they type.
        if let screen = clickedWindow, screen !== window, screen.isVisible,
           (screen.firstResponder as? DesktopScreenNSView)?.isControlling == true {
            return screen
        }
        return window
    }

    /// The last `testChats` search's result, until it's read.
    private static var testChatsFound: [[String: Any]]?
    private static var createdChatId: String?
    private static var createdAutomation: [String: Any]?

    /// The window of the last view clicked by marker.
    private static weak var clickedWindow: NSWindow?

    /// The last keys the hook sent (characters, key code, modifiers), for a test to say which key did what.
    private static var keyLog: [String] = []

    private static func sendKey(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) throws {
        guard let window = eventWindow else { throw Failure("no window") }
        keyLog.append("\(String(reflecting: characters)) code \(keyCode) mods \(modifiers.rawValue)")
        if keyLog.count > 40 { keyLog.removeFirst(keyLog.count - 40) }
        let plain = modifiers.contains(.shift) ? characters : characters
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: plain,
                                               isARepeat: false, keyCode: keyCode) else { throw Failure("bad key event") }
            if NSApp.isActive {
                NSApp.sendEvent(event)
            } else if type == .keyDown, modifiers.contains(.command) {
                if !window.performKeyEquivalent(with: event), !(NSApp.mainMenu?.performKeyEquivalent(with: event) ?? false) {
                    window.sendEvent(event)
                }
            } else {
                window.sendEvent(event)
            }
        }
    }

    private static var clickNumber = 0
    /// Sidebar rows that a click picks in the list (chats and the destinations), not controls inside rows.
    private static func isListRow(_ id: String?) -> Bool {
        guard let id else { return false }
        return id.hasPrefix("sidebar.chat.") || SidebarItem.defaultItems.contains { id == "sidebar.\($0)" }
    }

    private static func click(at point: CGPoint, in window: NSWindow, count: Int, right: Bool, listRow: Bool = false, extend: String? = nil) {
        let down: NSEvent.EventType = right ? .rightMouseDown : .leftMouseDown
        let up: NSEvent.EventType = right ? .rightMouseUp : .leftMouseUp
        clickNumber += 1
        // A list row: synthetic mouse events don't reach the list's own selection in a window that isn't key, so the
        // row is picked as a click would pick it (the list reports the change, and SwiftUI's selection follows).
        var hit = listRow ? window.contentView?.superview?.hitTest(point) : nil
        while let v = hit, !(v is NSTableView) { hit = v.superview }
        if let table = hit as? NSTableView, !right {
            let row = table.row(at: table.convert(point, from: nil))
            if row >= 0, table.delegate?.tableView?(table, shouldSelectRow: row) ?? true {
                if extend == "shift", table.selectedRow >= 0 {
                    table.selectRowIndexes(IndexSet(integersIn: min(table.selectedRow, row)...max(table.selectedRow, row)), byExtendingSelection: true)
                } else {
                    table.selectRowIndexes([row], byExtendingSelection: extend != nil)
                }
                return
            }
        }
        // A segmented control (a toolbar Menu with a primary action, such as the panel's Edit) tracks the mouse in a
        // loop of its own after the press, and holding it opens its menu: queue the release first, so the loop
        // finds it at once and the press is a click.
        if !right, count <= 1, window.contentView?.superview?.hitTest(point) is NSSegmentedControl,
           let downEvent = NSEvent.mouseEvent(with: down, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: 1, pressure: 1),
           let upEvent = NSEvent.mouseEvent(with: up, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: 1, pressure: 0) {
            NSApp.postEvent(upEvent, atStart: true)
            window.sendEvent(downEvent)
            return
        }
        // A machine's screen while Linda is in the background (the live test's machine is this Mac, and its own click
        // puts another app in front): the window would keep a click that only brings it forward (the view takes no
        // first click), so the screen's view gets the events itself.
        let screen = !NSApp.isActive || !window.isKeyWindow ? window.contentView?.superview?.hitTest(point) as? DesktopScreenNSView : nil
        for n in 1...max(1, count) {
            for type in [down, up] {
                if let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: n,
                                              pressure: type == down ? 1 : 0) {
                    guard let screen else { window.sendEvent(e); continue }
                    switch type {
                    case .leftMouseDown: screen.mouseDown(with: e)
                    case .leftMouseUp: screen.mouseUp(with: e)
                    case .rightMouseDown: screen.rightMouseDown(with: e)
                    default: screen.rightMouseUp(with: e)
                    }
                }
            }
        }
    }

    private static func move(to point: CGPoint, in window: NSWindow) {
        if let e = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    private static func modifierFlags(_ names: [String]) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        for name in names {
            switch name.lowercased() {
            case "cmd", "command": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "option", "alt": flags.insert(.option)
            case "ctrl", "control": flags.insert(.control)
            default: break
            }
        }
        return flags
    }

    private static func namedKey(_ name: String) throws -> (String, UInt16) {
        switch name.lowercased() {
        case "return", "enter": return ("\r", 36)
        case "tab": return ("\t", 48)
        case "escape", "esc": return ("\u{1b}", 53)
        case "delete", "backspace": return ("\u{7f}", 51)
        case "up": return (String(UnicodeScalar(NSUpArrowFunctionKey)!), 126)
        case "down": return (String(UnicodeScalar(NSDownArrowFunctionKey)!), 125)
        case "left": return (String(UnicodeScalar(NSLeftArrowFunctionKey)!), 123)
        case "right": return (String(UnicodeScalar(NSRightArrowFunctionKey)!), 124)
        case "space": return (" ", 49)
        default:
            guard name.count == 1, let ch = name.lowercased().first, let key = key(for: ch), !key.shift else {
                throw Failure("unknown key \(name)")
            }
            return (String(ch), key.code)
        }
    }

    /// A character's key on a US layout (so shortcuts that match on the key, not the character, see the right one), and whether it takes Shift; nil when it has none here.
    private static func key(for ch: Character) -> (code: UInt16, shift: Bool)? {
        if let code = keyCodes[ch] { return (code, false) }
        let shifted: [Character: Character] = [
            ":": ";", "_": "-", "+": "=", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7",
            "*": "8", "(": "9", ")": "0", "{": "[", "}": "]", "|": "\\", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
        ]
        if let base = shifted[ch], let code = keyCodes[base] { return (code, true) }
        if ch.isUppercase, let lower = ch.lowercased().first, let code = keyCodes[lower] { return (code, true) }
        return nil
    }

    private static let keyCodes: [Character: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
            "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
            "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
            ".": 47, " ": 49, "`": 50, "\n": 36, "\r": 36,
    ]
}

/// Where a `uiTestID` view is: an invisible AppKit view behind it, sized as it is, that the hook finds by id
/// to click its centre or report its frame. Never takes a click itself.
struct AutomationMarker: NSViewRepresentable {
    let id: String
    @Environment(\.uiTestScope) private var scope
    func makeNSView(context: Context) -> MarkerView {
        let view = MarkerView()
        updateNSView(view, context: context)
        AutomationRegistry.add(view)
        return view
    }
    func updateNSView(_ view: MarkerView, context: Context) {
        view.markerID = id
        view.scope = scope
    }

    final class MarkerView: NSView {
        var markerID = ""
        var scope: String?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var isFlipped: Bool { true }
    }
}

@MainActor
enum AutomationRegistry {
    private final class Weak { weak var view: AutomationMarker.MarkerView?; init(_ v: AutomationMarker.MarkerView) { view = v } }
    private static var views: [Weak] = []

    static func add(_ view: AutomationMarker.MarkerView) {
        views.removeAll { $0.view == nil }
        views.append(Weak(view))
    }

    /// Markers on screen (in a visible window, not hidden, with a size), top to bottom, then left to right.
    static var live: [AutomationMarker.MarkerView] {
        views.removeAll { $0.view == nil }
        return views.compactMap(\.view)
            .filter { v in
                guard let w = v.window, w.isVisible, !v.isHiddenOrHasHiddenAncestor else { return false }
                return v.bounds.width > 0 && v.bounds.height > 0
            }
            .sorted { a, b in
                let fa = screenFrame(a), fb = screenFrame(b)
                return fa.maxY != fb.maxY ? fa.maxY > fb.maxY : fa.minX < fb.minX
            }
    }

    static var debugCounts: [String: Int] {
        let all = views.compactMap(\.view)
        return ["registered": all.count, "inWindow": all.filter { $0.window != nil }.count,
                "visible": all.filter { $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor }.count,
                "sized": all.filter { $0.bounds.width > 0 && $0.bounds.height > 0 }.count]
    }

    static func screenFrame(_ v: NSView) -> CGRect {
        guard let w = v.window else { return .zero }
        return w.convertToScreen(v.convert(v.bounds, to: nil))
    }
}
#endif
