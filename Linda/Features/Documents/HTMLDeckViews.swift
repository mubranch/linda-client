import SwiftUI
import WebKit

// HTML decks in the panel, the Library and full screen. Slides show as pictures WebKit draws (HTMLDeckRenderer,
// cached by each slide's content), so a long deck scrolls like images; a click on a slide's text opens that
// slide in a live, script-less web view where the text is typed into in place (contenteditable), each change
// written back to the deck's text at the place it came from.

// MARK: - A slide's picture

/// One slide, drawn by WebKit, at the width it's given; the last picture stays while a newer one draws.
struct HTMLDeckSlideImage: View {
    let page: HTMLDeckPage
    let slide: Int
    @State private var image: CGImage?
    @State private var shownKey: String?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let pixels = Self.bucket(geo.size.width * displayScale)
            let key = page.slideKeys[safe: slide] ?? ""
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                } else {
                    Rectangle().fill(Palette.text.opacity(0.04))
                }
            }
            .task(id: "\(key)@\(pixels)") {
                if let cached = HTMLDeckRenderer.shared.cachedImage(key: key, pixelWidth: pixels) {
                    image = cached
                    return
                }
                if let drawn = await HTMLDeckRenderer.shared.image(page, slide: slide, pixelWidth: pixels), !Task.isCancelled {
                    image = drawn
                    shownKey = key
                }
            }
        }
        .aspectRatio(HTMLDeck.width / HTMLDeck.height, contentMode: .fit)
    }

    /// A few fixed widths, so the cache serves every size close to one.
    static func bucket(_ width: CGFloat) -> Int {
        for size in [480, 960, 1440, 1920, 2560] where CGFloat(size) >= width { return size }
        return 2560
    }
}

/// The page a deck draws with, in the app's light or dark look.
@MainActor
enum HTMLDeckPages {
    static func page(_ deck: HTMLDeck, dark: Bool, show: Int? = nil, editable: Bool = false) -> HTMLDeckPage {
        HTMLDeckPage.make(deck, theme: HTMLDeckTheme.resolve(deck, dark: dark, library: SlideThemeStore.shared.library),
                          show: show, editable: editable)
    }
}

// MARK: - Reading

/// A deck read-only (the model writing it, an older version): every slide as a card; a click presents from it.
struct HTMLDeckReader: View {
    @Environment(Look.self) private var look
    @Environment(\.colorScheme) private var scheme
    let source: String
    var streaming = false
    @State private var presenting = false
    @State private var start = 0

    var body: some View {
        let deck = HTMLDeckParser.parse(source)
        let page = HTMLDeckPages.page(deck, dark: scheme == .dark)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(deck.slides) { slide in
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            start = slide.id
                            presenting = true
                        } label: {
                            HTMLDeckSlideImage(page: page, slide: slide.id)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
                                .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(slide.title.map { "Slide \(slide.id + 1), \($0)" } ?? "Slide \(slide.id + 1)")
                        .uiTestID("slide.\(slide.id).card")
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(slide.id + 1)").font(look.captionFont.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                            if !slide.notes.isEmpty {
                                Text(slide.notes).font(look.captionFont).foregroundStyle(Palette.secondaryText).textSelection(.enabled)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
                if streaming && deck.slides.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(20)
        }
        .background(Palette.canvas)
        .htmlDeckPresentation(isPresented: $presenting, source: source, start: start)
    }
}

/// The Library's preview of a deck: its first slide.
struct HTMLDeckThumbnail: View {
    @Environment(\.colorScheme) private var scheme
    let source: String

    var body: some View {
        let deck = HTMLDeckParser.parse(source)
        if deck.slides.isEmpty {
            Palette.canvas
        } else {
            HTMLDeckSlideImage(page: HTMLDeckPages.page(deck, dark: scheme == .dark), slide: 0)
        }
    }
}

// MARK: - Editing

/// The latest version in the panel, always editable: a click on a slide's text types into it where it is;
/// notes under each slide; each slide's menu adds, copies, moves, deletes or presents from it.
struct HTMLDeckEditor: View {
    let session: HTMLDeckEditSession
    var onPresent: ((Int) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let deck = session.deck
        let page = HTMLDeckPages.page(deck, dark: scheme == .dark)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if deck.slides.isEmpty {
                    Button { session.addSlide(after: -1) } label: { Label("Add Slide", systemImage: "plus") }
                        .buttonStyle(SoftFieldButtonStyle())
                        .uiTestID("slides.add")
                }
                ForEach(deck.slides) { slide in
                    HTMLDeckEditCard(session: session, page: page, slide: slide, total: deck.slides.count, dark: scheme == .dark,
                                     onPresent: onPresent)
                        .id(slide.id)
                }
            }
            .padding(20)
        }
        .background(Palette.canvas)
    }
}

private struct HTMLDeckEditCard: View {
    @Environment(Look.self) private var look
    let session: HTMLDeckEditSession
    let page: HTMLDeckPage
    let slide: HTMLSlide
    let total: Int
    let dark: Bool
    var onPresent: ((Int) -> Void)?
    @State private var hovering = false

    var body: some View {
        let active = session.activeSlide == slide.id
        let showsTools = hovering || active
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack {
                    HTMLDeckSlideImage(page: page, slide: slide.id)
                    if active, let point = session.activePoint {
                        HTMLDeckLiveSlide(session: session, slide: slide.id, point: point, dark: dark, width: geo.size.width)
                            .frame(width: geo.size.width, height: geo.size.height)
                    } else {
                        // A click opens the slide's text under it.
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { location in
                                let scale = HTMLDeck.width / max(geo.size.width, 1)
                                session.begin(slide: slide.id, at: CGPoint(x: location.x * scale, y: location.y * scale))
                            }
                            .uiTestID("slide.\(slide.id).canvas")
                    }
                }
            }
            .aspectRatio(HTMLDeck.width / HTMLDeck.height, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(active ? Color.accentColor.opacity(0.6) : Palette.hairline, lineWidth: active ? 1.5 : 1))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
            .contextMenu { HTMLDeckCommands(session: session, index: slide.id, count: total, onPresent: onPresent) }
            .accessibilityLabel(slide.title.map { "Slide \(slide.id + 1), \($0)" } ?? "Slide \(slide.id + 1)")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(slide.id + 1)").font(look.captionFont.monospacedDigit()).foregroundStyle(Palette.secondaryText)
                HTMLDeckNotesField(session: session, slide: slide, visible: showsTools)
                    .padding(.trailing, 30)
            }
            .padding(.horizontal, 4)
            .overlay(alignment: .topTrailing) {
                Menu { HTMLDeckCommands(session: session, index: slide.id, count: total, onPresent: onPresent) } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .menuStyle(.button)
                .buttonStyle(IconButtonStyle())
                .fixedSize()
                .offset(y: -6)
                .opacity(showsTools ? 1 : 0)
                .allowsHitTesting(showsTools)
                .accessibilityLabel("Slide \(slide.id + 1) commands")
                .uiTestID("slide.\(slide.id).menu")
            }
        }
        .onHover { hovering = $0 }
    }
}

/// Add after, duplicate, move up and down, present from here, delete.
private struct HTMLDeckCommands: View {
    let session: HTMLDeckEditSession
    let index: Int
    let count: Int
    var onPresent: ((Int) -> Void)?

    var body: some View {
        Button { session.addSlide(after: index) } label: { Label("Add Slide After", systemImage: "plus.rectangle") }
        Button { session.duplicateSlide(index) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Divider()
        Button { session.moveSlide(index, by: -1) } label: { Label("Move Up", systemImage: "arrow.up") }
            .disabled(index == 0)
        Button { session.moveSlide(index, by: 1) } label: { Label("Move Down", systemImage: "arrow.down") }
            .disabled(index >= count - 1)
        Divider()
        if let onPresent {
            Button { onPresent(index) } label: { Label("Present From Here", systemImage: "play.rectangle") }
            Divider()
        }
        Button(role: .destructive) { session.deleteSlide(index) } label: { Label("Delete Slide", systemImage: "trash") }
            .disabled(count <= 1)
    }
}

/// A slide's speaker notes, editable; kept when the field loses focus or on Return with ⌘.
private struct HTMLDeckNotesField: View {
    @Environment(Look.self) private var look
    let session: HTMLDeckEditSession
    let slide: HTMLSlide
    let visible: Bool
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let shown = focused || visible || !slide.notes.isEmpty
        TextField("Speaker notes", text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(look.captionFont)
            .foregroundStyle(Palette.secondaryText)
            .lineLimit(1...8)
            .focused($focused)
            .padding(.horizontal, focused ? 6 : 0)
            .padding(.vertical, focused ? 4 : 0)
            .background(Palette.text.opacity(focused ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .onAppear { text = slide.notes }
            .onChange(of: slide.notes) { _, notes in if !focused { text = notes } }
            .onChange(of: focused) { _, isFocused in
                session.fieldOpen = isFocused
                if !isFocused { session.setNotes(text, slide: slide.id) }
            }
            .onSubmit { session.setNotes(text, slide: slide.id) }
            .uiTestID("slide.\(slide.id).notes")
    }
}

// MARK: - Typing on a slide

/// Linda's editing script, run in its own world (the page's scripts never run): makes the text element under
/// the click editable as plain text, puts the caret where the click was, and reports the element's text nodes
/// on every change and when it closes (Return, Esc puts it back, or a click elsewhere).
enum HTMLDeckEditScript {
    static let tools = """
    [data-lid] { cursor: text; }
    [data-lid]:hover { outline: 1.5px dashed color-mix(in srgb, var(--accent) 70%, transparent); outline-offset: 4px; border-radius: 2px; }
    [data-lid][contenteditable] { outline: 2px solid var(--accent); outline-offset: 4px; border-radius: 2px; cursor: text; }
    """

    static let begin = """
    document.getElementById('linda-tools').textContent = tools;
    const target = document.elementFromPoint(x, y);
    const unit = target && target.closest('[data-lid]');
    if (!unit) { webkit.messageHandlers.lindaEdit.postMessage({ lid: '', texts: [], done: true }); return null; }
    function texts() {
      const walker = document.createTreeWalker(unit, NodeFilter.SHOW_TEXT);
      const out = [];
      while (walker.nextNode()) out.push(walker.currentNode.data);
      return out;
    }
    const original = texts();
    const post = (done) => webkit.messageHandlers.lindaEdit.postMessage({ lid: unit.dataset.lid, texts: texts(), done });
    unit.setAttribute('contenteditable', 'plaintext-only');
    unit.focus();
    const range = document.caretRangeFromPoint(x, y);
    if (range && unit.contains(range.startContainer)) {
      const selection = getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
    }
    unit.addEventListener('input', () => post(false));
    unit.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') {
        const walker = document.createTreeWalker(unit, NodeFilter.SHOW_TEXT);
        let i = 0;
        while (walker.nextNode()) { if (i < original.length) walker.currentNode.data = original[i]; i++; }
        e.preventDefault();
        unit.blur();
      } else if (e.key === 'Enter' && !e.shiftKey) {
        e.preventDefault();
        unit.blur();
      }
    });
    unit.addEventListener('blur', () => { unit.removeAttribute('contenteditable'); post(true); }, { once: true });
    return unit.dataset.lid;
    """
}

/// The slide being typed into: a live, script-less web view of just that slide, at the card's size.
struct HTMLDeckLiveSlide: PlatformViewRepresentable {
    let session: HTMLDeckEditSession
    let slide: Int
    let point: CGPoint
    let dark: Bool
    let width: CGFloat

    final class Coordinator: NSObject, WKScriptMessageHandler {
        weak var session: HTMLDeckEditSession?
        let navigator = HTMLDeckNavigator()
        var started = false

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            let lid = body["lid"] as? String ?? ""
            let texts = body["texts"] as? [String] ?? []
            let done = body["done"] as? Bool ?? true
            MainActor.assumeIsolated {
                guard let session else { return }
                if lid.isEmpty {
                    session.fieldOpen = false
                    session.activeSlide = nil
                    session.activePoint = nil
                } else {
                    session.edit(lid: lid, texts: texts, done: done)
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator()
        coordinator.session = session
        return coordinator
    }

    private func makeView(_ coordinator: Coordinator) -> WKWebView {
        let config = HTMLDeckWeb.configuration()
        config.userContentController.add(WeakMessageHandler(coordinator), contentWorld: HTMLDeckWeb.world, name: "lindaEdit")
        let view = HTMLDeckWeb.makeWebView(config)
        view.navigationDelegate = coordinator.navigator
        view.pageZoom = width / HTMLDeck.width
        let page = HTMLDeckPages.page(session.deck, dark: dark, show: slide, editable: true)
        let point = point
        session.fieldOpen = true
        Task { @MainActor in
            await coordinator.navigator.load(page.html, in: view)
            await HTMLDeckWeb.settle(view, timeout: .seconds(2))
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.becomeFirstResponder()
            #endif
            await HTMLDeckWeb.run(HTMLDeckEditScript.begin, in: view,
                                  arguments: ["x": point.x, "y": point.y, "tools": HTMLDeckEditScript.tools])
        }
        return view
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { view.pageZoom = width / HTMLDeck.width }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
    }
    #else
    func makeUIView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { view.pageZoom = width / HTMLDeck.width }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
    }
    #endif
}

/// Passes messages on without the content controller keeping their receiver alive.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

// MARK: - Presenting

extension View {
    /// Presents an HTML deck full screen, from its first slide or another.
    func htmlDeckPresentation(isPresented: Binding<Bool>, source: String, start: Int = 0) -> some View {
        modifier(HTMLDeckPresenter(isPresented: isPresented, source: source, start: start))
    }
}

/// A deck full screen: one slide at a time, as large as fits, drawn sharp for the screen; arrows, space, a click
/// (the left third goes back) or a swipe move; Esc closes.
struct HTMLDeckPresentationView: View {
    let source: String
    var onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @FocusState private var focused: Bool

    init(source: String, start: Int = 0, onClose: (() -> Void)? = nil) {
        self.source = source
        self.onClose = onClose
        _index = State(initialValue: max(0, start))
    }

    var body: some View {
        let deck = HTMLDeckParser.parse(source)
        let page = HTMLDeckPages.page(deck, dark: false)
        let count = deck.slides.count
        ZStack {
            Color.black.ignoresSafeArea()
            if deck.slides.indices.contains(index) {
                HTMLDeckSlideImage(page: page, slide: index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height), abs(dx) > 40 else { return }
                go(dx < 0 ? index + 1 : index - 1, count: count)
            }
        )
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        go(location.x < geo.size.width / 3 ? index - 1 : index + 1, count: count)
                    }
            }
        }
        .overlay(alignment: .bottom) {
            Text("\(min(index + 1, count)) / \(count)")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.white.opacity(0.12), in: Capsule())
                .padding(.bottom, 22)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            Button { close() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(18)
            .accessibilityLabel("Close")
            .uiTestID("presentation.close")
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(keys: [.rightArrow, .downArrow, .space, .pageDown, .return]) { _ in go(index + 1, count: count); return .handled }
        .onKeyPress(keys: [.leftArrow, .upArrow, .pageUp, .delete]) { _ in go(index - 1, count: count); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .task(id: index) {
            // The next slide drawn ahead, so moving on is instant.
            if index + 1 < count { _ = await HTMLDeckRenderer.shared.image(page, slide: index + 1, pixelWidth: 2560) }
        }
    }

    private func go(_ target: Int, count: Int) {
        index = max(0, min(target, count - 1))
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

private struct HTMLDeckPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let source: String
    let start: Int

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onChange(of: isPresented, initial: true) { _, presented in
                if presented {
                    HTMLDeckPresentationWindow.present(source: source, start: start) { isPresented = false }
                } else {
                    HTMLDeckPresentationWindow.close()
                }
            }
            .onDisappear { if isPresented { HTMLDeckPresentationWindow.close() } }
        #else
        content.fullScreenCover(isPresented: $isPresented) {
            HTMLDeckPresentationView(source: source, start: start)
        }
        #endif
    }
}

#if os(macOS)
/// The Mac's presentation window for HTML decks: borderless and black over the window's screen.
@MainActor
enum HTMLDeckPresentationWindow {
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    private static var window: NSWindow?
    private static var onClose: (() -> Void)?

    static func present(source: String, start: Int, onClose: @escaping () -> Void) {
        close()
        guard let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main else { return }
        let window = Window(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.setFrame(screen.frame, display: false)
        Self.window = window
        Self.onClose = onClose
        window.contentView = NSHostingView(rootView: HTMLDeckPresentationView(source: source, start: start, onClose: { close() }))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    static func close() {
        guard let window else { return }
        Self.window = nil
        window.orderOut(nil)
        window.close()
        let callback = onClose
        onClose = nil
        callback?()
    }
}
#endif
