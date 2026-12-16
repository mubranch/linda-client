import SwiftUI

/// How fast a reply's words appear while it streams.
enum StreamPace: String, CaseIterable, Identifiable {
    case calm, natural, quick, instant
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Characters a second when the reply keeps up; a backlog speeds it up so it never falls far behind.
    var base: Double? {
        switch self {
        case .calm: 45
        case .natural: 90
        case .quick: 180
        case .instant: nil
        }
    }
    static let key = "look.streamPace"
}

extension EnvironmentValues {
    /// True inside a reply that is still streaming.
    @Entry var replyLive = false
}

/// A reply's Markdown, revealed at a steady pace while it streams instead of in bursts as chunks arrive.
struct SmoothMarkdown: View {
    @Environment(\.replyLive) private var live
    @AppStorage(StreamPace.key) private var pace = StreamPace.natural
    let text: String
    /// How many characters are showing; nil shows all of it.
    @State private var shown: Int?
    @State private var started = false

    init(_ text: String) { self.text = text }

    var body: some View {
        MarkdownText(visible)
            .onAppear {
                // Text already there when the reply comes into view shows at once; only new text is paced.
                if !started { started = true; shown = live && pace.base != nil ? text.count : nil }
            }
            .task(id: text.count) { await reveal() }
    }

    private var visible: String {
        guard let shown, shown < text.count else { return text }
        return String(text.prefix(shown))
    }

    private func reveal() async {
        guard let base = pace.base, var count = shown else { shown = nil; return }
        let tick = 1.0 / 30
        while count < text.count {
            let backlog = Double(text.count - count)
            // Catch up within about a second when chunks arrive faster than the pace.
            let speed = max(base, backlog / 0.9)
            var next = min(text.count, count + max(1, Int((speed * tick).rounded())))
            // End on a word boundary so half words don't flicker in.
            if next < text.count, let end = text.dropFirst(next).prefix(12).firstIndex(where: \.isWhitespace) {
                next = text.distance(from: text.startIndex, to: end)
            }
            count = next
            shown = count
            try? await Task.sleep(for: .seconds(tick))
            if Task.isCancelled { return }
        }
        if !live { shown = nil }
    }
}
