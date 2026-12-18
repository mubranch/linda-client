//
//  SelectionActions.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI

/// What a reply's selectable text can do with a selection: mark it, or quote it in the composer.
/// Set on a reply only; the text views elsewhere keep the plain system text menu.
/// Equal by what the closures act on (the message, the composer) and the highlights, never the closures,
/// so a row's body building a new value doesn't invalidate every text view under it.
struct SelectionActions: Equatable {
    var messageId: String
    /// The object the closures write to (the composer); a different one is a different value.
    var target: ObjectIdentifier?
    var highlights: [Highlight]
    var reply: (String) -> Void
    var highlight: (Highlight) -> Void
    var removeHighlights: ([Highlight]) -> Void

    static func == (lhs: SelectionActions, rhs: SelectionActions) -> Bool {
        lhs.messageId == rhs.messageId && lhs.target == rhs.target && lhs.highlights == rhs.highlights
    }

    static let highlightColor = PlatformColorType.systemYellow.withAlphaComponent(0.32)

    /// The text a selection quotes: no citation pills, no stray space around it.
    static func quotable(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension EnvironmentValues {
    @Entry var selectionActions: SelectionActions? = nil
}

/// A selection in a reply's text view, as the floating actions need it.
struct TextSelection: Equatable {
    var text: String
    /// The selection's first line, in the text view's own coordinates.
    var rect: CGRect
    var highlight: Highlight
    /// Highlights the selection touches; the pill offers to clear them instead of adding one.
    var touching: [Highlight]
}

/// The pill that floats above selected reply text: Highlight and Reply.
struct SelectionPill: View {
    let selection: TextSelection
    let actions: SelectionActions
    let done: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            if selection.touching.isEmpty {
                Button {
                    actions.highlight(selection.highlight)
                    done()
                } label: {
                    Label("Highlight", systemImage: "highlighter")
                }
            } else {
                Button {
                    actions.removeHighlights(selection.touching)
                    done()
                } label: {
                    Label("Remove Highlight", systemImage: "eraser")
                }
            }
            Divider().frame(height: 16)
            Button {
                actions.reply(SelectionActions.quotable(selection.text))
                done()
            } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
        }
        .buttonStyle(PillActionStyle())
        .labelStyle(.titleAndIcon)
        .font(.system(size: 13, weight: .medium))
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
        .fixedSize()
    }

    /// A pill segment: primary text, a soft capsule fill on hover and press.
    private struct PillActionStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Segment(configuration: configuration) }

        private struct Segment: View {
            let configuration: Configuration
            @State private var hovering = false

            var body: some View {
                configuration.label
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(configuration.isPressed ? Palette.pressed : hovering ? Palette.hover : .clear, in: Capsule())
                    .contentShape(Capsule())
                    .onHover { hovering = $0 }
                    .animation(.easeOut(duration: 0.12), value: hovering)
            }
        }
    }
}
