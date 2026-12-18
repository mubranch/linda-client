//
//  MarkdownFileView.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI

/// A Markdown file as a page, in the app's reading type, at a comfortable measure.
/// Headings are sized by level, as in Reader, since a file is a document rather than a reply.
struct MarkdownFileView: View {
    @Environment(Look.self) private var appLook
    let text: String
    @State private var look: Look?

    var body: some View {
        ScrollView {
            MarkdownText(Self.body(of: text))
                .environment(look ?? appLook)
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
        }
        .onAppear {
            let copy = appLook.transient()
            copy.sizedHeadings = true
            look = copy
        }
    }

    /// The text without YAML front matter, which is metadata rather than part of the page.
    static func body(of text: String) -> String {
        // "\r\n" is one Character, which the "\n" searches below wouldn't find.
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard text.hasPrefix("---\n") else { return text }
        let rest = text.drop { $0 != "\n" }.dropFirst()
        guard let close = rest.range(of: "\n---") else { return text }
        let after = rest[close.upperBound...].drop { $0 != "\n" }
        return String(after).trimmingCharacters(in: .newlines)
    }
}
