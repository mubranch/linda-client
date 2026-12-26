import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformColorType = NSColor
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformTextView = NSTextView
#else
import UIKit
typealias PlatformColorType = UIColor
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformTextView = UITextView
#endif

/// Read-only text backed by the platform text view, so it selects like a document: drag across
/// paragraphs, double-click a word, ⌘C, and the system text menu (Copy, Look Up, Share).
struct SelectableText: View {
    let text: NSAttributedString
    /// Takes only the width its lines need (a chat bubble) instead of the whole column.
    var hugsWidth = false
    @Environment(\.openURL) private var openURL
    /// Highlight and Reply, on a reply's text only.
    @Environment(\.selectionActions) private var actions
    @State private var selection: TextSelection?
    @State private var controller = SelectionController()
    @State private var width: CGFloat = 0

    var body: some View {
        Representable(text: shown, hugsWidth: hugsWidth, openURL: openURL, actions: actions, controller: controller,
                      onSelect: { selection = $0 })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay(alignment: .topLeading) {
                if let selection, let actions {
                    SelectionPill(selection: selection, actions: actions) {
                        self.selection = nil
                        controller.clear()
                    }
                    // Centered over the selection's first line, kept inside the column.
                    .alignmentGuide(.leading) { d in
                        -min(max(0, selection.rect.midX - d.width / 2), max(0, width - d.width))
                    }
                    .alignmentGuide(.top) { d in d.height + 6 - selection.rect.minY }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.easeOut(duration: 0.12), value: selection)
    }

    /// The text with this reply's highlights marked.
    private var shown: NSAttributedString {
        guard let actions, !actions.highlights.isEmpty else { return text }
        let marked = HighlightStore.ranges(of: actions.highlights, in: text.string as NSString)
        guard !marked.isEmpty else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        for (range, _) in marked { out.addAttribute(.backgroundColor, value: SelectionActions.highlightColor, range: range) }
        return out
    }

    /// Whether a link in the text may be opened: web and mail links and citations. Link targets come from
    /// model output, so file:, smb:, other apps' schemes and the like are never opened.
    static func opens(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto", Markdown.citationScheme].contains(scheme)
    }

    /// Makes `storage` show `text` by replacing only what follows their first difference, so a reply that
    /// grows at the end re-lays-out only its tail. Returns false, having done nothing, when they're the same.
    /// `previous` is the text last given to the storage: compared instead of the storage, whose attributes
    /// the text system adjusts (a fallback font for an emoji, say), so those don't count as changes.
    @discardableResult
    static func update(_ storage: NSTextStorage, from previous: NSAttributedString? = nil, to text: NSAttributedString) -> Bool {
        let old = previous.flatMap { $0.length == storage.length ? $0 : nil } ?? storage
        guard let start = firstDifference(old, text) else { return false }
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                  with: text.attributedSubstring(from: NSRange(location: start, length: text.length - start)))
        storage.endEditing()
        return true
    }

    /// The UTF-16 offset where two attributed strings first differ, in characters or attributes, or nil
    /// when they're equal.
    static func firstDifference(_ old: NSAttributedString, _ new: NSAttributedString) -> Int? {
        let a = old.string as NSString, b = new.string as NSString
        let limit = min(a.length, b.length)
        var common = 0
        let chunk = 2048
        var x = [unichar](repeating: 0, count: chunk), y = [unichar](repeating: 0, count: chunk)
        while common < limit {
            let n = min(chunk, limit - common)
            a.getCharacters(&x, range: NSRange(location: common, length: n))
            b.getCharacters(&y, range: NSRange(location: common, length: n))
            var i = 0
            while i < n, x[i] == y[i] { i += 1 }
            common += i
            if i < n { break }
        }
        // The same characters may carry new attributes (a citation's source arrived, a highlight was added).
        var index = 0
        while index < common {
            var r1 = NSRange(), r2 = NSRange()
            let one = old.attributes(at: index, effectiveRange: &r1)
            let two = new.attributes(at: index, effectiveRange: &r2)
            if !NSDictionary(dictionary: one).isEqual(to: two) { return index }
            index = min(NSMaxRange(r1), NSMaxRange(r2))
        }
        return common == a.length && common == b.length ? nil : common
    }

    /// Lets the pill drop the text view's selection once it has acted.
    final class SelectionController {
        weak var view: PlatformTextView?
        func clear() {
            guard let view else { return }
            #if os(macOS)
            view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0))
            #else
            view.selectedRange = NSRange(location: view.selectedRange.location, length: 0)
            #endif
        }
    }

    /// The selection as the pill needs it, or nil when there's nothing to act on.
    @MainActor static func selection(in view: PlatformTextView, actions: SelectionActions?) -> TextSelection? {
        #if os(macOS)
        let range = view.selectedRange()
        guard let layout = view.layoutManager, let container = view.textContainer else { return nil }
        let string = view.string as NSString
        #else
        let range = view.selectedRange
        let layout = view.layoutManager
        let container = view.textContainer
        let string = view.text as NSString
        #endif
        guard let actions, range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let text = string.substring(with: range)
        guard !SelectionActions.quotable(text).isEmpty else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var first: CGRect?
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, stop in
            first = rect
            stop.pointee = true
        }
        guard var rect = first else { return nil }
        #if os(macOS)
        rect = rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        #else
        rect = rect.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
        #endif
        let start = max(0, range.location - HighlightStore.contextLength)
        let before = string.substring(with: NSRange(location: start, length: range.location - start))
        let touching = HighlightStore.ranges(of: actions.highlights, in: string)
            .filter { NSIntersectionRange($0.0, range).length > 0 }.map(\.1)
        return TextSelection(text: text, rect: rect, highlight: Highlight(text: text, before: before), touching: touching)
    }

    #if os(macOS)
    private struct Representable: NSViewRepresentable {
        let text: NSAttributedString
        let hugsWidth: Bool
        let openURL: OpenURLAction
        let actions: SelectionActions?
        let controller: SelectionController
        let onSelect: (TextSelection?) -> Void

        func makeNSView(context: Context) -> ReadOnlyTextView {
            // A TextKit 1 stack with a layout manager that rounds inline code backgrounds.
            let storage = NSTextStorage()
            let layout = InlineCodeLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
            layout.addTextContainer(container)
            let view = ReadOnlyTextView(frame: .zero, textContainer: container)
            view.storage = storage
            view.isEditable = false
            view.isSelectable = true
            view.drawsBackground = false
            view.textContainerInset = .zero
            view.textContainer?.lineFragmentPadding = 0
            view.textContainer?.widthTracksTextView = false
            view.isVerticallyResizable = false
            view.isHorizontallyResizable = false
            view.isRichText = true
            view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
            view.selectedTextAttributes = [.backgroundColor: RichTextBuilder.selectionColor]
            context.coordinator.themeID = ThemeStore.shared.theme?.id
            view.delegate = context.coordinator
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            controller.view = view
            // The pill shows once the mouse is up, not while a selection is being dragged out.
            let coordinator = context.coordinator
            view.onMouseUp = { [weak view] in if let view { coordinator.report(view) } }
            return view
        }

        func updateNSView(_ view: ReadOnlyTextView, context: Context) {
            context.coordinator.openURL = openURL
            context.coordinator.actions = actions
            context.coordinator.onSelect = onSelect
            // A new theme: its selection color, and the text drawn again (inline code's fill is drawn, not an attribute).
            let themeID = ThemeStore.shared.theme?.id
            if themeID != context.coordinator.themeID {
                context.coordinator.themeID = themeID
                view.selectedTextAttributes = [.backgroundColor: RichTextBuilder.selectionColor]
                view.needsDisplay = true
            }
            // Rows re-render on every streamed delta; the same text object needs no look at all.
            guard text !== context.coordinator.shown, let storage = view.textStorage else { return }
            let previous = context.coordinator.shown
            context.coordinator.shown = text
            let selection = view.selectedRanges
            if SelectableText.update(storage, from: previous, to: text) {
                // Keeps a selection made while a reply is still streaming in.
                if let range = selection.first?.rangeValue, NSMaxRange(range) <= text.length { view.setSelectedRange(range) }
            }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ReadOnlyTextView, context: Context) -> CGSize? {
            let width = max(1, (proposal.width ?? 600).rounded(.down))
            guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
            if container.size.width != width {
                container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            }
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container)
            return CGSize(width: hugsWidth ? min(width, ceil(used.width)) : width, height: ceil(used.height))
        }

        func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL, actions: actions, onSelect: onSelect) }

        final class Coordinator: NSObject, NSTextViewDelegate {
            /// The theme the view was last set up for.
            var themeID: String?
            var openURL: OpenURLAction
            var actions: SelectionActions?
            var onSelect: (TextSelection?) -> Void
            /// The text last shown.
            var shown: NSAttributedString?
            init(openURL: OpenURLAction, actions: SelectionActions?, onSelect: @escaping (TextSelection?) -> Void) {
                self.openURL = openURL
                self.actions = actions
                self.onSelect = onSelect
            }

            @MainActor func report(_ view: NSTextView) {
                onSelect(SelectableText.selection(in: view, actions: actions))
            }

            func textViewDidChangeSelection(_ notification: Notification) {
                guard let view = notification.object as? NSTextView else { return }
                // While dragging, hide the pill; mouse up shows it. Keyboard selections show it right away.
                if NSEvent.pressedMouseButtons & 1 != 0 { onSelect(nil) } else { report(view) }
            }

            /// Highlight and Reply in the right-click menu too.
            func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
                guard let actions, let selection = SelectableText.selection(in: view, actions: actions) else { return menu }
                let items: [NSMenuItem] = [
                    selection.touching.isEmpty
                        ? MenuAction.item("Highlight", image: "highlighter") { actions.highlight(selection.highlight) }
                        : MenuAction.item("Remove Highlight", image: "eraser") { actions.removeHighlights(selection.touching) },
                    MenuAction.item("Reply", image: "arrowshape.turn.up.left") { actions.reply(SelectionActions.quotable(selection.text)) },
                    .separator(),
                ]
                for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
                return menu
            }

            func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
                let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
                // Handled either way: a link with another scheme is dropped, not opened by the system.
                if let url, SelectableText.opens(url) { openURL(url) }
                return true
            }

            /// A citation pill is an attachment carrying its link.
            func textView(_ textView: NSTextView, clickedOn cell: any NSTextAttachmentCellProtocol, in cellFrame: NSRect, at charIndex: Int) {
                guard let link = textView.textStorage?.attribute(.link, at: charIndex, effectiveRange: nil) else { return }
                _ = self.textView(textView, clickedOnLink: link, at: charIndex)
            }
        }
    }

    /// Lets scrolling pass to the chat, and drops the selection when focus moves elsewhere.
    final class ReadOnlyTextView: NSTextView {
        /// The text view doesn't keep its own text storage alive.
        var storage: NSTextStorage?
        var onMouseUp: (() -> Void)?
        override func mouseDown(with event: NSEvent) {
            // The text view tracks the drag itself; this returns once the mouse is up.
            super.mouseDown(with: event)
            onMouseUp?()
        }
        override func resignFirstResponder() -> Bool {
            setSelectedRange(NSRange(location: selectedRange().location, length: 0))
            return super.resignFirstResponder()
        }
        override var acceptsFirstResponder: Bool { true }
        /// What's copied has ordinary line breaks and spaces, without the marks that only shape the lines on screen.
        override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
            let written = super.writeSelection(to: pboard, types: types)
            if let text = pboard.string(forType: .string) { pboard.setString(RichTextBuilder.copied(text), forType: .string) }
            return written
        }
        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

        // MARK: Link hover

        /// The link under the pointer, drawn with the app's hover fill (as buttons and chips have).
        private var hoveredLink: NSRange?
        private var hoverArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            let point = convert(event.locationInWindow, from: nil)
            // A source pill is a link too: its hover is the gray over the whole pill, not also the link's
            // highlight behind its text, which read as a second pill inside it (he asked for the pills fixed).
            let pill = pill(at: point)
            setHoveredLink(pill == nil ? link(at: point) : nil)
            setHoveredPill(pill)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            setHoveredLink(nil)
            setHoveredPill(nil)
        }

        // MARK: Source pill hover

        /// The source pill under the pointer: the citation's character and which of its pills (its name, or its "+2").
        private var hoveredPill: (character: Int, pill: Int)?

        /// The pill's own picture draws the hover gray, so the gray is the pill's shape exactly. Laid over it
        /// from here it sat a few points off, which read as two shapes (he sent a picture of it).
        private func setHoveredPill(_ pill: (character: Int, pill: Int)?) {
            guard pill?.character != hoveredPill?.character || pill?.pill != hoveredPill?.pill else { return }
            for (spot, hovered) in [(hoveredPill, nil), (pill, pill?.pill)] {
                guard let spot, let storage = textStorage, spot.character < storage.length,
                      let attachment = storage.attribute(.attachment, at: spot.character, effectiveRange: nil) as? PillAttachment else { continue }
                attachment.hovered = hovered
                layoutManager?.invalidateDisplay(forCharacterRange: NSRange(location: spot.character, length: 1))
            }
            hoveredPill = pill
        }

        /// The one pill under `point`, or nil off a pill.
        func pill(at point: CGPoint) -> (character: Int, pill: Int)? {
            guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
            let inContainer = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = layout.glyphIndex(for: inContainer, in: container)
            let index = layout.characterIndexForGlyph(at: glyph)
            guard index < storage.length,
                  let attachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? PillAttachment else { return nil }
            // The picture's place in its line: the glyph's own rect, as wide as the picture and as tall as the line.
            let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            guard rect.contains(inContainer) else { return nil }
            let x = inContainer.x - rect.minX
            return attachment.pills.firstIndex { $0.minX <= x && x <= $0.maxX }.map { (index, $0) }
        }

        /// The whole link's range under `point`, or nil off a link (and on a citation pill, which is a picture).
        func link(at point: CGPoint) -> NSRange? {
            guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
            let inContainer = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            var fraction: CGFloat = 0
            let glyph = layout.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: &fraction)
            // Past the end of a line the nearest glyph isn't under the pointer.
            guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(inContainer) else { return nil }
            let index = layout.characterIndexForGlyph(at: glyph)
            guard index < storage.length, storage.attribute(.attachment, at: index, effectiveRange: nil) == nil else { return nil }
            var range = NSRange()
            guard storage.attribute(.link, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) != nil
            else { return nil }
            return range
        }

        private func setHoveredLink(_ range: NSRange?) {
            guard range != hoveredLink, let layout = layoutManager else { return }
            if let old = hoveredLink, NSMaxRange(old) <= (textStorage?.length ?? 0) {
                layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old)
            }
            hoveredLink = range
            if let range {
                layout.addTemporaryAttribute(.backgroundColor, value: Self.hoverFill, forCharacterRange: range)
            }
        }

        /// Palette.hover: the primary color at 9%.
        static var hoverFill: NSColor { RichTextBuilder.labelColor.withAlphaComponent(0.09) }
    }
    /// A menu item that runs a closure.
    final class MenuAction: NSObject {
        private let run: () -> Void
        private init(_ run: @escaping () -> Void) { self.run = run }
        @objc private func runAction() { run() }

        static func item(_ title: String, image: String, run: @escaping () -> Void) -> NSMenuItem {
            let action = MenuAction(run)
            let item = NSMenuItem(title: title, action: #selector(runAction), keyEquivalent: "")
            item.target = action
            item.representedObject = action   // the item keeps its target alive
            item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
            return item
        }
    }
    #else
    private struct Representable: UIViewRepresentable {
        let text: NSAttributedString
        let hugsWidth: Bool
        let openURL: OpenURLAction
        let actions: SelectionActions?
        let controller: SelectionController
        /// Unused on iPhone and iPad: Highlight and Reply join the system edit menu instead of a pill.
        let onSelect: (TextSelection?) -> Void

        func makeUIView(context: Context) -> UITextView {
            // A TextKit 1 stack with a layout manager that rounds inline code backgrounds.
            let storage = NSTextStorage()
            let layout = InlineCodeLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(size: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude))
            layout.addTextContainer(container)
            let view = UITextView(frame: .zero, textContainer: container)
            context.coordinator.storage = storage
            view.isEditable = false
            view.isSelectable = true
            view.isScrollEnabled = false
            view.backgroundColor = .clear
            view.textContainerInset = .zero
            view.textContainer.lineFragmentPadding = 0
            view.delegate = context.coordinator
            view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            controller.view = view
            applyTheme(view, context.coordinator)
            return view
        }

        /// The theme's accent for the selection and its handles; the system's when no theme is chosen.
        private func applyTheme(_ view: UITextView, _ coordinator: Coordinator) {
            let theme = ThemeStore.shared.theme
            guard coordinator.themeID != theme?.id else { return }
            coordinator.themeID = theme?.id
            view.tintColor = theme.map { UIColor($0.accent) }
            view.setNeedsDisplay()
        }

        func updateUIView(_ view: UITextView, context: Context) {
            context.coordinator.openURL = openURL
            context.coordinator.actions = actions
            applyTheme(view, context.coordinator)
            // Rows re-render on every streamed delta; the same text object needs no look at all.
            guard text !== context.coordinator.shown else { return }
            let previous = context.coordinator.shown
            context.coordinator.shown = text
            let selection = view.selectedRange
            if SelectableText.update(view.textStorage, from: previous, to: text), selection.length > 0,
               NSMaxRange(selection) <= text.length {
                view.selectedRange = selection
            }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
            let width = max(1, (proposal.width ?? 360).rounded(.down))
            let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            return CGSize(width: hugsWidth ? min(width, ceil(size.width)) : width, height: ceil(size.height))
        }

        func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }

        final class Coordinator: NSObject, UITextViewDelegate {
            /// The theme the view was last set up for; "-" before the first.
            var themeID: String? = "-"
            var openURL: OpenURLAction
            var actions: SelectionActions?
            var storage: NSTextStorage?
            /// The text last shown.
            var shown: NSAttributedString?
            init(openURL: OpenURLAction) { self.openURL = openURL }

            /// Highlight and Reply lead the edit menu over selected reply text.
            func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
                guard let actions, let selection = SelectableText.selection(in: textView, actions: actions) else { return nil }
                let mark = selection.touching.isEmpty
                    ? UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { _ in
                        actions.highlight(selection.highlight)
                        textView.selectedRange = NSRange(location: range.location, length: 0)
                    }
                    : UIAction(title: "Remove Highlight", image: UIImage(systemName: "eraser")) { _ in
                        actions.removeHighlights(selection.touching)
                        textView.selectedRange = NSRange(location: range.location, length: 0)
                    }
                let reply = UIAction(title: "Reply", image: UIImage(systemName: "arrowshape.turn.up.left")) { _ in
                    actions.reply(SelectionActions.quotable(selection.text))
                    textView.selectedRange = NSRange(location: range.location, length: 0)
                }
                return UIMenu(children: [UIMenu(options: .displayInline, children: [mark, reply])] + suggestedActions)
            }

            func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
                switch textItem.content {
                case .link(let url):
                    guard SelectableText.opens(url) else { return nil }
                    return UIAction { [openURL] _ in openURL(url) }
                case .textAttachment:
                    // A citation pill is an attachment carrying its link.
                    guard textItem.range.location < textView.attributedText.length,
                          let url = textView.attributedText.attribute(.link, at: textItem.range.location, effectiveRange: nil) as? URL
                    else { return defaultAction }
                    guard SelectableText.opens(url) else { return nil }
                    return UIAction { [openURL] _ in openURL(url) }
                default:
                    return defaultAction
                }
            }
        }
    }
    #endif
}

/// Builds the attributed text the selectable views show, with the same fonts and spacing as `Look`.
struct RichTextBuilder {
    let look: Look
    let citationScheme: String
    /// Names the inline citation pills show, by citation number.
    var citationLabels: [Int: String] = [:]
    /// Links every bracketed number as a citation, for a reply still streaming in before its sources;
    /// otherwise only numbers with a label are citations and the rest stay as written.
    var citationsPending = false

    var bodySize: CGFloat { look.bodySize }

    func font(_ size: CGFloat, weight: CGFloat, design: Font.Design, family: String? = nil, italic: Bool = false, mono: Bool = false) -> PlatformFont {
        if mono { return look.platformCodeFont(size, weight: weight, italic: italic) }
        if let family, let named = Look.familyFont(family, size: size, weight: weight, italic: italic) { return named }
        #if os(macOS)
        var descriptor = NSFont.systemFont(ofSize: size).fontDescriptor
        if design == .default {
            descriptor = descriptor.addingAttributes([NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]])
        } else {
            let named: NSFont.Weight = weight >= 580 ? .semibold : weight >= 500 ? .medium : .regular
            descriptor = NSFont.systemFont(ofSize: size, weight: named).fontDescriptor
            let systemDesign: NSFontDescriptor.SystemDesign = design == .serif ? .serif : design == .rounded ? .rounded : design == .monospaced ? .monospaced : .default
            descriptor = descriptor.withDesign(systemDesign) ?? descriptor
        }
        if italic { descriptor = descriptor.withSymbolicTraits(.italic) }
        return NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size)
        #else
        var descriptor = UIFont.systemFont(ofSize: size).fontDescriptor
        if design == .default {
            descriptor = descriptor.addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [0x77676874: weight]])
        } else {
            let named: UIFont.Weight = weight >= 580 ? .semibold : weight >= 500 ? .medium : .regular
            descriptor = UIFont.systemFont(ofSize: size, weight: named).fontDescriptor
            let systemDesign: UIFontDescriptor.SystemDesign = design == .serif ? .serif : design == .rounded ? .rounded : design == .monospaced ? .monospaced : .default
            descriptor = descriptor.withDesign(systemDesign) ?? descriptor
        }
        if italic { descriptor = descriptor.withSymbolicTraits(.traitItalic) ?? descriptor }
        return UIFont(descriptor: descriptor, size: size)
        #endif
    }

    static func color(_ name: String) -> PlatformColorType {
        #if os(macOS)
        NSColor(named: name) ?? .labelColor
        #else
        UIColor(named: name) ?? .label
        #endif
    }

    // The theme's colors for AppKit and UIKit text, or the system's (which follow light and dark mode) with no theme.

    static var textColor: PlatformColorType {
        ThemeStore.shared.theme.map { PlatformColorType($0.text) } ?? color("TextPrimary")
    }

    static var secondaryTextColor: PlatformColorType {
        ThemeStore.shared.theme.map { PlatformColorType($0.secondaryText) } ?? color("TextSecondary")
    }

    /// The system label color, or the theme's text: the base of hover and inline code fills.
    static var labelColor: PlatformColorType {
        if let theme = ThemeStore.shared.theme { return PlatformColorType(theme.text) }
        #if os(macOS)
        return .labelColor
        #else
        return .label
        #endif
    }

    #if os(macOS)
    /// Selected text's background: the system's, or a wash of the theme's accent.
    static var selectionColor: NSColor {
        ThemeStore.shared.theme.map { NSColor($0.accent).withAlphaComponent(0.3) } ?? .selectedTextBackgroundColor
    }
    #endif

    func paragraphStyle(lineHeight: CGFloat, spacingBefore: CGFloat, indent: CGFloat = 0, firstIndent: CGFloat? = nil, tab: CGFloat? = nil) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.paragraphSpacingBefore = spacingBefore
        style.headIndent = indent
        style.firstLineHeadIndent = firstIndent ?? indent
        if let tab { style.tabStops = [NSTextTab(textAlignment: .left, location: tab)] }
        style.defaultTabInterval = 28
        return style
    }

    /// Inline Markdown (bold, italic, code, links, citations, ==highlight==) as attributed text.
    /// Remembered per text and style, so a streaming reply restyles only the paragraph that changed.
    func inline(_ markdown: String, size: CGFloat? = nil, weight: CGFloat? = nil, color: PlatformColorType? = nil,
                plain: Bool = false) -> NSMutableAttributedString {
        let size = size ?? (plain ? look.fieldSize : bodySize)
        let weight = weight ?? (plain ? look.uiWeight : look.replyWeight)
        let key = "\(size)|\(weight)|\(plain ? look.uiWeight : look.replyWeight)|\(plain)|\(look.replyFont.rawValue)|\(look.family ?? "")|\(look.accentHex)|\(ThemeStore.shared.theme?.id ?? "")|\(color.map { "\($0)" } ?? "")|\(citationScheme)|\(citationsPending)|\(labelsKey)\u{0}" + markdown
        let made = Self.memo.value(key) { styled(markdown, size: size, weight: weight, color: color, plain: plain) }
        return made.mutableCopy() as! NSMutableAttributedString
    }

    private var labelsKey: String {
        citationLabels.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    }

    private static let memo = StringMemo<NSAttributedString>(limit: 8 << 20)

    /// Drawn text as it should be copied: line separators become line breaks, no-break spaces become spaces
    /// and word joiners go.
    static func copied(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2060}", with: "")
    }

    private func styled(_ markdown: String, size: CGFloat, weight: CGFloat, color: PlatformColorType?, plain: Bool) -> NSAttributedString {
        let design = plain ? Font.Design.default : look.replyFont.design
        let family = plain ? look.uiFamily : look.replyFamily
        let strongWeight = plain ? look.uiStrongWeight : look.replyStrongWeight
        let textColor = color ?? Self.textColor
        let parsed = plain ? AttributedString(markdown)
            : Markdown.inline(markdown, known: citationsPending ? nil : Set(citationLabels.keys))
        let out = NSMutableAttributedString()
        let accent = textColor  // links and highlights are told apart by underline and weight, not the accent
        var afterPill = false
        for run in parsed.runs {
            let piece = String(parsed[run.range].characters)
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: textColor]
            let intent = run.inlinePresentationIntent ?? []
            let highlighted = run[Markdown.Highlight.self] == true
            if let cited = run.link, cited.scheme == citationScheme || cited.scheme == Markdown.sourceLinkScheme {
                let link: URL
                let parts: (name: String, more: Int)
                if let page = CitationPill.page(cited) {
                    // A cited page the reply has no source for: a pill of the page itself, which opens it.
                    (link, parts) = (page.url, (page.name, 0))
                } else if let resolved = CitationPill.resolved(cited, scheme: citationScheme, labels: citationLabels) {
                    link = resolved
                    parts = CitationPill.parts(for: CitationPill.numbers(in: resolved, scheme: citationScheme), labels: citationLabels)
                } else {
                    // A citation whose source the reply doesn't have (yet) shows nothing, not a bare number.
                    if out.string.last == " " { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
                    continue
                }
                let body = font(size, weight: weight, design: design, family: family)
                let pill = NSMutableAttributedString(attributedString: CitationPill.attachment(
                    parts.name, more: parts.more, size: size, font: body,
                    label: font(CitationPill.labelSize(in: size), weight: plain ? look.uiWeight : look.replyWeight,
                                design: design, family: family)))
                pill.addAttributes([.link: link, .font: body], range: NSRange(location: 0, length: pill.length))
                // A no-break space, so the pill never starts a line away from the claim it backs.
                if out.string.last == " " { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
                if out.length > 0, out.string.last?.isNewline != true {
                    out.append(NSAttributedString(string: "\u{00A0}", attributes: [.font: body]))
                }
                out.append(pill)
                afterPill = true
                continue
            } else if intent.contains(.code) {
                attributes[.font] = font(size, weight: weight, design: .default, mono: true)
                attributes[.inlineCode] = true
            } else {
                let strong = intent.contains(.stronglyEmphasized) || highlighted
                attributes[.font] = font(size, weight: strong ? strongWeight : weight, design: design, family: family,
                                         italic: intent.contains(.emphasized))
            }
            if highlighted { attributes[.foregroundColor] = accent }
            if run[Markdown.Footnote.self] == true {
                attributes[.font] = font((size * 0.72).rounded(), weight: weight, design: design, family: family)
                attributes[.baselineOffset] = (size * 0.38).rounded()
            }
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                if link.scheme != citationScheme {
                    attributes[.foregroundColor] = accent
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            if attributes[.inlineCode] != nil, !piece.isEmpty {
                // Room for the rounded background on both sides of the code.
                if out.length > 0 { out.addAttribute(.kern, value: 5, range: NSRange(location: out.length - 1, length: 1)) }
                let code = NSMutableAttributedString(string: piece, attributes: attributes)
                code.addAttribute(.kern, value: 5, range: NSRange(location: code.length - 1, length: 1))
                out.append(code)
                continue
            }
            let text = afterPill ? CitationPill.closingUp(piece) : piece
            afterPill = false
            out.append(NSAttributedString(string: plain ? text : Markdown.keepingRangesTogether(text), attributes: attributes))
        }
        return out
    }
}

extension NSAttributedString.Key {
    /// Marks inline `code`, which gets a soft rounded background.
    static let inlineCode = NSAttributedString.Key("LindaInlineCode")
}

/// Draws a rounded, neutral background behind inline code instead of the flat rectangle text views draw.
final class InlineCodeLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let fill = RichTextBuilder.labelColor.withAlphaComponent(0.08)
        storage.enumerateAttribute(.inlineCode, in: chars) { value, range, _ in
            guard value != nil else { return }
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont
            let height = ceil((font?.ascender ?? 12) - (font?.descender ?? -3)) + 3
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, lineGlyphs, _ in
                let piece = NSIntersectionRange(glyphs, lineGlyphs)
                guard piece.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: piece, in: container)
                let rect = CGRect(x: bounds.minX - 3 + origin.x, y: used.midY - height / 2 + origin.y,
                                  width: bounds.width + 1, height: height)
                fill.setFill()
                #if os(macOS)
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
                #else
                UIBezierPath(roundedRect: rect, cornerRadius: Radius.small).fill()
                #endif
            }
        }
    }
}
