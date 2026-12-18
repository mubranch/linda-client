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
    @State private var hovering = false
    @State private var showingCard = false

    private var fraction: Double? {
        guard let used, let window, window > 0 else { return nil }
        return min(1, Double(used) / Double(window))
    }

    private var tint: Color {
        let f = fraction ?? 0
        return f > 0.9 ? .red : f > 0.75 ? .orange : look.accent
    }

    var body: some View {
        let f = fraction ?? 0
        // A filled slice inside a thin outline, like a pie chart, not a short arc on a gray track:
        // that is what an activity spinner looks like, and a nearly empty context read as one that
        // spun forever.
        ZStack {
            Circle().strokeBorder(Palette.secondaryText.opacity(0.45), lineWidth: 1.25)
            ContextSlice(fraction: used == nil ? 0 : max(f, 0.03))
                .fill(tint)
                .padding(2.5)
                .animation(.snappy, value: f)
        }
        .frame(width: 14, height: 14)
        .padding(7)
        .background(Circle().fill(Palette.text.opacity(hovering ? 0.07 : 0)))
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Context window").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 16)
                if let fraction { Text("\(Int((fraction * 100).rounded()))% used").font(.system(size: 12)).foregroundStyle(Palette.secondaryText) }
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
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 230, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.composerFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.composerBorder))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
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

/// The used part of the context as a pie slice from twelve o'clock, clockwise.
private struct ContextSlice: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard fraction > 0 else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        if fraction >= 1 { return Path(ellipseIn: rect) }
        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        path.closeSubpath()
        return path
    }
}
