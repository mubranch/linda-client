import Foundation

/// What a document the model writes in a chat is: a Markdown document, or a slide deck written as
/// Markdown with slides separated by a line of `---`.
enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case document
    case slides

    var label: String { self == .slides ? "Slides" : "Document" }
    var icon: String { self == .slides ? "rectangle.on.rectangle" : "doc.text" }
}
