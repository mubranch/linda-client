import SwiftUI

/// A document tool call in a reply, as the Claude app shows an artifact: a card with the document's kind,
/// title and what the call did, opening that version in the side panel. While the model writes, it says so.
struct DocumentCallCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let item: JSONValue
    let chat: ChatController
    /// The call's result, when it has one (the Linda Artifacts tool's says what it did or why it changed nothing).
    var result: String? = nil

    private var callId: String { item["call_id"]?.string ?? item["id"]?.string ?? "" }
    private var args: [String: PartialJSON.Field] { DocumentTool.fields(of: item) }
    private var operation: DocumentTool.Operation { DocumentTool.operation(of: item["name"]?.string ?? "") ?? .create }
    private var documentId: String? {
        guard args["id"]?.complete == true, let id = args["id"]?.value else { return nil }
        return DocumentTool.documentId(id, of: item)
    }

    var body: some View {
        // The document as of this call, from the chat's documents (it carries the person's later edits' place).
        let document = documentId.flatMap { id in chat.documents.first { $0.id == id } }
        let version = document?.versions.first { $0.matches(callId) }
        let streaming = version?.streaming ?? ReplyContent.runningStatuses.contains(item["status"]?.string ?? "")
        let kind = document?.kind ?? args["kind"].flatMap { DocumentKind(rawValue: $0.value) }
            ?? (operation == .createDeck || operation.rawValue.hasSuffix("_slide") || operation == .setNotes ? .slides : .document)
        // An edit names its document only by id: one this chat doesn't have (written elsewhere, or as a code
        // block) is shown by that id rather than as "Untitled".
        let title = version?.title ?? args["title"]?.value.nonEmpty ?? document?.title
            ?? documentId.map(Self.readable) ?? "Untitled"
        let isOpen = app.openDocument?.chat === chat && app.openDocument?.documentId == documentId
            && (app.openDocument?.versionId.map { version?.matches($0) == true } ?? (document?.latest.matches(callId) == true))

        Button {
            guard let documentId else { return }
            let isLatest = document?.latest.matches(callId) == true
            chat.openDocument(documentId, version: isLatest ? nil : version?.id ?? callId)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Palette.composerFill)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                    Image(systemName: kind.icon)
                        .font(.system(size: 15, weight: .light))
                        .foregroundStyle(Palette.secondaryText)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                    Text(subtitle(kind: kind, version: version, streaming: streaming))
                        .font(look.captionFont)
                        .foregroundStyle(version?.failure != nil || notApplied != nil ? Color.red : Palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if streaming { ProgressView().controlSize(.small) }
            }
            .padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle(inset: 0, cornerRadius: 12))
        .frame(maxWidth: 420, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(isOpen ? Palette.text.opacity(0.35) : Palette.hairline))
        .disabled(documentId == nil)
        .tip(isOpen ? "Open in the panel" : "Open \(kind.label.lowercased())")
        .uiTestID("document.card.\(callId)")
    }

    /// "seattle-rainfall" → "Seattle rainfall".
    nonisolated static func readable(_ id: String) -> String {
        let words = id.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Why the tool changed nothing, from its result ("Not applied: …").
    private var notApplied: String? {
        guard let result, version(of: result) == .unchanged, result.hasPrefix("Not applied") else { return nil }
        let text = ArtifactStore.readable(result).dropFirst("Not applied:".count).trimmingCharacters(in: .whitespaces)
        // The first sentence: the rest is the current text, for the model.
        let first = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        return first.prefix(1).uppercased() + first.dropFirst()
    }

    private func version(of result: String) -> ArtifactStore.Marker? { ArtifactStore.marker(in: result) }

    private func subtitle(kind: DocumentKind, version: DocumentVersion?, streaming: Bool) -> String {
        if let failure = version?.failure { return "Edit not applied · \(failure)" }
        if let notApplied { return "Not applied · \(notApplied)" }
        if !streaming, version == nil, operation == .edit, documentId != nil {
            return "Edit not applied · This chat has no document by that name"
        }
        if streaming { return operation.working(kind: kind) }
        let action: String
        let edits = item["_edits"]?.int ?? 1
        let filling = (operation == .replaceSection || operation == .insertSection)
            && !DocumentSections.pending(in: version?.content ?? "").isEmpty
        switch operation {
        case .create, .createDeck: action = kind.label
        case .rewrite: action = "Rewritten"
        default:
            if filling { action = edits > 1 ? "Wrote \(edits) sections, more to come" : "Wrote a section, more to come" }
            else { action = edits > 1 ? "Edited \(edits) times" : "Edited" }
        }
        guard let version else { return action }
        return "\(action) · Version \(version.number)"
    }
}
