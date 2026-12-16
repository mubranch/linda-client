//
//  Highlights.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import Foundation
import Observation

/// A passage marked in a reply. Open WebUI has no highlights of its own, so they stay on this device.
struct Highlight: Codable, Hashable {
    /// The marked text, as the reply's text view shows it.
    var text: String
    /// A little of the text just before it, so the same words elsewhere in the reply stay unmarked.
    var before: String
}

/// Highlights by reply id, kept in Application Support/highlights.json.
@MainActor @Observable
final class HighlightStore {
    static let shared = HighlightStore()

    private(set) var byMessage: [String: [Highlight]] = [:]
    private let file = AppPaths.support.appending(path: "highlights.json")

    private init() {
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: [Highlight]].self, from: data) {
            byMessage = saved
        }
    }

    func highlights(for messageId: String) -> [Highlight] { byMessage[messageId] ?? [] }

    func add(_ highlight: Highlight, to messageId: String) {
        guard !highlight.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var list = byMessage[messageId] ?? []
        guard !list.contains(highlight) else { return }
        list.append(highlight)
        byMessage[messageId] = list
        save()
    }

    func remove(_ highlights: [Highlight], from messageId: String) {
        guard var list = byMessage[messageId] else { return }
        list.removeAll { highlights.contains($0) }
        byMessage[messageId] = list.isEmpty ? nil : list
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(byMessage) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Where each highlight falls in a block of text: the first match whose preceding text fits.
    static func ranges(of highlights: [Highlight], in string: NSString) -> [(NSRange, Highlight)] {
        var out: [(NSRange, Highlight)] = []
        for highlight in highlights {
            var search = NSRange(location: 0, length: string.length)
            while search.length > 0 {
                let found = string.range(of: highlight.text, options: [], range: search)
                guard found.location != NSNotFound else { break }
                let start = max(0, found.location - (highlight.before as NSString).length)
                let preceding = string.substring(with: NSRange(location: start, length: found.location - start))
                if preceding == highlight.before {
                    out.append((found, highlight))
                    break
                }
                search = NSRange(location: found.location + 1, length: string.length - found.location - 1)
            }
        }
        return out
    }
}
