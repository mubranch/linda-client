//
//  DesktopStream.swift
//  Linda
//
//  A live view of a machine's screen: the websocket Open WebUI proxies to Open Terminal's `/desktop/stream`.
//

#if os(macOS)
import AppKit
import Observation
import SystemConfiguration

/// Reads the stream's pictures off the main actor: each message is painted over the ones before.
actor DesktopDecoder {
    private let canvas = DesktopCanvas()

    /// The whole screen after this message, or nil when the message isn't a picture this app reads.
    func draw(_ data: Data) -> CGImage? {
        guard let packet = try? DesktopFramePacket(data), canvas.draw(packet) else { return nil }
        return canvas.image()
    }
}

/// One connection to a machine's screen. It asks the machine for its desktop (which starts it), opens the
/// stream, sends the session as the first message, then draws each picture and answers it, so the machine
/// sends the next. It reconnects when the stream drops, as Open WebUI's viewer does.
@Observable
final class DesktopStream {
    enum Phase: Equatable {
        case idle, connecting, live, reconnecting
        /// It won't work until something changes (a permission on the machine, access to it); Retry asks again.
        case failed(String)
    }

    let machineId: String
    private(set) var phase: Phase = .idle
    /// The screen as last drawn.
    private(set) var frame: CGImage?
    /// The picture's size in its own pixels; input is sent in these.
    private(set) var pictureSize: CGSize = .zero
    /// The picture already has the machine's pointer in it.
    private(set) var pictureHasPointer = false
    /// Messages drawn since the stream was made (the debug probe reports it).
    @ObservationIgnored private(set) var framesDrawn = 0
    /// Times the stream was opened (the debug probe reports it; more than one is a reconnect).
    @ObservationIgnored private(set) var connections = 0

    @ObservationIgnored private let api: APIClient
    /// The chat's id on the server, read at each connect: a new chat gets its id with its first message.
    @ObservationIgnored private let chatId: () -> String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?

    init(api: APIClient, machineId: String, chatId: @escaping () -> String?) {
        self.api = api
        self.machineId = machineId
        self.chatId = chatId
    }

    var isRunning: Bool { task != nil }

    func start() {
        guard task == nil else { return }
        phase = .connecting
        task = Task { [weak self] in await self?.run() }
    }

    func stop() {
        task?.cancel()
        task = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        phase = .idle
    }

    func retry() {
        stop()
        start()
    }

    /// Sends the person's input. Nothing goes out unless the screen is live.
    func send(_ input: DesktopInput) {
        guard phase == .live, let socket else { return }
        #if DEBUG
        if sentForTesting.count < 5000 { sentForTesting.append(input.json) }
        #endif
        socket.send(.string(input.json)) { _ in }
    }

    #if DEBUG
    /// Tests: the person's input sent on this stream so far, as it went out, oldest first.
    @ObservationIgnored var sentForTesting: [String] = []
    /// Tests: the connection drops, as when the network does; the stream reconnects by itself.
    func dropForTesting() { socket?.cancel(with: .abnormalClosure, reason: nil) }
    #endif

    private struct Refused: Error { var message: String }

    private func run() async {
        var delay = 0.25
        while !Task.isCancelled {
            do {
                let info = try await api.machineDesktop(machineId, chatId: chatId())
                guard info["transport"]?.string == "frames" else {
                    return fail("This machine's screen can't be shown in Linda yet.")
                }
                pictureHasPointer = info["cursor"]?.bool == true
                if pictureSize == .zero, let width = info["width"]?.int, let height = info["height"]?.int, width > 0, height > 0 {
                    pictureSize = CGSize(width: width, height: height)
                }
                try await receive { delay = 0.25 }
            } catch is CancellationError {
                return
            } catch let refused as Refused {
                return fail(refused.message)
            } catch let error as APIError where DesktopInput.refuses(status: error.status) {
                // The machine or the server said no: a missing permission on it, no such machine, no desktop to show.
                return fail(error.message)
            } catch {
                // Offline, restarting or a dropped connection: try again.
            }
            if Task.isCancelled { return }
            phase = .reconnecting
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 5)
        }
    }

    private func fail(_ message: String) {
        guard !Task.isCancelled else { return }
        socket = nil
        task = nil
        phase = .failed(message)
    }

    private func receive(onPicture: () -> Void) async throws {
        guard let url = api.machineDesktopStream(machineId), let token = api.token else {
            throw Refused(message: "Sign in again to see this screen.")
        }
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.maximumMessageSize = 64 << 20
        self.socket = socket
        connections += 1
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        let decoder = DesktopDecoder()
        do {
            try await socket.send(.string(DesktopInput.auth(token: token, chatId: chatId()).json))
            while true {
                let message = try await socket.receive()
                try Task.checkCancellation()
                guard case .data(let data) = message else { continue }
                let image = await decoder.draw(data)
                // Stopped while the picture was drawn: nothing of it shows.
                try Task.checkCancellation()
                if let image {
                    frame = image
                    pictureSize = CGSize(width: image.width, height: image.height)
                    framesDrawn += 1
                    phase = .live
                    onPicture()
                }
                // Every message is answered, drawn or not: the machine waits for it before sending more.
                try await socket.send(.string(DesktopInput.frameAck(window: 3).json))
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // Open WebUI closes with 4001 (session), 4003 (no access) or 4004 (no such machine) when it refuses.
            let code = socket.closeCode.rawValue
            if (4000..<5000).contains(code) {
                let reason = socket.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                throw Refused(message: reason.isEmpty ? "The server refused to show this screen." : reason)
            }
            throw error
        }
    }
}

/// A chat's view of its machine's screen: the stream, whether the person has taken control, and where it shows.
@Observable
final class DesktopSession {
    let machineId: String
    let stream: DesktopStream
    private(set) weak var chat: ChatController?
    /// The reply whose card shows the screen.
    var messageId: String
    /// The person's clicks and keys go to the machine.
    private(set) var controlling = false
    /// Taking over stopped a reply, so handing back asks the model to go on.
    private(set) var stoppedReply = false
    /// Shown in its own window instead of the reply.
    var poppedOut = false
    /// One line in the reply instead of the screen: the reply ended with nobody watching in control. Show Screen opens it.
    var folded = false
    /// Views showing the screen now; the stream runs while there is one.
    @ObservationIgnored private var viewers = 0

    static let handBackMessage = "I took over the desktop for a moment. Look at the screen again and continue."

    init(chat: ChatController, api: APIClient, machineId: String, messageId: String) {
        self.chat = chat
        self.machineId = machineId
        self.messageId = messageId
        stream = DesktopStream(api: api, machineId: machineId) { [weak chat] in chat?.chatId }
    }

    func viewerAppeared() {
        viewers += 1
        stream.start()
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        // A moment's grace: moving the view (to its window and back) shouldn't reconnect.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.viewers == 0 else { return }
            // Nothing stays held down on the machine while its screen isn't shown.
            self.stream.send(.release)
            self.stream.stop()
        }
    }

    /// Take over: the running reply stops, and the person's input goes to the machine.
    func takeOver() {
        guard !controlling else { return }
        if let chat, chat.isStreaming {
            stoppedReply = true
            Task { await chat.stop() }
        }
        controlling = true
    }

    /// Hand back: view only again, and the model is asked to go on if taking over stopped it.
    func handBack() {
        guard controlling else { return }
        endControl()
        guard stoppedReply, let chat else { return }
        stoppedReply = false
        Task {
            await chat.send(Self.handBackMessage, attachments: [], model: chat.composer.model, also: chat.composer.also,
                            codeInterpreter: chat.composer.codeInterpreter)
        }
    }

    private func endControl() {
        stream.send(.release)
        controlling = false
    }

    func close() {
        if controlling { endControl() }
        stream.stop()
    }
}

/// The screens Linda shows and the Stop bar, for all chats.
@Observable
final class DesktopCenter {
    private var sessions: [UUID: DesktopSession] = [:]
    @ObservationIgnored private var windows: [UUID: DesktopWindow] = [:]
    @ObservationIgnored private let stopBar = DesktopStopBar()

    init() {
        // Linda quits: Cua Driver's sessions end with it, so its cursor isn't left on the screen without Linda.
        // The wait is short and only as long as Cua Driver takes to answer; nothing waits when it wasn't used.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await CuaDriverLink.shared.stop()
                done.signal()
            }
            _ = done.wait(timeout: .now() + 2)
        }
    }
    @ObservationIgnored private lazy var localNames: [String] = {
        // The Mac's name and its name on the network, as System Settings shows them (no lookup on the network).
        [SCDynamicStoreCopyComputerName(nil, nil) as String?, SCDynamicStoreCopyLocalHostName(nil) as String?].compactMap { $0 }
    }()

    /// DEBUG: `LINDA_DESKTOP_FORCE_LIVE=1` treats every device as another Mac, to test the live view on this one.
    static let forcesLive: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["LINDA_DESKTOP_FORCE_LIVE"] == "1"
        #else
        false
        #endif
    }()

    func session(for chat: ChatController) -> DesktopSession? { sessions[chat.id] }

    /// The device's name as the machine picker shows it.
    func deviceName(_ machineId: String, app: AppModel) -> String {
        app.machines.first { $0.id == machineId }?.displayName ?? app.deviceNames[machineId] ?? "Your device"
    }

    /// Whether a paired device is this Mac: showing its screen here would show Linda itself.
    func isThisMac(_ machineId: String, app: AppModel) -> Bool {
        let name = app.machines.first { $0.id == machineId }?.name ?? app.deviceNames[machineId] ?? ""
        let tetherRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == DesktopHost.tetherBundleId }
        return DesktopHost.isThisMac(deviceName: name, localNames: localNames, tetherRunning: tetherRunning,
                                     forceRemote: Self.forcesLive)
    }

    /// Whether a chat's machine is a device whose screen can be shown here (another Mac's).
    func showsLiveScreen(for chat: ChatController) -> Bool {
        guard let app = chat.app, let machineId = chat.machineId, Machine.isDevice(machineId) else { return false }
        return !isThisMac(machineId, app: app)
    }

    /// The chat whose screen is in `window` (its own window), for Stop while that window is the one in front.
    func chat(inWindow window: NSWindow?) -> ChatController? {
        guard let window, let id = windows.first(where: { $0.value.holds(window) })?.key else { return nil }
        return sessions[id]?.chat
    }

    /// A reply being written used the desktop: another Mac's screen shows in that reply, this Mac's gets the Stop bar.
    func replyUsedDesktop(chat: ChatController, messageId: String) {
        guard let app = chat.app else { return }
        if DesktopTool.driver(in: chat.messages[messageId]?.output ?? []) == .cua {
            // Cua Driver works on this Mac, whatever machine the chat has: the Stop bar, never a live picture.
            stopBar.show(for: chat, messageId: messageId, app: app)
            return
        }
        guard let machineId = chat.machineId, Machine.isDevice(machineId) else { return }
        #if DEBUG
        trace.append("used \(messageId) thisMac=\(isThisMac(machineId, app: app))")
        #endif
        if isThisMac(machineId, app: app) {
            stopBar.show(for: chat, messageId: messageId, app: app)
        } else {
            show(chat: chat, messageId: messageId)
        }
    }

    /// A call for Cua Driver arrived for a reply being written: the Stop bar, whatever the reply's steps show.
    func replyUsedCua(chat: ChatController, app: AppModel, messageId: String) {
        stopBar.show(for: chat, messageId: messageId, app: app)
    }

    /// Shows the chat's machine's screen in a reply (the Show Screen row, or a reply using the desktop).
    func show(chat: ChatController, messageId: String) {
        guard let app = chat.app, let api = Self.api(app), let machineId = chat.machineId else { return }
        if let session = sessions[chat.id], session.machineId == machineId {
            if session.messageId != messageId { session.messageId = messageId }
            if session.folded { session.folded = false }
            return
        }
        closeSession(of: chat)
        sessions[chat.id] = DesktopSession(chat: chat, api: api, machineId: machineId, messageId: messageId)
    }

    #if DEBUG
    /// Tests: what the desktop was asked to do, in order (a reply using it, the server's tab events, a reply ending).
    @ObservationIgnored var trace: [String] = []
    var stopBarShown: Bool { stopBar.isShown }
    var steerBar: DesktopStopBar { stopBar }
    var stopBarHasShortcut: Bool { stopBar.hasShortcut }
    static func text(_ value: JSONValue) -> String {
        (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
    }
    #endif

    func replyEnded(chat: ChatController) {
        #if DEBUG
        if stopBar.isShown { trace.append("ended, Stop bar hidden") }
        #endif
        stopBar.hide(for: chat)
        // A job the reply handed to the model for desktop control stops with the reply.
        chat.app?.desktopAgent.cancel(owner: chat)
        // A reply that used Cua Driver without the Stop bar coming up lets go of it here.
        if !stopBar.inUse { stopBar.letGo() }
        // Nothing more happens on the screen: it folds to one line (and stops streaming), unless the person
        // has the controls or put it in a window.
        if let session = sessions[chat.id], !session.controlling, !session.poppedOut { session.folded = true }
    }

    private static func api(_ app: AppModel) -> APIClient? {
        #if DEBUG
        if let testServer { return APIClient(baseURL: testServer, token: "test") }
        #endif
        return app.api
    }

    #if DEBUG
    /// Tests: a stand-in server the screens are read from instead of the signed-in one.
    static var testServer: URL?
    #endif

    // MARK: The screen's own window

    func popOut(_ session: DesktopSession) {
        guard let chat = session.chat, let app = chat.app, windows[chat.id] == nil else { return }
        session.poppedOut = true
        let id = chat.id
        windows[id] = DesktopWindow(session: session, title: deviceName(session.machineId, app: app), app: app) { [weak self] in
            self?.windows[id] = nil
            session.poppedOut = false
        }
    }

    /// Bring back: the window closes and the reply shows the screen again.
    func bringBack(_ session: DesktopSession) {
        guard let chat = session.chat else { return }
        windows[chat.id]?.close()
    }

    private func closeSession(of chat: ChatController) {
        windows[chat.id]?.close()
        sessions.removeValue(forKey: chat.id)?.close()
    }

    /// Signed out: nothing stays connected.
    func closeAll() {
        for window in Array(windows.values) { window.close() }
        for session in sessions.values { session.close() }
        sessions = [:]
        stopBar.hide()
    }
}
#endif

#if DEBUG && os(macOS)
extension DesktopCenter {
    /// DEBUG, for the automation hook's `desktopProbe`: connects to a machine's screen (once) and says what has
    /// arrived so far; with `picture`, the screen as drawn, as a JPEG at most 1280 points wide; `drop` cuts the
    /// connection (it reconnects); `move` sends one pointer move and `key` one key going down or up. Otherwise it
    /// sends the machine nothing but the session and the answers to pictures.
    func probe(_ machineId: String, app: AppModel, picture: Bool, stop: Bool, drop: Bool = false, move: [Int]? = nil,
               key: String? = nil, down: Bool? = nil) -> [String: Any] {
        guard let api = Self.api(app) else { return ["error": "not signed in"] }
        if Self.probeStream?.machineId != machineId {
            Self.probeStream?.stop()
            Self.probeStream = DesktopStream(api: api, machineId: machineId) { nil }
        }
        guard let stream = Self.probeStream else { return [:] }
        // Started once: a stream that failed stays failed, so the probe can say why.
        if stream.phase == .idle, !stop { stream.start() }
        if drop { stream.dropForTesting() }
        // One pointer move with no button held, to see that input is taken.
        if let move, move.count == 2 { stream.send(.mouse(x: move[0], y: move[1], buttons: 0)) }
        // One key going down or up, by its name on the wire ("MetaLeft", "Period"): a real key press on the machine.
        if let key, let down { stream.send(.key(code: key, down: down)) }
        var result: [String: Any] = [
            "name": app.machines.first { $0.id == machineId }?.name ?? "(not listed)",
            "localNames": localNames, "isThisMac": isThisMac(machineId, app: app), "forcedLive": Self.forcesLive,
            "devices": app.machines.filter(\.isDevice).map { "\($0.id) \($0.name)" },
            "phase": String(describing: stream.phase), "frames": stream.framesDrawn, "connections": stream.connections,
            "width": Int(stream.pictureSize.width), "height": Int(stream.pictureSize.height),
            "pictureHasPointer": stream.pictureHasPointer,
        ]
        if picture, let frame = stream.frame {
            let scale = min(1, 1280 / CGFloat(frame.width))
            let size = NSSize(width: CGFloat(frame.width) * scale, height: CGFloat(frame.height) * scale)
            let small = NSImage(size: size, flipped: false) { rect in
                NSGraphicsContext.current?.cgContext.draw(frame, in: rect)
                return true
            }
            if let tiff = small.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                result["jpeg"] = jpeg.base64EncodedString()
            }
        }
        if stop {
            stream.stop()
            Self.probeStream = nil
        }
        return result
    }

    private static var probeStream: DesktopStream?

    /// Tests: a question and a reply that used the machine's screen three times, with `shots` as the screenshots.
    static func testReply(shots: [String], working: Bool = false) -> [ChatMessage] {
        func call(_ id: String, _ arguments: String, shot: String?) -> [JSONValue] {
            var parts: [JSONValue] = [.object(["type": .string("input_text"), "text": .string("manage_desktop: Image file read successfully.")])]
            if let shot { parts.append(.object(["type": .string("input_image"), "image_url": .string(shot)])) }
            return [.object(["type": .string("function_call"), "call_id": .string(id), "name": .string(DesktopTool.name),
                             "arguments": .string(arguments), "status": .string("completed")]),
                    .object(["type": .string("function_call_output"), "call_id": .string(id), "status": .string("completed"),
                             "output": .array(parts)])]
        }
        var question = ChatMessage(id: "q1", parentId: nil, role: "user", content: "Open the report on the Mac mini.")
        question.childrenIds = ["a1"]
        var reply = ChatMessage(id: "a1", parentId: "q1", role: "assistant", content: "The report is open.")
        reply.output = call("c1", #"{"method":"screenshot"}"#, shot: shots.first)
            + call("c2", #"{"method":"update","actions":[{"action":"click","x":400,"y":300}]}"#, shot: shots.dropFirst().first)
            + call("c3", #"{"method":"update","actions":[{"action":"type","text":"quarterly report"},{"action":"key","key":"enter"}]}"#,
                   shot: shots.dropFirst(2).first)
        if working {
            // Still being written: a fourth call runs.
            reply.content = ""
            reply.done = false
            reply.output.append(.object(["type": .string("function_call"), "call_id": .string("c4"), "name": .string(DesktopTool.name),
                                         "arguments": .string(#"{"method":"update","actions":[{"action":"drag","x":212,"y":340,"to_x":905,"to_y":512}]}"#),
                                         "status": .string("in_progress")]))
        } else {
            reply.output.append(.object(["type": .string("message"), "role": .string("assistant"), "status": .string("completed"),
                                         "content": .array([.object(["type": .string("output_text"), "text": .string("The report is open.")])])]))
        }
        return [question, reply]
    }
}
#endif
