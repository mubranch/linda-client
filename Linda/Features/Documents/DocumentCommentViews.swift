import SwiftUI

// How the floating comments look: the comment button, the margin marker, the composer and thread cards, and the
// detached marker. Their placement and behavior are in DocumentCommentLayer.swift.
//
// The file is in two layers. The lower one draws from plain values and closures and knows nothing of the store:
//
//   DocCommentPin            a thread's collapsed marker (open, unread, active, resolved, detached)
//   DocCommentComposerCard   the card a new comment is written in
//   DocCommentThreadPanel    a thread's open card: comments, replies, a reply field, Resolve, Delete, Send to Linda
//   DocCommentDetachedPill   the count of threads whose passage is gone
//   DocCommentBlockHighlight the wash behind a block commented on whole
//   DocCommentInk            colors, among them the passage highlight
//   DocCommentFloat          where markers and cards go, from the passage's rectangle
//
// The upper one is what the layer and the page use, bound to the store: DocCommentAddButton, DocCommentMarker,
// DocCommentComposer, DocCommentThreadCard and DocDetachedComments.
//
// The cards are app chrome (the Search palette's material, hairline and shadow at a smaller size) and follow the
// app's color scheme. What sits on the page itself (the highlight, the block wash) takes `onDarkPage`, since a
// document's theme can be dark while the app is light.

// MARK: - Values

/// One comment in a thread, as the card shows it.
struct DocCommentEntry: Identifiable, Equatable {
    enum Author: Equatable {
        case person
        /// A model, by the name its replies are labelled with.
        case model(String)
    }

    var id: String
    var author: Author
    var text: String
    var date: Date
}

/// Where a thread stands.
enum DocCommentState: Equatable {
    case open
    case resolved
    /// Its passage is no longer in the document.
    case detached
}

/// What the model is doing with a thread, shown as one quiet line under the comments.
enum DocCommentActivity: Equatable {
    case idle
    /// Sent to the model, no reply yet.
    case sent(Date)
    /// The model, by name, is writing its reply.
    case replying(String)
}

/// Sizes. `pointer` is the Mac; `touch` is iPhone: larger type and controls.
struct DocCommentMetrics: Equatable {
    /// A card's width when nothing sets it (the layer gives cards up to 320 points).
    var cardWidth: CGFloat
    var cardRadius: CGFloat
    var padding: CGFloat
    var bodySize: CGFloat
    var nameSize: CGFloat
    var metaSize: CGFloat
    var quoteSize: CGFloat
    /// The height of Comment, Reply and Send to Linda.
    var controlHeight: CGFloat
    /// The side of a card's icon buttons (Resolve, Delete, Cancel).
    var iconTarget: CGFloat
    var iconSize: CGFloat
    /// The marker's drawn diameter. Its layout size is DocCommentStyle.markerSize, which the layer places it by.
    var pinSize: CGFloat
    /// How far the marker's hit area reaches past its edge.
    var pinReach: CGFloat
    /// The most of a thread's comments shown before they scroll.
    var threadMaxHeight: CGFloat

    static let pointer = DocCommentMetrics(cardWidth: 320, cardRadius: 14, padding: 12, bodySize: 13, nameSize: 12,
                                           metaSize: 11, quoteSize: 12, controlHeight: 26, iconTarget: 24, iconSize: 12,
                                           pinSize: 24, pinReach: 2, threadMaxHeight: 340)
    static let touch = DocCommentMetrics(cardWidth: 373, cardRadius: 20, padding: 16, bodySize: 16, nameSize: 14,
                                         metaSize: 12, quoteSize: 13, controlHeight: 34, iconTarget: 36, iconSize: 15,
                                         pinSize: 26, pinReach: 9, threadMaxHeight: 320)

    static var platform: DocCommentMetrics {
        #if os(iOS)
        .touch
        #else
        .pointer
        #endif
    }
}

extension EnvironmentValues {
    @Entry var docCommentMetrics: DocCommentMetrics = .platform
    /// Draws the cards' fields as plain text and their materials as flat fills, for pictures made with
    /// ImageRenderer (which draws neither a platform text field nor a material).
    @Entry var docCommentSnapshot = false
}

// MARK: - Ink

/// The comment block's colors. The neutrals are Linda's own (`text` is Palette.text, `secondary`
/// Palette.secondaryText, `canvas` Palette.canvas, `hairline` Palette.hairline, `hover` Palette.hover), written out
/// by color scheme so the pieces can be drawn in either without the asset catalog. The one color of its own is the
/// marker amber: the highlight on the page, the bar beside a card's quote, and the open thread's marker are all
/// it, so the eye ties card to passage.
struct DocCommentInk {
    let scheme: ColorScheme

    init(_ scheme: ColorScheme) { self.scheme = scheme }

    private var dark: Bool { scheme == .dark }

    var text: Color { dark ? Color(white: 0.925) : Color(white: 0.098) }
    var secondary: Color { dark ? Color(white: 0.604) : Color(white: 0.4) }
    var canvas: Color { dark ? Color(white: 0.102) : .white }
    /// A card's fill under its material: a step above the canvas in dark mode, so it lifts off a dark page.
    var card: Color { dark ? Color(white: 0.16) : .white }
    var hairline: Color { (dark ? Color.white : Color.black).opacity(dark ? 0.14 : 0.1) }
    var hover: Color { (dark ? Color.white : Color.black).opacity(0.09) }
    var pressed: Color { (dark ? Color.white : Color.black).opacity(0.14) }
    var destructive: Color { dark ? Color(red: 1, green: 0.42, blue: 0.4) : Color(red: 0.84, green: 0.2, blue: 0.18) }

    /// The marker amber, solid: the open thread's marker and the bar beside a quote.
    static let amber = Color(.sRGB, red: 0.98, green: 0.74, blue: 0.14)
    /// What's drawn on the amber.
    static let onAmber = Color(.sRGB, red: 0.2, green: 0.14, blue: 0)
    /// The amber as a glyph on a marker: deeper on light chrome so it holds against white.
    var amberGlyph: Color { dark ? Self.amber : Color(.sRGB, red: 0.82, green: 0.56, blue: 0.02) }

    /// The passage highlight behind commented text. At rest it's a wash the text reads through on any page; the open
    /// thread's is about twice as strong. Resolved threads have none.
    static func highlight(active: Bool, onDarkPage: Bool = false) -> Color {
        if onDarkPage {
            return Color(.sRGB, red: 1, green: 0.8, blue: 0.3, opacity: active ? 0.42 : 0.2)
        }
        return Color(.sRGB, red: 1, green: 0.78, blue: 0.16, opacity: active ? 0.5 : 0.24)
    }

    /// The line under the open thread's passage.
    static func highlightUnderline(onDarkPage: Bool = false) -> Color {
        onDarkPage ? Color(.sRGB, red: 1, green: 0.8, blue: 0.3, opacity: 0.9) : Color(.sRGB, red: 0.9, green: 0.62, blue: 0.02, opacity: 0.95)
    }
}

extension AttributedString {
    /// Marks `range` as a commented passage: the wash, and a line under it when its thread is open.
    mutating func markDocComment(_ range: Range<AttributedString.Index>, active: Bool, onDarkPage: Bool = false) {
        self[range].backgroundColor = DocCommentInk.highlight(active: active, onDarkPage: onDarkPage)
        if active {
            self[range].underlineStyle = Text.LineStyle(pattern: .solid, color: DocCommentInk.highlightUnderline(onDarkPage: onDarkPage))
        }
    }
}

/// The wash behind a block commented on whole (a chart, a table, a formula, or a paragraph with nothing selected):
/// put it behind the block, 6 points larger on every side.
struct DocCommentBlockHighlight: View {
    var active = false
    var onDarkPage = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        shape
            .fill(DocCommentInk.highlight(active: active, onDarkPage: onDarkPage).opacity(active ? 0.7 : 0.6))
            .overlay(alignment: .leading) {
                // The open thread's block gets the underline's color as a bar on its leading edge.
                if active {
                    Rectangle().fill(DocCommentInk.highlightUnderline(onDarkPage: onDarkPage)).frame(width: 2.5)
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
            .animation(DocCommentMotion.quick, value: active)
    }
}

// MARK: - Placement and motion

/// Where the floating pieces go. Everything is in the page content's coordinates, so it scrolls with the text.
enum DocCommentFloat {
    /// From one marker to the next when a passage has several threads.
    static let markerStep: CGFloat = 28
    /// Between the text column's edge and the markers.
    static let markerGap: CGFloat = 8

    /// The top-left of a passage's marker (or of the comment button, which takes the next free slot): in the
    /// margin just past the text column's trailing edge, level with the passage's first line.
    static func marker(passage: CGRect, column: CGRect, index: Int = 0) -> CGPoint {
        CGPoint(x: column.maxX + markerGap, y: passage.minY + CGFloat(index) * markerStep)
    }

    /// The top-left of a card on the Mac. With room in the margin past the markers it sits there, its top level
    /// with its marker, and covers no text. Without (the usual case in the side panel) it hangs under the passage,
    /// its trailing edge on the column's, so the passage it's about stays readable however tall it is (or grows);
    /// near the page's end it goes above the passage. It never covers the passage.
    static func card(passage: CGRect, column: CGRect, container: CGSize, card: CGSize, markerIndex: Int = 0) -> CGPoint {
        let edge: CGFloat = 10, gap: CGFloat = 8
        let markerY = passage.minY + CGFloat(markerIndex) * markerStep
        let marginX = column.maxX + markerGap + 24 + 8
        if container.width - marginX >= card.width + edge {
            return CGPoint(x: marginX, y: clamp(markerY - 4, edge, container.height - card.height - edge))
        }
        let x = clamp(column.maxX - card.width, edge, container.width - card.width - edge)
        let below = passage.maxY + gap
        let above = passage.minY - gap - card.height
        if below + card.height > container.height - edge, above >= edge { return CGPoint(x: x, y: above) }
        return CGPoint(x: x, y: max(edge, below))
    }

    /// The frame of a card on iPhone: the page's width less 10 points a side, under the passage when it fits in
    /// what's visible (above the keyboard), else above it; when neither fits (a passage taller than the view), under
    /// it all the same, so the passage is never covered.
    /// `visible` is the visible part of the page in the same coordinates as `passage`.
    static func touchCard(passage: CGRect, visible: CGRect, cardHeight: CGFloat) -> CGRect {
        let side: CGFloat = 10
        let width = min(visible.width - side * 2, 420)
        let x = visible.midX - width / 2
        var y = passage.maxY + 10
        if y + cardHeight > visible.maxY - side {
            let above = passage.minY - 10 - cardHeight
            if above >= visible.minY + side { y = above }
        }
        return CGRect(x: x, y: y, width: width, height: cardHeight)
    }

    private static func clamp(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(v, max(low, high))) }
}

extension AnyTransition {
    /// How a card arrives: it grows a little out of its marker (the unit point nearest it) as it fades in, and
    /// leaves by fading. Pair with `.animation(DocCommentMotion.card, value:)` on what's open.
    static func docCommentCard(from anchor: UnitPoint = .topTrailing) -> AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.94, anchor: anchor).combined(with: .opacity),
                    removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    /// How the comment button and the markers come and go.
    static var docCommentMarker: AnyTransition { .scale(scale: 0.6).combined(with: .opacity) }
}

enum DocCommentMotion {
    /// A card opening or moving.
    static let card = Animation.spring(response: 0.26, dampingFraction: 0.86)
    /// Hover and pressed states, and the comment button moving from block to block with the pointer.
    static let quick = Animation.easeOut(duration: 0.12)
    /// How long the pointer rests on a passage before the comment button shows, so it doesn't flicker past
    /// every paragraph while reading.
    static let hoverDelay: Duration = .milliseconds(120)
}

// MARK: - The surface

/// The floating surface: the Search palette's (material over a little canvas, a hairline, a shadow), smaller and
/// lighter. One soft shadow for lift and one tight one for the edge, so it reads on a white page and on a dark one.
private struct DocCommentSurface<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentSnapshot) private var snapshot
    let shape: S
    var lift: CGFloat = 1

    func body(content: Content) -> some View {
        let ink = DocCommentInk(scheme)
        content
            .background(ink.card.opacity(snapshot ? 1 : 0.6), in: shape)
            .background(snapshot ? AnyShapeStyle(ink.card) : AnyShapeStyle(.regularMaterial), in: shape)
            .overlay(shape.strokeBorder(ink.hairline, lineWidth: scheme == .dark ? 1 : 0.5))
            .shadow(color: .black.opacity((scheme == .dark ? 0.5 : 0.16) * min(lift * 1.4, 1)), radius: 16 * lift, y: 7 * lift)
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.08), radius: 1.5, y: 0.5)
    }
}

private extension View {
    func docCommentSurface<S: InsettableShape>(_ shape: S, lift: CGFloat = 1) -> some View {
        modifier(DocCommentSurface(shape: shape, lift: lift))
    }
}

// MARK: - The comment button

/// The button that starts a comment, in the margin's next free marker slot: a quiet disc with a plus bubble beside
/// the block the pointer rests on, and a solid one (the text color, like Comment in the composer) beside a text
/// selection, where a click comments on just the selected words.
struct DocCommentAddButton: View {
    let selection: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @State private var hovering = false

    var body: some View {
        let ink = DocCommentInk(scheme)
        Button(action: action) {
            Group {
                if selection {
                    glyph.foregroundStyle(ink.canvas)
                        .frame(width: metrics.pinSize, height: metrics.pinSize)
                        .background(ink.text, in: Circle())
                        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.2), radius: 5, y: 2)
                } else {
                    glyph.foregroundStyle(hovering ? ink.text : ink.secondary)
                        .frame(width: metrics.pinSize, height: metrics.pinSize)
                        .docCommentSurface(Circle(), lift: hovering ? 0.45 : 0.3)
                }
            }
            .scaleEffect(hovering ? 1.08 : 1)
            .frame(width: DocCommentStyle.markerSize, height: DocCommentStyle.markerSize)
            .contentShape(Circle().inset(by: -metrics.pinReach))
        }
        .buttonStyle(DocCommentPressStyle())
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(DocCommentMotion.quick, value: hovering)
        .help(selection ? "Comment on the selected text" : "Add a comment")
        .accessibilityLabel(selection ? "Comment on the selected text" : "Add a comment")
        .uiTestID(selection ? "document.comment.selection" : "document.comment.add")
    }

    private var glyph: some View {
        Image(systemName: "plus.bubble").font(.system(size: metrics.pinSize * 0.46, weight: .medium))
    }
}

// MARK: - The marker

/// A thread's collapsed marker in the margin beside its passage. At rest it's a small disc of the card's material
/// with an amber bubble (or the thread's count of comments once it has replies); a dot says the model's reply is
/// unread. The open thread's fills with the amber, as its passage's highlight strengthens. A resolved thread's is a
/// faint checkmark; a detached thread's has a dashed edge.
struct DocCommentPin: View {
    var state: DocCommentState = .open
    /// Comments in the thread: shown from 2 up.
    var count = 1
    /// The model's reply is waiting to be read.
    var hasUnreadReply = false
    /// Its card is open.
    var isActive = false
    /// The first comment, for the tooltip and VoiceOver.
    var preview: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @State private var hovering = false

    var body: some View {
        let ink = DocCommentInk(scheme)
        Button(action: action) {
            disc(ink)
                .frame(width: metrics.pinSize, height: metrics.pinSize)
                .overlay(alignment: .topTrailing) {
                    if hasUnreadReply && !isActive && state != .resolved {
                        Circle().fill(Color.accentColor)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(ink.card, lineWidth: 1.5))
                            .offset(x: 1.5, y: -1.5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .scaleEffect(hovering && !isActive ? 1.08 : 1)
                .opacity(state == .resolved && !isActive && !hovering ? 0.62 : 1)
                .frame(width: DocCommentStyle.markerSize, height: DocCommentStyle.markerSize)
                .contentShape(Circle().inset(by: -metrics.pinReach))
        }
        .buttonStyle(DocCommentPressStyle())
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(DocCommentMotion.quick, value: hovering)
        .animation(DocCommentMotion.quick, value: isActive)
        .help(preview ?? "Comment")
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder private func disc(_ ink: DocCommentInk) -> some View {
        let glyph = metrics.pinSize * 0.44
        if isActive {
            content(glyph: glyph, color: DocCommentInk.onAmber, ink: ink)
                .frame(width: metrics.pinSize, height: metrics.pinSize)
                .background(DocCommentInk.amber, in: Circle())
                .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.18), radius: 4, y: 2)
        } else if state == .detached {
            content(glyph: glyph, color: ink.secondary, ink: ink)
                .frame(width: metrics.pinSize, height: metrics.pinSize)
                .background(ink.card.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(ink.secondary.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5])))
        } else {
            content(glyph: glyph, color: state == .resolved ? ink.secondary : ink.amberGlyph, ink: ink)
                .frame(width: metrics.pinSize, height: metrics.pinSize)
                .docCommentSurface(Circle(), lift: state == .resolved ? 0.15 : (hovering ? 0.45 : 0.3))
        }
    }

    @ViewBuilder private func content(glyph: CGFloat, color: Color, ink: DocCommentInk) -> some View {
        if state == .resolved {
            Image(systemName: "checkmark").font(.system(size: glyph, weight: .semibold)).foregroundStyle(color)
        } else if count > 1 {
            Text(count > 9 ? "9+" : "\(count)")
                .font(.system(size: metrics.pinSize * 0.46, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(isActive ? color : (state == .detached ? ink.secondary : ink.text))
        } else {
            Image(systemName: "text.bubble.fill").font(.system(size: glyph)).foregroundStyle(color)
        }
    }

    private var label: String {
        var parts = [count == 1 ? "Comment" : "\(count) comments"]
        if state == .resolved { parts.append("resolved") }
        if state == .detached { parts.append("its text is no longer in the document") }
        if hasUnreadReply { parts.append("new reply") }
        if let preview { parts.append(preview) }
        return parts.joined(separator: ", ")
    }
}

/// The marker of a thread in the margin, from the thread: its count, its state, and a dot when the model replied
/// last.
struct DocCommentMarker: View {
    let thread: DocCommentThread
    let active: Bool
    /// Its text is no longer in the document (for a marker drawn per detached thread; the page gathers them under
    /// DocDetachedComments instead).
    var detached = false
    let action: () -> Void

    var body: some View {
        DocCommentPin(state: thread.resolved ? .resolved : (detached ? .detached : .open),
                      count: thread.comments.count,
                      hasUnreadReply: thread.comments.last?.author.isModel == true,
                      isActive: active,
                      preview: thread.comments.first?.text,
                      action: action)
            .uiTestID("document.comment.marker")
    }
}

/// How many threads have lost their passage, as a small dashed capsule; a click lists their cards under it.
struct DocCommentDetachedPill: View {
    let count: Int
    var isOpen = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @State private var hovering = false

    var body: some View {
        let ink = DocCommentInk(scheme)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "text.bubble").font(.system(size: metrics.metaSize, weight: .medium))
                Text("\(count) detached").font(.system(size: metrics.metaSize + 0.5, weight: .medium))
            }
            .foregroundStyle(isOpen || hovering ? ink.text : ink.secondary)
            .padding(.horizontal, 9)
            .frame(height: metrics.pinSize)
            .background(isOpen || hovering ? ink.hover : .clear, in: Capsule())
            .background(ink.card.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(ink.secondary.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2.5])))
            .contentShape(Capsule())
        }
        .buttonStyle(DocCommentPressStyle())
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(DocCommentMotion.quick, value: hovering)
        .help("Comments whose text is no longer in the document")
        .accessibilityLabel("\(count) detached comments")
    }
}

// MARK: - The composer

/// The card a new comment is written in, anchored to its passage: the passage quoted, a plain field, and Send to
/// Linda beside Comment. Return posts the comment, Command-Return posts it and sends it to the model, Shift-Return
/// breaks the line, Esc cancels.
struct DocCommentComposerCard: View {
    /// The passage commented on, as the page shows it.
    let quote: String
    @Binding var text: String
    /// Takes the keyboard when it appears.
    var autofocus = true
    let onComment: () -> Void
    let onSendToModel: () -> Void
    let onCancel: () -> Void

    @Environment(\.docCommentMetrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.padding - 4) {
            HStack(alignment: .top, spacing: 2) {
                DocCommentQuoteLine(quote: quote, lines: 1)
                    .padding(.top, (metrics.iconTarget - metrics.quoteSize * 1.25) / 2)
                Spacer(minLength: 6)
                DocCommentIconButton(symbol: "xmark", help: "Cancel", action: onCancel)
            }
            .padding(.trailing, -5)
            .padding(.top, -4)
            DocCommentInput(text: $text, placeholder: "Add a comment…", primary: "Comment", autofocus: autofocus,
                            sendsWhenEmpty: false, onPrimary: onComment, onSendToModel: onSendToModel, onCancel: onCancel)
        }
        .padding(metrics.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .docCommentSurface(RoundedRectangle(cornerRadius: metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New comment")
    }
}

/// The card a new comment is written in, beside its passage, adding to the store.
struct DocCommentComposer: View {
    let context: DocCommentsContext
    @Bindable var ui: DocCommentsUI
    let draft: DocCommentDraft

    var body: some View {
        DocCommentComposerCard(quote: draft.anchor.quote, text: $ui.text,
                               onComment: { post(send: false) }, onSendToModel: { post(send: true) },
                               onCancel: { ui.close() })
            .uiTestID("document.comment.composer")
    }

    private func post(send: Bool) {
        let text = ui.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let thread = context.store.add(documentId: context.documentId, anchor: draft.anchor, text: text)
        ui.close()
        if send {
            // The thread stays open, showing it went.
            ui.open(thread.id)
            Task { await context.store.send(thread.id, documentTitle: context.documentTitle) }
        }
    }
}

// MARK: - The thread

/// A thread's open card: its passage, the comments and replies (the model's under the model's name), one line on
/// what the model is doing, and a reply field with Send to Linda and Reply. Resolve and Delete are quiet icons in
/// the corner. A resolved thread reads dimmed with Reopen in place of the field; a detached one says its text is
/// gone and strikes the quote. Esc in the field closes it (`onClose`).
struct DocCommentThreadPanel: View {
    let quote: String
    let entries: [DocCommentEntry]
    var state: DocCommentState = .open
    var activity: DocCommentActivity = .idle
    @Binding var reply: String
    /// Leaves out the reply field: one of several cards in a list.
    var showsReplyField = true
    var autofocus = false
    /// What "2m" and "now" are counted from.
    var now = Date()
    let onReply: () -> Void
    /// Sends the thread to the model, with the reply being typed (if any) posted first.
    let onSendToModel: () -> Void
    /// Resolves an open thread, reopens a resolved one.
    let onResolve: () -> Void
    let onDelete: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @Environment(\.docCommentSnapshot) private var snapshot
    @State private var listHeight: CGFloat = 0

    var body: some View {
        let ink = DocCommentInk(scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                DocCommentQuoteLine(quote: quote, detached: state == .detached)
                    .padding(.top, (metrics.iconTarget - metrics.quoteSize * 1.25) / 2)
                Spacer(minLength: 6)
                if state != .resolved {
                    DocCommentIconButton(symbol: "checkmark.circle", help: "Resolve", action: onResolve)
                        .uiTestID("document.comment.resolve")
                }
                DocCommentIconButton(symbol: "trash", help: "Delete the thread", destructive: true, action: onDelete)
                    .uiTestID("document.comment.delete")
            }
            .padding(.leading, metrics.padding)
            .padding(.trailing, metrics.padding - 5)
            .padding(.top, metrics.padding - 4)

            comments(ink)

            if state == .resolved {
                Rectangle().fill(ink.hairline).frame(height: 1)
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: metrics.nameSize))
                    Text("Resolved").font(.system(size: metrics.nameSize, weight: .medium))
                    Spacer(minLength: 8)
                    Button("Reopen", action: onResolve)
                        .buttonStyle(DocCommentQuietButtonStyle())
                        .uiTestID("document.comment.reopen")
                }
                .foregroundStyle(ink.secondary)
                .padding(.leading, metrics.padding)
                .padding(.trailing, metrics.padding - 4)
                .padding(.vertical, 7)
            } else if showsReplyField {
                Rectangle().fill(ink.hairline).frame(height: 1)
                DocCommentInput(text: $reply, placeholder: "Reply…", primary: "Reply", autofocus: autofocus,
                                sendsWhenEmpty: true, onPrimary: onReply, onSendToModel: onSendToModel, onCancel: onClose)
                    .padding(.horizontal, metrics.padding)
                    .padding(.top, metrics.padding - 2)
                    .padding(.bottom, metrics.padding - 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .docCommentSurface(RoundedRectangle(cornerRadius: metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comment thread")
    }

    @ViewBuilder private func comments(_ ink: DocCommentInk) -> some View {
        let list = VStack(alignment: .leading, spacing: metrics.padding) {
            ForEach(entries) { entry in
                DocCommentEntryRow(entry: entry, now: now)
            }
            activityLine(ink)
        }
        .padding(.horizontal, metrics.padding)
        .padding(.top, metrics.padding - 2)
        .padding(.bottom, metrics.padding)
        .opacity(state == .resolved ? 0.6 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)

        // Short threads size to their comments; long ones scroll, the newest in view.
        if snapshot {
            list
        } else {
            ScrollView { list.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 } }
                .defaultScrollAnchor(.bottom)
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(max(listHeight, 1), metrics.threadMaxHeight))
        }
    }

    @ViewBuilder private func activityLine(_ ink: DocCommentInk) -> some View {
        switch activity {
        case .idle:
            EmptyView()
        case .sent(let date):
            Label {
                Text("Sent to Linda · \(date.formatted(date: .omitted, time: .shortened))")
            } icon: {
                Image(systemName: "paperplane")
            }
            .labelStyle(DocCommentTightLabelStyle())
            .font(.system(size: metrics.metaSize))
            .foregroundStyle(ink.secondary)
            .uiTestID("document.comment.sent")
        case .replying(let model):
            Label {
                Text("\(model) is replying")
            } icon: {
                Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative.dimInactiveLayers)
            }
            .labelStyle(DocCommentTightLabelStyle())
            .font(.system(size: metrics.metaSize))
            .foregroundStyle(ink.secondary)
        }
    }
}

/// A thread's card, from the store: its passage, its comments and the model's replies, a reply field, and Resolve,
/// Delete and Send to Linda.
struct DocCommentThreadCard: View {
    let context: DocCommentsContext
    @Bindable var ui: DocCommentsUI
    let thread: DocCommentThread
    let detached: Bool
    /// In the detached list several cards show at once, without a field.
    var compact = false
    /// The name of the model writing a reply to this thread now, for "… is replying".
    var replying: String? = nil

    var body: some View {
        DocCommentThreadPanel(
            quote: thread.anchor.quote,
            entries: thread.comments.map(Self.entry),
            state: thread.resolved ? .resolved : (detached ? .detached : .open),
            activity: activity,
            reply: $ui.text,
            showsReplyField: !compact,
            onReply: { reply(send: false) },
            onSendToModel: { reply(send: true) },
            onResolve: {
                if thread.resolved {
                    context.store.setResolved(thread.id, false)
                } else {
                    context.store.setResolved(thread.id, true)
                    ui.close()
                }
            },
            onDelete: {
                context.store.delete(thread.id)
                ui.close()
            },
            onClose: { ui.close() })
            .uiTestID("document.comment.card")
    }

    private static func entry(_ comment: DocComment) -> DocCommentEntry {
        let author: DocCommentEntry.Author
        switch comment.author {
        case .person: author = .person
        case .model(let name): author = .model(name)
        }
        return DocCommentEntry(id: comment.id, author: author, text: comment.text,
                               date: Date(timeIntervalSince1970: comment.date))
    }

    /// "… is replying" while the model writes; "Sent to Linda" from the send until the model's reply lands.
    private var activity: DocCommentActivity {
        if let replying { return .replying(replying) }
        if let sent = thread.sent, !(thread.comments.last.map { $0.author.isModel && $0.date >= sent } ?? false) {
            return .sent(Date(timeIntervalSince1970: sent))
        }
        return .idle
    }

    private func reply(send: Bool) {
        let text = ui.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { try? context.store.reply(threadID: thread.id, text: text, author: .person) }
        ui.text = ""
        if send { Task { await context.store.send(thread.id, documentTitle: context.documentTitle) } }
    }
}

/// The threads whose text is gone: a small dashed capsule at the top of the page, opening their cards.
struct DocDetachedComments: View {
    let context: DocCommentsContext
    let ui: DocCommentsUI
    let threads: [DocCommentThread]

    @Environment(\.docCommentMetrics) private var metrics

    var body: some View {
        if !threads.isEmpty {
            VStack(alignment: .trailing, spacing: 8) {
                DocCommentDetachedPill(count: threads.count, isOpen: ui.showsDetached) {
                    if ui.showsDetached { ui.close() } else { ui.close(); ui.showsDetached = true }
                }
                .uiTestID("document.comments.detached")
                if ui.showsDetached {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(threads) { thread in
                                DocCommentThreadCard(context: context, ui: ui, thread: thread, detached: true, compact: true)
                            }
                        }
                        // Room for the cards' shadows inside the scroll view's clip.
                        .padding(18)
                    }
                    .frame(width: min(metrics.cardWidth, 320) + 36)
                    .frame(maxHeight: 420)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(-18)
                    .transition(.docCommentCard(from: .topTrailing))
                }
            }
            .animation(DocCommentMotion.card, value: ui.showsDetached)
            .padding(.top, 10)
            .padding(.trailing, 12)
        }
    }
}

// MARK: - Parts

/// The passage a card is about, small and secondary behind a bar of the highlight's amber.
private struct DocCommentQuoteLine: View {
    let quote: String
    var detached = false
    var lines = 2

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics

    var body: some View {
        let ink = DocCommentInk(scheme)
        VStack(alignment: .leading, spacing: 3) {
            if detached {
                Text("No longer in the document")
                    .font(.system(size: metrics.metaSize, weight: .medium))
                    .foregroundStyle(ink.secondary)
            }
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                    .fill(detached ? ink.secondary.opacity(0.4) : DocCommentInk.amber)
                    .frame(width: 2.5)
                Text(quote.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: metrics.quoteSize))
                    .foregroundStyle(ink.secondary)
                    .strikethrough(detached, color: ink.secondary.opacity(0.6))
                    .lineLimit(lines)
                    .truncationMode(.tail)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(detached ? "On text no longer in the document: \(quote)" : "On: \(quote)")
    }
}

/// One comment: who (You, or the model's name behind a sparkle) and when on one line, then what.
private struct DocCommentEntryRow: View {
    let entry: DocCommentEntry
    let now: Date

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics

    var body: some View {
        let ink = DocCommentInk(scheme)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                switch entry.author {
                case .person:
                    Text("You").font(.system(size: metrics.nameSize, weight: .semibold)).foregroundStyle(ink.text)
                case .model(let name):
                    Image(systemName: "sparkle")
                        .font(.system(size: metrics.nameSize - 2, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(name).font(.system(size: metrics.nameSize, weight: .semibold)).foregroundStyle(ink.text)
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(Self.age(entry.date, now: now))
                    .font(.system(size: metrics.metaSize)).foregroundStyle(ink.secondary)
                    .lineLimit(1).layoutPriority(1)
            }
            Text(entry.text)
                .font(.system(size: metrics.bodySize))
                .lineSpacing(metrics.bodySize * 0.18)
                .foregroundStyle(ink.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// "now", "5m", "2h", "3d", then the day.
    static func age(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400))d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// The field a comment or reply is typed in, plain like the Search palette's (no box: the card is the box), over
/// Send to Linda and the button that posts.
private struct DocCommentInput: View {
    @Binding var text: String
    let placeholder: String
    let primary: String
    let autofocus: Bool
    /// Send to Linda works with nothing typed (a thread can be sent as it stands).
    let sendsWhenEmpty: Bool
    let onPrimary: () -> Void
    let onSendToModel: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @Environment(\.docCommentSnapshot) private var snapshot
    @FocusState private var focused: Bool

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let ink = DocCommentInk(scheme)
        VStack(alignment: .leading, spacing: metrics.padding - 4) {
            field(ink)
            HStack(spacing: 6) {
                Button(action: onSendToModel) {
                    Label("Send to Linda", systemImage: "paperplane")
                }
                .buttonStyle(DocCommentQuietButtonStyle())
                .disabled(empty && !sendsWhenEmpty)
                .help("Post it and send the thread to Linda's model in the chat (⌘Return)")
                .uiTestID("document.comment.send")
                // The quiet button's own inset: its label lines up with the field's text.
                .padding(.leading, -8)
                Spacer(minLength: 4)
                Button(primary, action: onPrimary)
                    .buttonStyle(DocCommentPrimaryButtonStyle())
                    .disabled(empty)
                    .help("\(primary) (Return)")
                    .uiTestID("document.comment.post")
            }
        }
        .task {
            guard autofocus, !snapshot else { return }
            // After the card's arrival, so the caret doesn't land mid-transition.
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    @ViewBuilder private func field(_ ink: DocCommentInk) -> some View {
        if snapshot {
            Text(empty ? placeholder : text)
                .font(.system(size: metrics.bodySize + 1))
                .foregroundStyle(empty ? ink.secondary.opacity(0.7) : ink.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: metrics.bodySize + 1))
                .foregroundStyle(ink.text)
                .lineLimit(1...6)
                .focused($focused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                    if press.modifiers.contains(.command) {
                        if !empty || sendsWhenEmpty { onSendToModel() }
                    } else if !empty {
                        onPrimary()
                    }
                    return .handled
                }
                .onKeyPress(.escape) { onCancel(); return .handled }
                .uiTestID("document.comment.field")
        }
    }
}

/// A small icon button in a card's corner: no fill until the pointer is on it.
private struct DocCommentIconButton: View {
    let symbol: String
    let help: String
    var destructive = false
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.docCommentMetrics) private var metrics
    @State private var hovering = false

    var body: some View {
        let ink = DocCommentInk(scheme)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: metrics.iconSize, weight: .regular))
                .foregroundStyle(hovering ? (destructive ? ink.destructive : ink.text) : ink.secondary)
                .frame(width: metrics.iconTarget, height: metrics.iconTarget)
                .background(hovering ? (destructive ? ink.destructive.opacity(0.12) : ink.hover) : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(DocCommentPressStyle())
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(DocCommentMotion.quick, value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// An icon tight against its text.
private struct DocCommentTightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}

/// Pressed: a little smaller and dimmer.
private struct DocCommentPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(DocCommentMotion.quick, value: configuration.isPressed)
    }
}

/// Comment and Reply: a capsule in the text color, the one solid thing on the card.
private struct DocCommentPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.colorScheme) private var scheme
        @Environment(\.docCommentMetrics) private var metrics
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let ink = DocCommentInk(scheme)
            configuration.label
                .font(.system(size: metrics.nameSize, weight: .semibold))
                .foregroundStyle(ink.card)
                .padding(.horizontal, metrics.controlHeight * 0.46)
                .frame(height: metrics.controlHeight)
                .background(ink.text.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.22), in: Capsule())
                .contentShape(Capsule())
                .animation(DocCommentMotion.quick, value: enabled)
        }
    }
}

/// Send to Linda and Reopen: words with no fill until hovered, like the Search palette's type chips.
private struct DocCommentQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.colorScheme) private var scheme
        @Environment(\.docCommentMetrics) private var metrics
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let ink = DocCommentInk(scheme)
            configuration.label
                .labelStyle(DocCommentTightLabelStyle())
                .font(.system(size: metrics.nameSize, weight: .medium))
                .foregroundStyle(ink.text.opacity(enabled ? 1 : 0.35))
                .padding(.horizontal, 8)
                .frame(height: metrics.controlHeight)
                .background(configuration.isPressed ? ink.pressed : (hovering && enabled ? ink.hover : .clear),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(DocCommentMotion.quick, value: hovering)
        }
    }
}

// MARK: - iPhone's edit menu

#if canImport(UIKit)
import UIKit

/// The Comment entry of the text edit menu on iPhone (beside Copy and Look Up when text is selected): return
/// `menu(suggested:_:)` from `textView(_:editMenuForTextIn:suggestedActions:)`, or add `action` to a block's
/// long-press menu.
enum DocCommentEditMenu {
    static let title = "Comment"
    static let symbol = "plus.bubble"

    static func action(_ handler: @escaping () -> Void) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol)) { _ in handler() }
    }

    /// The suggested actions with Comment first, so it shows without paging the menu.
    static func menu(suggested: [UIMenuElement], _ handler: @escaping () -> Void) -> UIMenu {
        UIMenu(children: [action(handler)] + suggested)
    }
}
#endif

// MARK: - Previews

enum DocCommentSamples {
    static let now = Date(timeIntervalSince1970: 1_797_500_000)
    static let quote = "the pilot cut onboarding time from eleven days to four"
    static let model = "claude-sonnet-4.5"
    static let thread: [DocCommentEntry] = [
        DocCommentEntry(id: "1", author: .person, text: "Is this the median or the mean? The appendix says six days.",
                        date: now.addingTimeInterval(-14 * 60)),
        DocCommentEntry(id: "2", author: .model(model),
                        text: "The median, across the 38 pilot accounts. The appendix's six days is the mean, pulled up by two enterprise accounts. I can write “a median of four days” here so the two agree.",
                        date: now.addingTimeInterval(-13 * 60)),
        DocCommentEntry(id: "3", author: .person, text: "Yes, do that.", date: now.addingTimeInterval(-40)),
    ]
}

#Preview("Composer") {
    @Previewable @State var text = ""
    DocCommentComposerCard(quote: DocCommentSamples.quote, text: $text, onComment: {}, onSendToModel: {}, onCancel: {})
        .frame(width: 320)
        .padding(40)
}

#Preview("Thread") {
    @Previewable @State var reply = ""
    DocCommentThreadPanel(quote: DocCommentSamples.quote, entries: DocCommentSamples.thread,
                          activity: .replying(DocCommentSamples.model), reply: $reply, now: DocCommentSamples.now,
                          onReply: {}, onSendToModel: {}, onResolve: {}, onDelete: {}, onClose: {})
        .frame(width: 320)
        .padding(40)
}

#Preview("Resolved and detached") {
    @Previewable @State var reply = ""
    HStack(alignment: .top, spacing: 24) {
        DocCommentThreadPanel(quote: DocCommentSamples.quote, entries: Array(DocCommentSamples.thread.prefix(2)),
                              state: .resolved, reply: $reply, now: DocCommentSamples.now,
                              onReply: {}, onSendToModel: {}, onResolve: {}, onDelete: {}, onClose: {})
            .frame(width: 320)
        DocCommentThreadPanel(quote: DocCommentSamples.quote, entries: Array(DocCommentSamples.thread.prefix(1)),
                              state: .detached, reply: $reply, now: DocCommentSamples.now,
                              onReply: {}, onSendToModel: {}, onResolve: {}, onDelete: {}, onClose: {})
            .frame(width: 320)
    }
    .padding(40)
}

#Preview("Markers and buttons") {
    HStack(spacing: 14) {
        DocCommentAddButton(selection: false) {}
        DocCommentAddButton(selection: true) {}
        DocCommentPin(action: {})
        DocCommentPin(count: 3, hasUnreadReply: true, action: {})
        DocCommentPin(count: 3, isActive: true, action: {})
        DocCommentPin(state: .resolved, action: {})
        DocCommentPin(state: .detached, action: {})
        DocCommentDetachedPill(count: 2) {}
    }
    .padding(40)
}

#Preview("iPhone card") {
    @Previewable @State var reply = ""
    DocCommentThreadPanel(quote: DocCommentSamples.quote, entries: DocCommentSamples.thread, reply: $reply,
                          now: DocCommentSamples.now, onReply: {}, onSendToModel: {}, onResolve: {}, onDelete: {}, onClose: {})
        .environment(\.docCommentMetrics, .touch)
        .frame(width: 373)
        .padding(20)
}
