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
    /// How much is showing, as a UTF-8 offset into `text` (cheap to turn back into an index); nil shows all of it.
    @State private var shown: Int?
    @State private var started = false

    init(_ text: String) { self.text = text }

    var body: some View {
        MarkdownText(visible)
            .onAppear {
                // Text already there when the reply comes into view shows at once; only new text is paced.
                if !started { started = true; shown = live && pace.base != nil ? text.utf8.count : nil }
            }
            .task(id: text.utf8.count) { await reveal() }
    }

    private var visible: String {
        guard let shown, shown < text.utf8.count else { return text }
        return String(text[..<text.utf8.index(text.startIndex, offsetBy: shown)])
    }

    private func reveal() async {
        guard let base = pace.base, let shown else { self.shown = nil; return }
        let text = text
        let tick = 1.0 / 30
        var index = text.utf8.index(text.startIndex, offsetBy: min(shown, text.utf8.count))
        // Characters still to show, counted once; each tick then only walks the characters it reveals.
        var backlog = text[index...].count
        while index < text.endIndex {
            let next = Self.step(text, from: index, backlog: backlog, base: base, tick: tick)
            backlog -= text[index..<next].count
            index = next
            self.shown = text.utf8.distance(from: text.startIndex, to: index)
            try? await Task.sleep(for: .seconds(tick))
            if Task.isCancelled { return }
        }
        if !live { self.shown = nil }
    }

    /// Where the next tick ends: about `speed × tick` characters on, at a word boundary so half
    /// words don't flicker in. A backlog speeds it up so it catches up within about a second.
    static func step(_ text: String, from index: String.Index, backlog: Int, base: Double, tick: Double) -> String.Index {
        let speed = max(base, Double(backlog) / 0.9)
        let count = max(1, Int((speed * tick).rounded()))
        var next = text.index(index, offsetBy: count, limitedBy: text.endIndex) ?? text.endIndex
        if next < text.endIndex, let end = text[next...].prefix(12).firstIndex(where: \.isWhitespace) {
            next = end
        }
        return next
    }
}
