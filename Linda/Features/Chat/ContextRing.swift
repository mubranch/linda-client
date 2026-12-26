//
//  ContextRing.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// A small ring that fills as the conversation uses up the model's context window.
/// Hovering (or tapping, on iOS) shows a card with the numbers.
struct ContextRing: View {
    @Environment(Look.self) private var look
    let used: Int?
    let window: Int?
    /// Counted from the text because the server reported no usage.
    var estimated = false
    /// The numbers written out, as a row of the chat's settings.
    var asCard = false
    @State private var hovering = false
    @State private var showingCard = false

    private var fraction: Double? {
        guard let used, let window, window > 0 else { return nil }
        return min(1, Double(used) / Double(window))
    }

    private var tint: Color {
        let f = fraction ?? 0
        return f > 0.9 ? .red : f > 0.75 ? .orange : Palette.secondaryText
    }

    var body: some View {
        if asCard { numbers.uiTestContainer("chat.context") } else { compact }
    }

    @ViewBuilder private var compact: some View {
        #if os(macOS)
        // In the toolbar: a click shows the numbers in a popover.
        Button { showingCard.toggle() } label: { ring.frame(width: 14, height: 14).padding(.horizontal, 3) }
            .popover(isPresented: $showingCard, arrowEdge: .bottom) { numbers.padding(14).frame(width: 250, alignment: .leading) }
            .help("Context: " + summary)
            .accessibilityLabel("Context used")
            .accessibilityValue(summary)
            .uiTestID("chat.context")
        #else
        hoverRing
        #endif
    }

    private var ring: some View {
        let f = fraction ?? 0
        // A ring that fills: a faint track with a colored stroke over the used part, from twelve o'clock, clockwise.
        // No center and no slice.
        return ZStack {
            Circle().stroke(Palette.secondaryText.opacity(0.3), lineWidth: 2)
            Circle()
                .trim(from: 0, to: used == nil ? 0 : max(f, 0.03))
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy, value: f)
        }
    }

    private var hoverRing: some View {
        ring
        .padding(1)
        .frame(width: 14, height: 14)
        .padding(7)
        .background(Circle().fill(hovering ? Palette.hover : .clear))
        .contentShape(Circle())
        .onHover { inside in
            hovering = inside
            withAnimation(.easeOut(duration: 0.12)) { showingCard = inside }
        }
        .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { showingCard.toggle() } }
        .overlay(alignment: .bottomTrailing) {
            if showingCard {
                card
                    .offset(y: -34)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                    .allowsHitTesting(false)
            }
        }
        .zIndex(showingCard ? 10 : 0)
        .accessibilityElement()
        .accessibilityLabel("Context used")
        .accessibilityValue(summary)
    }

    private func fmt(_ n: Int) -> String { n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) }

    private var card: some View {
        numbers
        .padding(12)
        .frame(width: 230, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Palette.composerFill))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.composerBorder))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                // A row's title in the chat's settings is the text; the popover's own heading is a title.
                Text("Context window").textRole(asCard ? .text : .title)
                Spacer(minLength: 16)
                if let fraction { Text("\(Int((fraction * 100).rounded()))% used").textRole(.small).foregroundStyle(Palette.secondaryText) }
            }
            if let fraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.secondaryText.opacity(0.2))
                        Capsule().fill(tint).frame(width: max(4, geo.size.width * fraction))
                    }
                }
                .frame(height: 4)
            }
            Text(detail).textRole(.small).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette.text)
    }

    private var detail: String {
        switch (used, window) {
        case let (used?, window?) where estimated:
            return "About \(fmt(used)) of \(fmt(window)) tokens used (estimated; the model doesn't report usage)"
        case let (used?, nil) where estimated:
            return "About \(fmt(used)) tokens so far (estimated; the model doesn't report usage or its context size)."
        case let (used?, window?):
            return "\(fmt(used)) of \(fmt(window)) tokens used · \(fmt(max(0, window - used))) left"
        case let (used?, nil): return "\(fmt(used)) tokens so far. The model doesn't report its context size."
        case let (nil, window?): return "\(fmt(window)) tokens available. Usage shows after the first reply."
        default: return "Usage shows after the first reply."
        }
    }

    private var summary: String {
        if let fraction { return "\(Int((fraction * 100).rounded())) percent, \(detail)" }
        return detail
    }
}
