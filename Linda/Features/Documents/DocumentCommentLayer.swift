import SwiftUI

// Comments drawn on a document's page, floating, as in Claude Docs: no sidebar. This file is their behavior and
// placement: what's open (DocCommentsUI), the highlights and block positions the page passes up, and the layer
// that puts the margin markers, the comment button and the open card beside their passage, in the page content's
// coordinates so they scroll with the text. How each piece looks is in DocumentCommentViews.swift.

/// The comments of the document a page shows.
struct DocCommentsContext {
    let store: DocumentComments
    let documentId: String
    let documentTitle: String
}

/// Text selected in the open field: which text, and the Markdown source before and in the selection.
struct DocCommentSelection: Equatable {
    var element: DocElement
    var before: String
    var selected: String
    var isCode: Bool
}

/// A comment being written: where it goes, and the block it's drawn beside.
struct DocCommentDraft: Equatable {
    var anchor: DocCommentAnchor
    var block: Int?
}

/// What the comments on a page are doing: the pointer, the selection, a composer or a thread open.
@MainActor @Observable final class DocCommentsUI {
    /// The pointer over the page, in its content's coordinates.
    var pointer: CGPoint?
    var selection: DocCommentSelection?
    var composer: DocCommentDraft?
    var openThread: String?
    var showsDetached = false
    /// What's typed in the composer, or the open thread's reply.
    var text = ""
    /// The part of the page in view, in its content's coordinates (iPhone, where a card floats within it).
    var visible: CGRect?

    var hasCard: Bool { composer != nil || openThread != nil || showsDetached }

    func open(_ thread: String) {
        composer = nil
        showsDetached = false
        if openThread != thread { text = "" }
        openThread = thread
    }

    /// Closes what's open, unless a comment is half written.
    func dismiss() {
        if composer != nil, text.nonEmptyText { return }
        composer = nil
        openThread = nil
        showsDetached = false
        text = ""
    }

    func close() {
        composer = nil
        openThread = nil
        showsDetached = false
        text = ""
    }
}

private extension String {
    var nonEmptyText: Bool { !trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

extension EnvironmentValues {
    /// Each text's comment highlights, in characters of the text as drawn.
    @Entry var docCommentHighlights: [DocElement: [DocCommentHighlight]] = [:]
    /// The page's comments, for the fields to report what's selected and the blocks' menus.
    @Entry var docCommentsUI: DocCommentsUI? = nil
    /// The document's page is dark (its theme's, which can differ from the app's appearance).
    @Entry var docCommentDarkPage = false
}

/// Where the page's blocks are, for the comments beside them: by block id, the cover as `cover`, the text column
/// as `column`.
struct DocBlockBoundsKey: PreferenceKey {
    static let cover = -1
    static let column = -2
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

enum DocCommentStyle {
    /// A marker's (and the comment button's) layout size; on iPhone the drawn disc is a little larger.
    static let markerSize: CGFloat = 24
    static let markerStep: CGFloat = DocCommentFloat.markerStep
    /// The trailing page margin the markers need beside the column; with less they sit at the column's edge.
    static let markerMargin: CGFloat = 34
}

extension AttributedString {
    /// The text with comment highlights behind the given characters.
    func highlighting(_ marks: [DocCommentHighlight]?, onDarkPage: Bool = false) -> AttributedString {
        guard let marks, !marks.isEmpty else { return self }
        var out = self
        let count = out.characters.count
        for mark in marks.sorted(by: { !$0.active && $1.active }) {
            let lower = min(mark.range.lowerBound, count), upper = min(mark.range.upperBound, count)
            guard upper > lower else { continue }
            let a = out.characters.index(out.startIndex, offsetBy: lower)
            let b = out.characters.index(out.startIndex, offsetBy: upper)
            out.markDocComment(a..<b, active: mark.active, onDarkPage: onDarkPage)
        }
        return out
    }
}

// MARK: - Starting a comment

extension DocCommentsUI {
    /// Opens the composer on the selection in the open field when there is one in `block` (any block when nil),
    /// else on the whole block.
    func startComment(block: Int?, page: DocumentPage, session: DocumentEditSession?, useSelection: Bool) {
        var anchor: DocCommentAnchor?
        var at = block
        if useSelection, let selection, let session {
            // Keep what was typed first, so the selection is found in the page as it now reads.
            session.commit()
            let text = DocCommentText(page: session.page)
            if let range = text.range(in: selection.element, before: selection.before, selected: selection.selected, isCode: selection.isCode) {
                anchor = text.anchor(selection.element, range: range)
                at = selection.element.block
            }
        }
        session?.commit()
        let current = session?.page ?? page
        if anchor == nil { anchor = DocCommentText(page: current).anchor(block: at) }
        guard let anchor else { return }
        selection = nil
        openThread = nil
        showsDetached = false
        text = ""
        composer = DocCommentDraft(anchor: anchor, block: at)
    }
}

/// A block's menu (right click on the Mac, long press on iPhone) with Comment.
struct DocCommentMenu: ViewModifier {
    let block: Int?
    let page: DocumentPage
    let session: DocumentEditSession?
    @Environment(\.docCommentsUI) private var ui

    func body(content: Content) -> some View {
        if let ui {
            content.contextMenu {
                Button {
                    ui.startComment(block: block, page: page, session: session, useSelection: false)
                } label: {
                    Label("Comment", systemImage: "text.bubble")
                }
            }
        } else {
            content
        }
    }
}

// MARK: - The layer over the page

/// The markers, the comment button under the pointer, and the open card, over the page's content; drawn in the
/// content's coordinates, so they scroll with the text. Where each goes is DocCommentFloat's.
struct DocCommentLayer: View {
    let context: DocCommentsContext
    let ui: DocCommentsUI
    let layout: DocCommentLayout
    let page: DocumentPage
    let session: DocumentEditSession?
    let bounds: [Int: Anchor<CGRect>]
    /// The document's page is dark, for the wash behind blocks commented on whole.
    var onDarkPage = false

    @Environment(\.docCommentMetrics) private var metrics
    /// The block the pointer has rested on for DocCommentMotion.hoverDelay: the comment button's.
    @State private var settled: Int?
    @State private var cardHeight: CGFloat = 160

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let rects = bounds.mapValues { proxy[$0] }
            let column = rects[DocBlockBoundsKey.column] ?? CGRect(x: 40, y: 0, width: max(size.width - 80, 0), height: size.height)
            // In the margin past the column; with too little margin (a narrow iPhone page), at the column's edge.
            let markerX = size.width - column.maxX >= DocCommentStyle.markerMargin
                ? DocCommentFloat.marker(passage: .zero, column: column).x
                : column.maxX - DocCommentStyle.markerSize
            let byBlock = Dictionary(grouping: layout.placed, by: { $0.placement.block ?? DocBlockBoundsKey.cover })
            let hovered = hoveredBlock(rects: rects)
            ZStack(alignment: .topLeading) {
                // Drawn blocks (charts, formulas, CSV) commented on whole: a wash behind them.
                ForEach(layout.wholeBlocks.keys.sorted(), id: \.self) { block in
                    if let rect = rects[block] {
                        DocCommentBlockHighlight(active: layout.wholeBlocks[block] == true, onDarkPage: onDarkPage)
                            .frame(width: rect.width + 12, height: rect.height + 12)
                            .padding(.leading, rect.minX - 6)
                            .padding(.top, rect.minY - 6)
                    }
                }
                ForEach(byBlock.keys.sorted(), id: \.self) { block in
                    if let rect = rects[block] {
                        ForEach(Array((byBlock[block] ?? []).enumerated()), id: \.element.thread.id) { n, entry in
                            DocCommentMarker(thread: entry.thread, active: ui.openThread == entry.thread.id) {
                                if ui.openThread == entry.thread.id { ui.close() } else { session?.commit(); ui.open(entry.thread.id) }
                            }
                            .padding(.leading, markerX)
                            .padding(.top, rect.minY + CGFloat(n) * DocCommentStyle.markerStep)
                            .transition(.docCommentMarker)
                        }
                    }
                }
                addButton(rects: rects, markerX: markerX, byBlock: byBlock)
                card(rects: rects, column: column, size: size)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .animation(DocCommentMotion.card, value: ui.openThread)
            .animation(DocCommentMotion.card, value: ui.composer)
            .animation(DocCommentMotion.quick, value: settled)
            .animation(DocCommentMotion.quick, value: layout.placed.map(\.thread.id))
            .task(id: hovered) {
                // The button follows the pointer once it rests, so it doesn't flicker past every paragraph.
                guard let hovered else { settled = nil; return }
                try? await Task.sleep(for: DocCommentMotion.hoverDelay)
                if !Task.isCancelled { settled = hovered }
            }
        }
        .onChange(of: session?.editing) { _, now in
            // Opening a text to edit closes a thread's card (a comment half written stays).
            if now != nil, ui.openThread != nil || ui.showsDetached { ui.dismiss() }
            if let selection = ui.selection, now != selection.element { ui.selection = nil }
        }
    }

    // MARK: The comment button

    /// The button that starts a comment: beside the text selected in the open field (solid), else beside the block
    /// the pointer rests on, in the margin's next free marker slot.
    @ViewBuilder private func addButton(rects: [Int: CGRect], markerX: CGFloat,
                                        byBlock: [Int: [(thread: DocCommentThread, placement: DocCommentPlacement)]]) -> some View {
        if ui.composer == nil, let target = target(rects: rects) {
            let below = CGFloat(byBlock[target.key]?.count ?? 0) * DocCommentStyle.markerStep
            let block: Int? = target.key == DocBlockBoundsKey.cover ? nil : target.key
            DocCommentAddButton(selection: target.selection) {
                ui.startComment(block: block, page: page, session: session, useSelection: target.selection)
            }
            .padding(.leading, markerX)
            .padding(.top, target.rect.minY + below)
            .transition(.docCommentMarker)
        }
    }

    /// The open field's block when text is selected in it, else the block the pointer has rested on.
    private func target(rects: [Int: CGRect]) -> (key: Int, rect: CGRect, selection: Bool)? {
        if let selection = ui.selection, let session, session.editing == selection.element {
            let key = selection.element.block ?? DocBlockBoundsKey.cover
            if let rect = rects[key] { return (key, rect, true) }
        }
        guard let settled, ui.pointer != nil, let rect = rects[settled] else { return nil }
        return (settled, rect, false)
    }

    /// The block under the pointer (anywhere across the page's width), or the nearest in the gap between two.
    private func hoveredBlock(rects: [Int: CGRect]) -> Int? {
        guard let pointer = ui.pointer else { return nil }
        return rects.first { $0.key != DocBlockBoundsKey.column && $0.value.minY - 4 <= pointer.y && pointer.y <= $0.value.maxY + 4 }?.key
    }

    // MARK: The open card

    @ViewBuilder private func card(rects: [Int: CGRect], column: CGRect, size: CGSize) -> some View {
        if let draft = ui.composer {
            let rect = rects[draft.block ?? DocBlockBoundsKey.cover] ?? rects[DocBlockBoundsKey.column] ?? .zero
            let n = layout.placed.filter { ($0.placement.block ?? DocBlockBoundsKey.cover) == (draft.block ?? DocBlockBoundsKey.cover) }.count
            floating(DocCommentComposer(context: context, ui: ui, draft: draft), id: "composer",
                     passage: rect, markerIndex: n, column: column, size: size)
        } else if let id = ui.openThread, let thread = context.store.thread(id),
                  let entry = layout.placed.first(where: { $0.thread.id == id }) {
            let key = entry.placement.block ?? DocBlockBoundsKey.cover
            let n = (layout.placed.filter { ($0.placement.block ?? DocBlockBoundsKey.cover) == key }.firstIndex { $0.thread.id == id }) ?? 0
            floating(DocCommentThreadCard(context: context, ui: ui, thread: thread, detached: false,
                                          replying: context.store.replying(thread)),
                     id: id, passage: rects[key] ?? .zero, markerIndex: n, column: column, size: size)
        }
    }

    /// A card beside its passage: on the Mac in the margin when there's room, else under the passage; on iPhone
    /// under it (or above), across the page, within what's in view. It grows out of the corner nearest its marker.
    private func floating(_ content: some View, id: String, passage: CGRect, markerIndex: Int, column: CGRect,
                          size: CGSize) -> some View {
        #if os(iOS)
        let visible = ui.visible ?? CGRect(origin: .zero, size: size)
        let frame = DocCommentFloat.touchCard(passage: passage, visible: visible, cardHeight: cardHeight)
        let origin = frame.origin
        let width = frame.width
        let anchor: UnitPoint = origin.y < passage.minY ? .bottom : .top
        #else
        let width = min(metrics.cardWidth, max(size.width - 20, 200))
        let origin = DocCommentFloat.card(passage: passage, column: column, container: size,
                                          card: CGSize(width: width, height: cardHeight), markerIndex: markerIndex)
        let anchor: UnitPoint = origin.x > column.maxX ? .topLeading : (origin.y < passage.minY ? .bottomTrailing : .topTrailing)
        #endif
        return content
            .frame(width: width)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
            .id(id)
            .transition(.docCommentCard(from: anchor))
            .padding(.leading, origin.x)
            .padding(.top, origin.y)
            .zIndex(2)
    }
}

// MARK: - iPhone's edit menu

#if os(iOS)
import UIKit

/// Puts Comment first in the text edit menu of the field being edited (beside Copy and Look Up when text is
/// selected). SwiftUI's field has no edit menu of its own to add to, so this finds the text view that has the
/// keyboard and stands in front of its delegate, passing every other call through to it.
struct DocCommentEditMenuHook: UIViewRepresentable {
    /// Changes when the selection does, so the hook is put back if the field took its delegate again.
    let token: Int
    let action: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let proxy = context.coordinator
        proxy.action = action
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window, let field = Self.editing(in: window) else { return }
            proxy.attach(to: field)
        }
    }

    func makeCoordinator() -> DocCommentTextDelegate { DocCommentTextDelegate() }

    private static func editing(in view: UIView) -> UITextView? {
        if let text = view as? UITextView, text.isFirstResponder { return text }
        for sub in view.subviews { if let found = editing(in: sub) { return found } }
        return nil
    }
}

/// The text view's delegate with Comment added to its edit menu; everything else goes to the delegate it replaced.
final class DocCommentTextDelegate: NSObject, UITextViewDelegate {
    var action: () -> Void = {}
    private var original: (any UITextViewDelegate)?
    private weak var field: UITextView?

    func attach(to textView: UITextView) {
        guard textView.delegate !== self else { return }
        original = textView.delegate
        field = textView
        textView.delegate = self
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : nil
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let theirs = original?.textView?(textView, editMenuForTextIn: range, suggestedActions: suggestedActions)
        guard range.length > 0 else { return theirs }
        let action = self.action
        return DocCommentEditMenu.menu(suggested: theirs?.children ?? suggestedActions) { action() }
    }
}
#endif
