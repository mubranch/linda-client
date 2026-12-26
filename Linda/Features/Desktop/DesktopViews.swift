//
//  DesktopViews.swift
//  Linda
//
//  A machine's screen in a reply (another Mac's, live), in its own window, and the steer bar shown while
//  the model uses the Mac Linda runs on.
//

#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - In the reply

/// Under a reply that used a device's screen: the live card, or one line in its place while the screen is in
/// its own window, folded after the reply ended, or not connected. Nothing for this Mac's own screen.
struct DesktopReplyCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let chat: ChatController
    let messageId: String
    let isLatest: Bool

    var body: some View {
        let center = app.desktop
        if center.showsLiveScreen(for: chat) {
            let session = center.session(for: chat)
            if let session, session.messageId == messageId, session.machineId == chat.machineId {
                if session.poppedOut {
                    row(icon: "macwindow", text: "\(name) · Showing in its own window", button: "Bring Back", id: "desktop.bringBack",
                        picture: session.stream.pictureSize) {
                        center.bringBack(session)
                    }
                } else if session.folded {
                    row(icon: "desktopcomputer", text: name, button: "Show Screen", id: "desktop.show",
                        picture: session.stream.pictureSize) {
                        center.show(chat: chat, messageId: messageId)
                    }
                } else {
                    DesktopLiveCard(session: session, name: name)
                }
            } else if isLatest {
                row(icon: "desktopcomputer", text: name, button: "Show Screen", id: "desktop.show",
                    picture: session?.stream.pictureSize ?? .zero) {
                    center.show(chat: chat, messageId: messageId)
                }
            }
        }
    }

    private var name: String { chat.machineId.map { app.desktop.deviceName($0, app: app) } ?? "" }

    /// One line as wide as the card it stands in for, so swapping the two doesn't move the reply.
    private func row(icon: String, text: String, button: String, id: String, picture: CGSize,
                     action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .light)).foregroundStyle(Palette.secondaryText)
            Text(text).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
            Spacer(minLength: 8)
            DesktopPillButton(title: button, id: id, action: action)
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(height: DesktopHeader.height)
        .frame(maxWidth: DesktopLayout.cardWidth(picture: picture), alignment: .leading)
        .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// The live card: who is using the screen and the controls in its header, the screen under it, and a line
/// about where the person's input goes while they are in control.
private struct DesktopLiveCard: View {
    @Environment(Look.self) private var look
    let session: DesktopSession
    let name: String

    var body: some View {
        let size = session.stream.pictureSize
        VStack(alignment: .leading, spacing: 0) {
            // The screen edge to edge; what was a header is one glass menu over its top right corner.
            DesktopScreenArea(session: session)
                .aspectRatio(DesktopLayout.aspect(size), contentMode: .fit)
                .overlay(alignment: .topTrailing) { DesktopCardMenu(session: session, name: name).padding(10) }
            if session.controlling {
                Divider().overlay(Palette.hairline)
                DesktopControlNote(session: session, name: name)
            }
        }
        .frame(maxWidth: DesktopLayout.cardWidth(picture: size), alignment: .leading)
        .background(Palette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(session.controlling ? Palette.primary : Palette.hairline, lineWidth: session.controlling ? 1.5 : 1)
        }
        .animation(.easeOut(duration: 0.15), value: session.controlling)
        .onAppear { session.viewerAppeared() }
        .onDisappear { session.viewerDisappeared() }
        .uiTestID("desktop.card")
    }
}

/// The screen, with what's wrong in its place while there is no picture.
private struct DesktopScreenArea: View {
    @Environment(Look.self) private var look
    let session: DesktopSession

    var body: some View {
        let stream = session.stream
        DesktopScreen(session: session)
            .uiTestID("desktop.screen")
            .overlay {
                switch stream.phase {
                case .failed(let message):
                    // Nothing to see: the reason and Try Again, as the app's other empty states.
                    VStack(spacing: 12) {
                        Image(systemName: "display.trianglebadge.exclamationmark")
                            .font(.system(size: 24, weight: .light)).foregroundStyle(Palette.secondaryText)
                        Text(message).font(look.labelFont).foregroundStyle(Palette.secondaryText)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        DesktopPillButton(title: "Try Again", id: "desktop.retry") { stream.retry() }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.canvas)
                case .idle, .connecting, .reconnecting:
                    if stream.frame == nil {
                        ProgressView().controlSize(.small).colorScheme(.dark)
                    } else if stream.phase == .reconnecting {
                        Color.black.opacity(0.45)
                    }
                case .live:
                    EmptyView()
                }
            }
    }
}

extension DesktopSession {
    /// A reply is being written in the screen's chat.
    var working: Bool { chat?.isStreaming == true }

    /// What the card's header and the window's subtitle say: who has the screen, and what the model is doing on it.
    var statusText: String {
        let screen: DesktopStatus.Screen
        switch stream.phase {
        case .failed: screen = .failed
        case .idle, .connecting: screen = .connecting
        case .reconnecting: screen = .reconnecting
        case .live: screen = .live
        }
        var action: String?
        if let chat, let id = chat.streamingMessageId, let message = chat.messages[id] {
            action = DesktopTool.currentAction(in: message.output)
        }
        return DesktopStatus.text(controlling: controlling, screen: screen, working: working, action: action)
    }

    /// What Take Over does, for its tooltip: it stops a running reply, it doesn't pause it.
    func takeOverTip(device: String) -> String {
        working ? "Stop Linda's reply and send your clicks and keys to \(device)" : "Send your clicks and keys to \(device)"
    }

    /// What Hand Back does, for its tooltip.
    var handBackTip: String {
        stoppedReply ? "Ask Linda to look at screen again and continue" : "Go back to watching only"
    }
}

/// The status dot's color: the accent while someone uses the screen, the system's red when it can't be shown.
private func desktopDot(_ session: DesktopSession, accent: Color) -> Color {
    if case .failed = session.stream.phase { return Color(nsColor: .systemRed) }
    if session.controlling || (session.stream.phase == .live && session.working) { return accent }
    return Palette.secondaryText.opacity(0.6)
}

/// The card's one control, a glass button over the screen's top right corner: the device and what is going on
/// as the menu's heading, then Take Over or Hand Back, the window and Stop.
private struct DesktopCardMenu: View {
    @Environment(AppModel.self) private var app
    let session: DesktopSession
    let name: String

    var body: some View {
        Menu {
            Section("\(name) · \(session.statusText)") {
                if session.controlling {
                    Button("Hand Back", systemImage: "arrow.uturn.backward") { session.handBack() }
                } else {
                    Button("Take Over", systemImage: "cursorarrow.click.2") { session.takeOver() }
                        .disabled(session.stream.phase != .live)
                }
                Button("Open in a Window", systemImage: "macwindow.on.rectangle") { app.desktop.popOut(session) }
            }
            if session.working, let chat = session.chat {
                Section {
                    Button("Stop", systemImage: "stop.fill") { Task { await chat.stop() } }
                        .keyboardShortcut(".", modifiers: .command)
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .modifier(GlassCircle())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Screen")
        .help("Show screen actions")
        .uiTestID("desktop.menu")
    }

    private struct GlassCircle: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular.interactive(), in: .circle)
            } else {
                content.background(.regularMaterial, in: Circle())
            }
        }
    }
}

/// The height of the one-line row that stands in for the card.
private enum DesktopHeader { static let height: CGFloat = 44 }

/// While the person is in control: where their input goes, what taking over did to the reply, and the keys
/// that hand control back.
private struct DesktopControlNote: View {
    @Environment(Look.self) private var look
    let session: DesktopSession
    let name: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(DesktopStatus.controlNote(device: name, stoppedReply: session.stoppedReply))
                .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .uiTestID("desktop.note")
            KeyHint("Hand back", DesktopStatus.handBackKeys).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// The card's outlined button: the app's own outlined pill (`PillButtonStyle`), at the card's size.
private struct DesktopPillButton: View {
    @Environment(Look.self) private var look
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(look.labelFont).lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 26)
        }
        .buttonStyle(PillButtonStyle(compact: true))
        .opacity(isEnabled ? 1 : 0.45)
        .uiTestID(id)
    }
}

/// The card's one filled pill (Hand Back): the accent, with the theme's readable color on it (dark on a bright
/// accent), as the app's other filled buttons.
private struct DesktopFilledPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration) }

    private struct Pill: View {
        @Environment(Look.self) private var look
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label.font(look.labelFont).lineLimit(1)
                .foregroundStyle(look.theme?.onAccent ?? .white)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(look.accent.opacity(configuration.isPressed ? 0.75 : hovering ? 0.88 : 1), in: Capsule())
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

// MARK: - In its own window

/// The screen in a window of its own: nothing but the picture. The window's title bar carries the rest: the
/// device as the title, the status as the subtitle, and Take Over or Hand Back and Stop as toolbar buttons.
private struct DesktopWindowView: View {
    @Environment(Look.self) private var look
    let session: DesktopSession
    let name: String
    let pictureChanged: (CGSize) -> Void

    var body: some View {
        DesktopScreenArea(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .navigationTitle(name)
            .navigationSubtitle(DesktopStatus.windowSubtitle(controlling: session.controlling, stoppedReply: session.stoppedReply,
                                                             status: session.statusText))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if session.working, let chat = session.chat {
                        Button { Task { await chat.stop() } } label: { Label("Stop", systemImage: "stop.fill") }
                            .help("Stop reply (⌘.)")
                    }
                    if session.controlling {
                        Button { session.handBack() } label: { Label("Hand Back", systemImage: "arrow.uturn.backward") }
                            .labelStyle(.titleAndIcon)
                            .prominentButton()
                            .help("\(session.handBackTip) (⌃⌘Esc)")
                    } else if session.stream.phase == .live {
                        Button { session.takeOver() } label: { Label("Take Over", systemImage: "cursorarrow.click.2") }
                            .labelStyle(.titleAndIcon)
                            .help(session.takeOverTip(device: name))
                    }
                }
            }
            .onChange(of: session.stream.pictureSize, initial: true) { _, size in pictureChanged(size) }
    }
}

/// The window a screen is popped out into: resized in the picture's shape, at the place and size it was left.
/// Closing it brings the screen back to the reply.
final class DesktopWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let session: DesktopSession
    private var onClose: (() -> Void)?

    init(session: DesktopSession, title: String, app: AppModel, onClose: @escaping () -> Void) {
        self.session = session
        self.onClose = onClose
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.title = title
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.delegate = self
        let hosting = NSHostingView(rootView: DesktopWindowView(session: session, name: title) { [weak self] in self?.fit($0) }
            .controlTint()
            .environment(app)
            .environment(app.look)
            .preferredColorScheme(app.colorScheme))
        // The title, subtitle and toolbar SwiftUI describes are the window's own; the window is sized here, in the picture's shape.
        hosting.sceneBridgingOptions = [.title, .toolbars]
        hosting.sizingOptions = []
        window.contentView = hosting
        // Where it was left the last time this machine's screen had a window.
        let name = "DesktopScreen " + session.machineId
        if !window.setFrameUsingName(name) { window.center() }
        window.setFrameAutosaveName(name)
        fit(session.stream.pictureSize)
        session.viewerAppeared()
        window.makeKeyAndOrderFront(nil)
        // Once more when the toolbar is in: it takes its height from the window.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fit(self.session.stream.pictureSize)
        }
    }

    func close() { window.close() }

    func holds(_ other: NSWindow) -> Bool { other === window }

    /// The window keeps the picture's shape: resizing is locked to it, and a picture of another shape (the
    /// machine's screen changed, or its size just arrived) changes the height under the same top edge.
    private func fit(_ picture: CGSize) {
        let aspect = DesktopLayout.aspect(picture)
        window.contentAspectRatio = NSSize(width: aspect, height: 1)
        window.contentMinSize = NSSize(width: DesktopLayout.windowMinWidth, height: (DesktopLayout.windowMinWidth / aspect).rounded())
        guard !window.styleMask.contains(.fullScreen) else { return }
        let content = window.contentRect(forFrameRect: window.frame)
        let chrome = window.frame.height - content.height
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = DesktopLayout.windowContent(picture: picture, width: content.width,
                                               fitting: CGSize(width: visible.width, height: visible.height - chrome))
        guard abs(size.width - content.width) >= 1 || abs(size.height - content.height) >= 1 else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        if visible != .zero {
            frame.origin.x = min(max(frame.origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
            frame.origin.y = max(frame.origin.y, visible.minY)
        }
        window.setFrame(frame, display: true)
    }

    func windowWillClose(_ notification: Notification) {
        session.viewerDisappeared()
        let callback = onClose
        onClose = nil
        callback?()
    }
}

// MARK: - The steer bar

/// What the steer bar shows, and what is typed into it.
@Observable
final class DesktopSteerState {
    var mode: DesktopSteer.Mode = .working
    /// The note being typed.
    var text = ""
    /// Something that went wrong with a note (the microphone, the transcription), shown for a moment.
    var problem: String?
    /// The microphone, as the chat bar's dictation records it.
    let recorder = AudioRecorder()
}

/// While the model uses the Mac Linda runs on: a small dark pill at the top of the screen, over every app and
/// on every Space, that says so, stops the reply, and takes a note for the model (steering), typed or spoken.
/// It never brings Linda forward, and takes the keyboard only while a note is typed, when the model is paused.
final class DesktopStopBar {
    private var panel: DesktopBarPanel?
    /// The chats whose replies are using this Mac now, oldest first; the bar speaks for the latest.
    private var chats: [ChatController] = [] {
        didSet {
            // The green line around the screen is up for exactly as long as a reply uses this Mac.
            border.set(!chats.isEmpty)
            // With the last reply (finished, failed or stopped) Cua Driver lets go too: its own cursor would stay
            // on the screen for minutes after the border otherwise.
            if chats.isEmpty, !oldValue.isEmpty { letGo() }
        }
    }
    let border = DesktopBorder()
    /// Tells Cua Driver that the task is over. It does nothing when Cua Driver wasn't used. Tests count it.
    var letGo: () -> Void = { Task { await CuaDriverLink.shared.rest() } }
    /// A reply is using this Mac.
    var inUse: Bool { !chats.isEmpty }
    private weak var shown: ChatController?
    private weak var app: AppModel?
    let state = DesktopSteerState()
    var isShown: Bool { panel?.isVisible == true }

    /// The note on its way: stopping the reply for the text field, transcribing, waiting to send.
    private var work: Task<Void, Never>?
    /// Opening the text field stopped a reply, so Esc asks the model to go on.
    private var stoppedReply = false
    /// The reply ended while a note was being taken: the bar goes once the note is settled, unless a reply runs again.
    private var endedMeanwhile = false
    /// The key is held (or the microphone button was clicked): the recording goes on.
    private var talking = false
    private var recordingSince: Date?

    // MARK: Hot keys

    /// The bar's keys work from any app while it shows. A hot key asks for no permission and doesn't bring Linda
    /// forward; they are the bar's only while it is up, so ⌘. is every app's own again once it is gone.
    enum HotKey: UInt32, CaseIterable {
        case stop = 2, steer = 3, talk = 4

        var key: Int {
            switch self {
            case .stop: kVK_ANSI_Period
            case .steer: kVK_ANSI_S
            case .talk: kVK_ANSI_T
            }
        }
        var modifiers: Int { self == .stop ? cmdKey : controlKey | optionKey }
        /// As a tooltip shows it. Steer and the key to talk are in QuickAsk's family (⌃⌥Space).
        var shortcut: String {
            switch self {
            case .stop: "⌘."
            case .steer: "⌃⌥S"
            case .talk: "⌃⌥T"
            }
        }
    }
    private var hotKeys: [EventHotKeyRef] = []
    /// Called by the app's hot key handler (installed by QuickAsk) with the key's id and whether it went down.
    static var hotKey: ((UInt32, Bool) -> Void)?
    var hasShortcut: Bool { !hotKeys.isEmpty }

    private func setHotKeys(_ on: Bool) {
        if on, hotKeys.isEmpty {
            for key in HotKey.allCases {
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: OSType(0x434C4441), id: key.rawValue)  // "CLDA", as QuickAsk's
                if RegisterEventHotKey(UInt32(key.key), UInt32(key.modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr,
                   let ref { hotKeys.append(ref) }
            }
            Self.hotKey = { [weak self] id, down in
                guard let self, let key = HotKey(rawValue: id) else { return }
                switch key {
                case .stop: if down { self.stop() }
                case .steer: if down { self.beginTyping() }
                case .talk: down ? self.beginListening() : self.endListening()
                }
            }
        } else if !on {
            hotKeys.forEach { UnregisterEventHotKey($0) }
            hotKeys = []
            Self.hotKey = nil
        }
    }

    // MARK: Showing

    func show(for chat: ChatController, messageId: String, app: AppModel) {
        self.app = app
        if chat === shown { endedMeanwhile = false }
        guard !chats.contains(where: { $0 === chat }) else { return }
        chats.append(chat)
        present()
    }

    /// Hides the bar: for one chat, when no other chat's reply is still using this Mac (the bar is then theirs).
    /// While a note is being taken for that chat the bar stays, so it doesn't go and come back around the note.
    func hide(for chat: ChatController? = nil) {
        if let chat {
            guard chats.contains(where: { $0 === chat }) else { return }
            if chat === shown, DesktopSteer.holdsBar(state.mode) { endedMeanwhile = true; return }
            chats.removeAll { $0 === chat }
        } else {
            // Signed out: nothing is kept.
            reset()
            chats = []
        }
        present()
    }

    /// Shows the bar for the latest chat using this Mac, or takes it away when there is none.
    private func present() {
        // A note being taken keeps the bar on its chat.
        if panel != nil, DesktopSteer.holdsBar(state.mode) { return }
        guard let chat = chats.last, let app else {
            panel?.orderOut(nil)
            panel?.close()
            panel = nil
            shown = nil
            setHotKeys(false)
            return
        }
        if panel != nil, shown === chat { return }
        panel?.orderOut(nil)
        panel?.close()
        shown = chat
        endedMeanwhile = false
        setHotKeys(true)
        // Wider than the pill, and clear around it: clicks beside the pill go to what is under it.
        let size = NSSize(width: 820, height: 64)
        let panel = DesktopBarPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Kept out of pictures of the screen where macOS still honors it, so the model doesn't see (or click) the bar.
        panel.sharingType = Self.sharing
        panel.contentView = FirstClickHostingView(rootView: AnyView(
            DesktopSteerBarView(chat: chat, state: state, bar: self)
                .frame(width: size.width, height: size.height)
                .environment(app.look)))
        // The screen with the menu bar, just under it.
        if let screen = NSScreen.screens.first {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    static var sharing: NSWindow.SharingType = .none
    #if DEBUG
    /// Tests: whether pictures of the screen may show the bar (a snapshot of it needs that).
    func setSharing(_ type: NSWindow.SharingType) {
        Self.sharing = type
        panel?.sharingType = type
        border.setSharing(type)
    }
    #endif

    // MARK: Stop

    /// Stop, from its button or ⌘.: the reply ends, and so does a note being taken. A reply already stopped
    /// for the text field stays stopped.
    func stop() {
        let chat = shown
        reset()
        if let chat, chat.isStreaming {
            Task { await chat.stop() }
        } else {
            settle()
        }
    }

    /// Back to the working bar, with nothing on its way.
    private func reset() {
        work?.cancel()
        work = nil
        talking = false
        stoppedReply = false
        discardRecording()
        releaseKeyboard()
        state.mode = .working
        state.text = ""
    }

    /// A note is done with (sent, cancelled or failed): the bar is the working one again, and goes away if its
    /// reply ended meanwhile and no other runs.
    private func settle() {
        work = nil
        state.mode = .working
        state.text = ""
        guard endedMeanwhile else { present(); return }
        endedMeanwhile = false
        if let chat = shown, !chat.isStreaming { chats.removeAll { $0 === chat } }
        present()
    }

    private func fail(_ message: String) {
        state.problem = message
        settle()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.state.problem == message { self?.state.problem = nil }
        }
    }

    // MARK: A typed note

    /// Steer: the model is held still first (there is one keyboard on this Mac, and what the model types would
    /// land in the field), then the field opens with the keyboard.
    func beginTyping() {
        guard state.mode == .working, let chat = shown else {
            if state.mode == .typing { takeKeyboard() }
            return
        }
        state.problem = nil
        state.mode = .pausing
        work = Task { [weak self] in
            let stopped = await chat.stopBetweenDesktopActions()
            guard let self, !Task.isCancelled, self.state.mode == .pausing else { return }
            self.stoppedReply = stopped
            self.state.text = ""
            self.state.mode = .typing
            self.takeKeyboard()
        }
    }

    /// Send: the note goes out as the next message and the model goes on with it.
    func sendTyped() {
        guard state.mode == .typing, let note = DesktopSteer.note(state.text), let chat = shown else { return }
        stoppedReply = false
        releaseKeyboard()
        state.mode = .sending(note)
        work = Task { [weak self] in
            await chat.steer(note)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// Esc: no note after all. A reply stopped for the field goes on where it was (Continue Response: the same
    /// reply is written further, and nothing is said in the person's name).
    func cancelTyping() {
        guard state.mode == .typing || state.mode == .pausing else { return }
        work?.cancel()
        let resume = DesktopSteer.resumesOnCancel(stoppedReply: stoppedReply)
        stoppedReply = false
        releaseKeyboard()
        guard resume, let chat = shown, let reply = chat.path.last, chat.offersContinue(reply, isLatest: true) else {
            settle()
            return
        }
        state.mode = .resuming
        work = Task { [weak self] in
            await chat.continueReply(reply, codeInterpreter: chat.composer.codeInterpreter)
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// The note waiting to go out is taken back, before the reply was stopped for it.
    func cancelSending() {
        guard case .sending = state.mode, let chat = shown, chat.isStreaming else { return }
        work?.cancel()
        settle()
    }

    private func takeKeyboard() {
        guard let panel else { return }
        panel.takesKeyboard = true
        panel.makeKey()
    }

    /// The keyboard goes back to the app in front. A panel gives the key window up when it leaves the screen,
    /// so it is taken off and put back in one step.
    private func releaseKeyboard() {
        guard let panel, panel.takesKeyboard else { return }
        panel.takesKeyboard = false
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    // MARK: A spoken note

    /// The key went down (or the microphone was clicked): record, while the model keeps working.
    func beginListening() {
        guard state.mode == .working, shown != nil else { return }
        state.problem = nil
        state.mode = .listening
        talking = true
        recordingSince = nil
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.state.recorder.start()
            } catch {
                guard !Task.isCancelled else { return }
                self.talking = false
                self.fail(error.localizedDescription)
                return
            }
            guard !Task.isCancelled, self.state.mode == .listening else { self.discardRecording(); return }
            self.recordingSince = Date()
            // Let go while the microphone was starting (or macOS was asking for it): nothing was said.
            if !self.talking { self.endListening() }
        }
    }

    /// The key came up (or the microphone was clicked again): what was said is turned into text by the server,
    /// as dictation in the chat bar, and sent as the note.
    func endListening() {
        talking = false
        guard state.mode == .listening, let since = recordingSince, let chat = shown else { return }
        recordingSince = nil
        guard let url = state.recorder.stop() else { settle(); return }
        guard Date().timeIntervalSince(since) >= DesktopSteer.shortestRecording, let app, let api = app.api else {
            try? FileManager.default.removeItem(at: url)
            settle()
            return
        }
        state.mode = .transcribing
        let language = app.userSettings.speechLanguage.isEmpty ? nil : app.userSettings.speechLanguage
        work = Task { [weak self] in
            let heard: Result<String, Error>
            do { heard = .success(try await api.transcribe(url, language: language)) } catch { heard = .failure(error) }
            try? FileManager.default.removeItem(at: url)
            guard let self, !Task.isCancelled else { return }
            switch heard {
            case .failure(let error): self.fail(error.localizedDescription)
            case .success(let text):
                guard let note = DesktopSteer.note(text) else { self.fail("Linda didn't hear anything."); return }
                self.state.mode = .sending(note)
                await chat.steer(note)
                guard !Task.isCancelled else { return }
                self.settle()
            }
        }
    }

    func toggleListening() {
        if state.mode == .listening { endListening() } else { beginListening() }
    }

    private func discardRecording() {
        recordingSince = nil
        if let url = state.recorder.stop() { try? FileManager.default.removeItem(at: url) }
    }

    #if DEBUG
    /// Tests: the bar as it looks in a mode, with nothing behind it.
    func showForTesting(_ mode: DesktopSteer.Mode, text: String) {
        state.mode = mode
        state.text = text
        if mode == .typing { takeKeyboard() } else { releaseKeyboard() }
    }
    var isKeyForTesting: Bool { panel?.isKeyWindow == true }
    #endif
}

/// The bar's panel: it can have the keyboard only while a note is typed.
private final class DesktopBarPanel: NSPanel {
    var takesKeyboard = false
    override var canBecomeKey: Bool { takesKeyboard }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click while Linda isn't the app in front, so Stop works at once.
private final class FirstClickHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Tells when the pointer is over a control of the bar, also while another app is in front (SwiftUI's own
/// hover is the key window's), and shows its tooltip then.
private struct DesktopBarHover: NSViewRepresentable {
    let tip: String
    let shortcut: String?
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) {
        view.tip = tip
        view.shortcut = shortcut
        view.changed = { hovering = $0 }
    }
    static func dismantleNSView(_ view: Tracker, coordinator: ()) { TipWindow.shared.hide(for: view) }

    final class Tracker: NSView {
        var tip = ""
        var shortcut: String?
        var changed: ((Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) {
            changed?(true)
            TipWindow.shared.schedule(tip, shortcut: shortcut, below: self, always: true)
        }
        override func mouseExited(with event: NSEvent) {
            changed?(false)
            TipWindow.shared.hide(for: self)
        }
    }
}

/// A control of the bar, on its dark pill: the white filled pill (Stop, Send) or a quiet one that lights up
/// under the pointer (Steer, the microphone, Cancel).
private struct DesktopBarButton<Label: View>: View {
    var filled = false
    var round = false
    let tip: String
    var shortcut: String?
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            label()
                .textRole(.title)
                .foregroundStyle(filled ? .black : .white)
                .padding(.horizontal, round ? 0 : filled ? 14 : 12)
                .frame(width: round ? 26 : nil, height: 26)
                .background(filled ? Color.white.opacity(hovering ? 0.88 : 1) : Color.white.opacity(hovering ? 0.22 : 0.12),
                            in: Capsule())
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .background(DesktopBarHover(tip: tip, shortcut: shortcut, hovering: $hovering))
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

private struct DesktopSteerBarView: View {
    @Environment(Look.self) private var look
    let chat: ChatController
    let state: DesktopSteerState
    let bar: DesktopStopBar
    @FocusState private var focused: Bool

    /// What the model is doing on the screen now, from the reply being written.
    private var action: String? {
        guard let id = chat.streamingMessageId, let message = chat.messages[id] else { return nil }
        return DesktopTool.currentAction(in: message.output)
    }

    private typealias Key = DesktopStopBar.HotKey

    var body: some View {
        HStack(spacing: 10) {
            dot
            Text(DesktopSteer.title(state.mode))
                .textRole(.title).foregroundStyle(.white)
                .fixedSize()
            content
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
        .background(Color(white: 0.1).opacity(0.96), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 6)
        .animation(.easeOut(duration: 0.15), value: state.mode)
    }

    @ViewBuilder private var dot: some View {
        switch state.mode {
        case .listening:
            Circle().fill(Color(nsColor: .systemRed)).frame(width: 8, height: 8)
                .scaleEffect(1 + state.recorder.level * 0.6)
                .animation(.easeOut(duration: 0.12), value: state.recorder.level)
        case .typing, .pausing, .resuming:
            Image(systemName: "pause.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6))
                .frame(width: 8, height: 8)
        case .working, .transcribing, .sending:
            Circle().fill(Palette.primary).frame(width: 8, height: 8)
        }
    }

    @ViewBuilder private var content: some View {
        switch state.mode {
        case .working:
            if let detail = state.problem ?? action { secondary(detail) }
            DesktopBarButton(tip: "Tell Linda something while it works", shortcut: Key.steer.shortcut, action: bar.beginTyping) {
                Text("Steer")
            }
            .accessibilityLabel("Steer")
            DesktopBarButton(round: true, tip: "Hold to talk", shortcut: Key.talk.shortcut, action: bar.toggleListening) {
                Image(systemName: "microphone").font(.system(size: 13, weight: .medium))
            }
            .accessibilityLabel("Talk to Linda")
            stopButton
        case .pausing:
            secondary("After this action")
            stopButton
        case .resuming:
            stopButton
        case .typing:
            TextField("", text: Bindable(state).text, prompt: Text("Tell Linda what to do differently").foregroundStyle(.white.opacity(0.4)))
                .textFieldStyle(.plain)
                .textRole(.small)
                .foregroundStyle(.white)
                .tint(Look.neutralTint)
                .frame(width: 380, alignment: .leading)
                .focused($focused)
                .onSubmit(bar.sendTyped)
                .onExitCommand(perform: bar.cancelTyping)
                .onAppear { focused = true }
                .accessibilityLabel("Note for Linda")
            DesktopBarButton(tip: chat.isStreaming ? "Discard note" : "Discard note and let Linda continue", shortcut: "esc", action: bar.cancelTyping) {
                Text("Cancel")
            }
            DesktopBarButton(filled: true, tip: "Send note for Linda to continue with", action: bar.sendTyped) {
                HStack(spacing: 6) {
                    Text("Send")
                    Text("↩").foregroundStyle(.black.opacity(0.5))
                }
            }
            .disabled(DesktopSteer.note(state.text) == nil)
            .accessibilityLabel("Send")
        case .listening:
            secondary("Release \(Key.talk.shortcut) to send")
            DesktopBarButton(round: true, tip: "Send what you said", action: bar.endListening) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
            }
            .accessibilityLabel("Send what you said")
            stopButton
        case .transcribing:
            ProgressView().controlSize(.small).colorScheme(.dark)
            stopButton
        case .sending(let note):
            secondary("“\(DesktopTool.shortened(note, limit: 48))”")
            if chat.isStreaming {
                DesktopBarButton(round: true, tip: "Don't send", action: bar.cancelSending) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .accessibilityLabel("Don't send")
            }
            stopButton
        }
    }

    private func secondary(_ text: String) -> some View {
        Text(text)
            .textRole(.small).foregroundStyle(.white.opacity(0.6))
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: 260, alignment: .leading)
            .fixedSize()
    }

    private var stopButton: some View {
        DesktopBarButton(filled: true, tip: "Stop Linda's reply", action: bar.stop) {
            HStack(spacing: 6) {
                Text("Stop")
                if bar.hasShortcut { Text(Key.stop.shortcut).foregroundStyle(.black.opacity(0.5)) }
            }
        }
        .accessibilityLabel("Stop")
    }
}
#endif
