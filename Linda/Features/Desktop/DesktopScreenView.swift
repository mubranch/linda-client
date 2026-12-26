//
//  DesktopScreenView.swift
//  Linda
//
//  The machine's screen as a view: the picture, and (while the person has taken over) their mouse and keys.
//

#if os(macOS)
import AppKit
import SwiftUI

/// The live picture of a session's screen. View only until the person takes over.
struct DesktopScreen: View {
    let session: DesktopSession

    var body: some View {
        let stream = session.stream
        DesktopScreenRepresentable(image: stream.frame, size: stream.pictureSize,
                                   controlling: session.controlling && stream.phase == .live,
                                   send: { [weak session] in session?.stream.send($0) },
                                   handBack: { [weak session] in session?.handBack() },
                                   stopReply: { [weak session] in
                                       guard let chat = session?.chat, chat.isStreaming else { return false }
                                       Task { await chat.stop() }
                                       return true
                                   },
                                   replyRunning: { [weak session] in session?.chat?.isStreaming == true })
            .accessibilityLabel("Screen")
    }
}

private struct DesktopScreenRepresentable: NSViewRepresentable {
    let image: CGImage?
    let size: CGSize
    let controlling: Bool
    let send: (DesktopInput) -> Void
    let handBack: () -> Void
    let stopReply: () -> Bool
    let replyRunning: () -> Bool

    func makeNSView(context: Context) -> DesktopScreenNSView { DesktopScreenNSView() }

    func updateNSView(_ view: DesktopScreenNSView, context: Context) {
        view.send = send
        view.handBack = handBack
        view.stopReply = stopReply
        view.replyRunning = replyRunning
        view.show(image, size: size)
        view.isControlling = controlling
    }

    static func dismantleNSView(_ view: DesktopScreenNSView, coordinator: ()) {
        view.isControlling = false
    }
}

final class DesktopScreenNSView: NSView {
    var send: (DesktopInput) -> Void = { _ in }
    /// ⌃⌘Esc while in control: back to view only.
    var handBack: () -> Void = {}
    /// ⌘. while in control: stops the chat's reply; false when none runs.
    var stopReply: () -> Bool = { false }
    var replyRunning: () -> Bool = { false }
    var isControlling = false {
        didSet {
            guard isControlling != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            if isControlling {
                window?.makeFirstResponder(self)
            } else {
                letGo()
                if window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
        }
    }

    private var pictureSize: CGSize = .zero
    private var buttons = 0
    private var pendingMove: DesktopInput?
    private var moveScheduled = false
    private var tracking: NSTrackingArea?
    private var observers: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.minificationFilter = .trilinear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ image: CGImage?, size: CGSize) {
        pictureSize = size
        // No implicit fade between pictures.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        CATransaction.commit()
    }

    // MARK: Where the picture is

    /// The picture's place in the view (it keeps its shape, with bars beside it when the view's differs).
    private var pictureRect: CGRect {
        guard pictureSize.width > 0, pictureSize.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / pictureSize.width, bounds.height / pictureSize.height)
        let size = CGSize(width: pictureSize.width * scale, height: pictureSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Where the event is on the machine's screen; nothing outside the picture, unless a button is held (a drag).
    private func point(_ event: NSEvent) -> (x: Int, y: Int)? {
        let location = convert(event.locationInWindow, from: nil)
        let rect = pictureRect
        // AppKit counts from the bottom, the picture from the top.
        let inPicture = CGPoint(x: location.x - rect.minX, y: rect.maxY - location.y)
        return DesktopInput.point(inPicture, in: rect.size, picture: pictureSize, clamped: buttons != 0)
    }

    // MARK: Focus

    override var acceptsFirstResponder: Bool { isControlling }
    private var hasFocus: Bool { isControlling && window?.firstResponder === self }

    override func resignFirstResponder() -> Bool {
        letGo()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let window else { return }
        // Keys and buttons held when the window stops being the one typed in are let go on the machine.
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        })
        if isControlling { window.makeFirstResponder(self) }
    }

    /// Lets go of everything held down on the machine.
    private func letGo() {
        pendingMove = nil
        buttons = 0
        send(.release)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    /// This Mac's pointer stays on screen while in control, as in Screen Sharing: it follows the hand at once,
    /// where the machine's own (drawn in the picture) arrives with the picture and is gone while the stream waits.
    override func resetCursorRects() {
        if isControlling { addCursorRect(bounds, cursor: .arrow) }
    }

    private func pointer(_ event: NSEvent, move: Bool = false) {
        guard isControlling, let point = point(event) else { return }
        let message = DesktopInput.mouse(x: point.x, y: point.y, buttons: buttons)
        guard move else {
            // A press or release goes after the move before it, so a drag keeps its path.
            if let pending = pendingMove { pendingMove = nil; send(pending) }
            return send(message)
        }
        // Moves go out at most once a frame; the latest place wins.
        pendingMove = message
        guard !moveScheduled else { return }
        moveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
            guard let self else { return }
            self.moveScheduled = false
            if let pending = self.pendingMove { self.pendingMove = nil; self.send(pending) }
        }
    }

    private func press(_ event: NSEvent, button: Int, down: Bool) {
        guard isControlling else { return }
        if down {
            window?.makeFirstResponder(self)
            // A press on the bars beside the picture is not one on the machine.
            guard let place = point(event) else { return }
            buttons |= button
            if let pending = pendingMove { pendingMove = nil; send(pending) }
            send(.mouse(x: place.x, y: place.y, buttons: buttons))
        } else {
            // Only a button that went down on the picture comes up, wherever the pointer is by then.
            guard buttons & button != 0, let place = point(event) else { return }
            buttons &= ~button
            if let pending = pendingMove { pendingMove = nil; send(pending) }
            send(.mouse(x: place.x, y: place.y, buttons: buttons))
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isControlling { press(event, button: 1, down: true) } else { super.mouseDown(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        if isControlling { press(event, button: 1, down: false) } else { super.mouseUp(with: event) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if isControlling { press(event, button: 2, down: true) } else { super.rightMouseDown(with: event) }
    }
    override func rightMouseUp(with event: NSEvent) {
        if isControlling { press(event, button: 2, down: false) } else { super.rightMouseUp(with: event) }
    }
    override func otherMouseDown(with event: NSEvent) {
        if isControlling, event.buttonNumber == 2 { press(event, button: 4, down: true) } else { super.otherMouseDown(with: event) }
    }
    override func otherMouseUp(with event: NSEvent) {
        if isControlling, event.buttonNumber == 2 { press(event, button: 4, down: false) } else { super.otherMouseUp(with: event) }
    }
    override func mouseMoved(with event: NSEvent) { pointer(event, move: true) }
    override func mouseDragged(with event: NSEvent) { pointer(event, move: true) }
    override func rightMouseDragged(with event: NSEvent) { pointer(event, move: true) }
    override func otherMouseDragged(with event: NSEvent) { pointer(event, move: true) }

    override func scrollWheel(with event: NSEvent) {
        // View only: the chat scrolls as it would over any picture.
        guard isControlling, let point = point(event) else { return super.scrollWheel(with: event) }
        let rect = pictureRect
        // A wheel reports lines, a trackpad points; the machine takes picture pixels, down and right positive.
        let unit = (event.hasPreciseScrollingDeltas ? 1 : 16) * (rect.width > 0 ? pictureSize.width / rect.width : 1)
        let x = -event.scrollingDeltaX * unit, y = -event.scrollingDeltaY * unit
        guard x != 0 || y != 0 else { return }
        pendingMove = nil
        send(.mouse(x: point.x, y: point.y, buttons: buttons, scrollX: x, scrollY: y))
    }

    // MARK: Keys

    /// Shortcuts (⌘W, ⌘Q, ⌘C) go to the machine, not to Linda's menus, while the person types on its screen;
    /// the ones that stay here are `DesktopInput.localShortcut`'s.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard hasFocus, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard hasFocus else { return super.keyDown(with: event) }
        let flags = event.modifierFlags
        let command = flags.contains(.command)
        switch DesktopInput.localShortcut(keyCode: event.keyCode, command: command, control: flags.contains(.control),
                                          option: flags.contains(.option), shift: flags.contains(.shift),
                                          replyRunning: replyRunning()) {
        case .handBack:
            // Handing back lets go of the Control and Command already sent to the machine. The view stops forwarding at
            // once, not when SwiftUI next updates it: the Esc key's own release would still go to the machine.
            handBack()
            isControlling = false
            return
        case .stopReply:
            _ = stopReply()
            return
        case nil:
            break
        }
        // Paste brings this Mac's text along: the machine has its own clipboard.
        if command, event.charactersIgnoringModifiers?.lowercased() == "v" {
            if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty { send(.paste(text)) }
            return
        }
        guard let code = DesktopInput.keyCode(event.keyCode) else { return }
        send(.key(code: code, down: true))
        // macOS never reports the release of a key pressed while Command is held.
        if command { send(.key(code: code, down: false)) }
    }

    override func keyUp(with event: NSEvent) {
        guard hasFocus else { return super.keyUp(with: event) }
        if let code = DesktopInput.keyCode(event.keyCode) { send(.key(code: code, down: false)) }
    }

    override func flagsChanged(with event: NSEvent) {
        guard hasFocus else { return super.flagsChanged(with: event) }
        let flags = event.modifierFlags
        let down: Bool
        switch event.keyCode {
        case 54, 55: down = flags.contains(.command)
        case 56, 60: down = flags.contains(.shift)
        case 58, 61: down = flags.contains(.option)
        case 59, 62: down = flags.contains(.control)
        default: return
        }
        if let code = DesktopInput.keyCode(event.keyCode) { send(.key(code: code, down: down)) }
    }
}
#endif
