import Foundation

/// One version of a document: what the model wrote with one tool call, or what the person saved
/// after editing it in the panel.
struct DocumentVersion: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case model(DocumentTool.Operation)
        case person
        /// Linda's own: an older Markdown deck turned into an HTML deck (HTMLDeckConvert).
        case converted
    }

    /// The tool call's id (a tag block's, or an old tool call's), the Linda Artifacts tool's stored version's
    /// (`av-…`), or the person's edit's id.
    var id: String
    /// Counted from 1, in the order the versions were made.
    var number: Int
    var title: String
    var content: String
    var source: Source
    /// The reply the call is in (nil for the person's edits).
    var messageId: String?
    /// The call is still being written.
    var streaming: Bool
    /// Why an edit couldn't be applied (its passage wasn't found); the content is then the version before it.
    var failure: String?
    var date: Date?
    /// The call that made it, when its id is the stored version's rather than the call's.
    var callId: String?

    var byPerson: Bool { source == .person }

    /// Whether `id` names this version: its own id or the call that made it.
    func matches(_ id: String) -> Bool { self.id == id || callId == id }
}

/// A document or slide deck the model made in a chat, with every version of it on the visible branch.
struct ChatDocument: Identifiable, Equatable, Sendable {
    /// The model's slug for it (`q3-report`), unique within the chat.
    let id: String
    var kind: DocumentKind
    var versions: [DocumentVersion]

    var latest: DocumentVersion { versions[versions.count - 1] }
    var title: String { latest.title }
    var isStreaming: Bool { versions.contains(where: \.streaming) }

    func version(_ id: String?) -> DocumentVersion {
        guard let id, let found = versions.first(where: { $0.matches(id) }) else { return latest }
        return found
    }
}

/// An edit the person saved in the panel. Kept in the chat on the server (`chat.linda_documents`), so it
/// syncs between devices and survives reloads; it follows the version it was made from.
struct PersonDocumentEdit: Codable, Equatable, Sendable {
    var id: String
    var documentId: String
    /// The version it was made from: a tool call's id, or another of the person's edits.
    var basedOn: String
    var title: String
    var content: String
    /// Seconds since 1970.
    var date: Double
    /// "converted" for Linda's own conversion of a Markdown deck to HTML; nil for the person's edit.
    var origin: String? = nil

    static let chatKey = "linda_documents"

    /// A new edit's id.
    static func newId() -> String { "edit-" + UUID().uuidString.lowercased() }

    static func list(from value: JSONValue?) -> [PersonDocumentEdit] {
        guard let items = value?.array else { return [] }
        return items.compactMap { item in
            guard let id = item["id"]?.string, let doc = item["documentId"]?.string,
                  let base = item["basedOn"]?.string, let content = item["content"]?.string else { return nil }
            return PersonDocumentEdit(id: id, documentId: doc, basedOn: base, title: item["title"]?.string ?? "",
                                      content: content, date: item["date"]?.double ?? 0, origin: item["origin"]?.string)
        }
    }

    var json: JSONValue {
        var object: [String: JSONValue] = ["id": .string(id), "documentId": .string(documentId), "basedOn": .string(basedOn),
                                           "title": .string(title), "content": .string(content), "date": .number(date)]
        if let origin { object["origin"] = .string(origin) }
        return .object(object)
    }
}

/// Builds a chat's documents from the visible branch, oldest first: the documents written between tags in replies,
/// the Linda Artifacts tool's versions (stored on the server, each named by its call's result), the old Linda
/// Documents tool's edits (applied here, as they always were), and the person's edits after the version each was
/// made from. The tool builds the same list on the server (LindaArtifacts.py `_build`), so both see the same text.
enum DocumentLibrary {
    static func build(path: [ChatMessage], edits: [PersonDocumentEdit], store: ArtifactStore = ArtifactStore()) -> [ChatDocument] {
        var docs: [String: ChatDocument] = [:]
        var order: [String] = []
        // The person's edits by the version they follow.
        var editsAfter: [String: [PersonDocumentEdit]] = [:]
        for edit in edits { editsAfter[edit.basedOn, default: []].append(edit) }
        for key in editsAfter.keys { editsAfter[key]?.sort { $0.date < $1.date } }
        var placed: Set<String> = []

        func append(_ version: DocumentVersion, to docId: String) {
            var version = version
            version.number = (docs[docId]?.versions.count ?? 0) + 1
            docs[docId]?.versions.append(version)
            // Edits made from this version, then edits made from those.
            guard !version.streaming else { return }
            for edit in editsAfter[version.id] ?? [] where edit.documentId == docId && !placed.contains(edit.id) {
                placed.insert(edit.id)
                append(DocumentVersion(id: edit.id, number: 0, title: edit.title.isEmpty ? version.title : edit.title,
                                       content: edit.content, source: edit.origin == "converted" ? .converted : .person,
                                       messageId: nil, streaming: false, failure: nil,
                                       date: Date(timeIntervalSince1970: edit.date)),
                       to: docId)
            }
        }

        func start(_ docId: String, kind: DocumentKind) {
            guard docs[docId] == nil else { return }
            docs[docId] = ChatDocument(id: docId, kind: kind, versions: [])
            order.append(docId)
        }

        for message in path where !message.isUser {
            let items = message.displayOutput
            for item in items where DocumentTool.isCall(item) {
                guard let op = DocumentTool.operation(of: item["name"]?.string ?? "") else { continue }
                let callId = item["call_id"]?.string ?? item["id"]?.string ?? "\(message.id)-\(order.count)"
                let callRunning = !message.done && ReplyContent.runningStatuses.contains(item["status"]?.string ?? "in_progress")
                let args = DocumentTool.fields(of: item)
                let date = message.timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                let isTag = item["document"] != nil
                let output = isTag ? nil : ArtifactStore.output(of: item, in: items)
                let marker = ArtifactStore.marker(in: output)

                // The Linda Artifacts tool's call: its version is the one it stored.
                if case .version(let versionId)? = marker, let record = store.versions[versionId] {
                    let kind = record.kind ?? docs[record.doc]?.kind ?? .document
                    start(record.doc, kind: kind)
                    if let recordKind = record.kind { docs[record.doc]?.kind = recordKind }
                    let title = record.title.nonEmpty ?? docs[record.doc]?.latest.title ?? "Untitled"
                    append(DocumentVersion(id: record.id, number: 0, title: title, content: record.content, source: .model(op),
                                           messageId: message.id, streaming: false, failure: nil, date: date, callId: callId),
                           to: record.doc)
                    continue
                }
                // The tool makes a new document's id a slug; other calls name one as it is.
                guard let rawId = args["id"]?.value, case let docId = DocumentTool.documentId(rawId, of: item),
                      !docId.isEmpty, args["id"]?.complete == true || !callRunning else { continue }
                // A call of the Linda Artifacts tool still running, or whose stored version hasn't arrived: it shows as
                // being written. (Only the old tool's edits, which never had a marker, are applied here.)
                let failedToRun = output.map { $0.hasPrefix("Error") || $0.hasPrefix("Not applied") } ?? false
                let pending = !isTag && (marker != nil || (output == nil && callRunning) || !op.isLegacy || failedToRun)
                if pending {
                    // A result saying nothing changed adds nothing; nor does a version not loaded yet once the reply
                    // is done (the chat fetches it: ChatController.refreshArtifactsIfNeeded).
                    guard marker != .unchanged, !message.done else { continue }
                    let previous = docs[docId]
                    let written = op == .create ? args["content"]?.value : op == .createDeck ? args["html"]?.value : nil
                    guard previous != nil || written != nil else { continue }
                    if previous == nil {
                        let kind = args["kind"].flatMap { DocumentKind(rawValue: $0.value.lowercased()) }
                        start(docId, kind: op == .createDeck ? .slides : kind ?? .document)
                    }
                    append(DocumentVersion(id: callId, number: 0, title: args["title"]?.value.nonEmpty ?? previous?.title ?? "Untitled",
                                           content: written ?? previous?.latest.content ?? "", source: .model(op),
                                           messageId: message.id, streaming: true, failure: nil, date: date, callId: callId),
                           to: docId)
                    continue
                }
                let running = callRunning && args["content"]?.complete != true && args["new_text"]?.complete != true
                switch op {
                case .create, .rewrite:
                    let kind = args["kind"].flatMap { DocumentKind(rawValue: $0.value.lowercased()) }
                    let previous = docs[docId]
                    let title = args["title"]?.value.nonEmpty ?? previous?.title ?? "Untitled"
                    if previous == nil {
                        // A rewrite of a document this branch doesn't have starts it.
                        start(docId, kind: kind ?? .document)
                    } else if let kind, op == .create {
                        docs[docId]?.kind = kind
                    }
                    append(DocumentVersion(id: callId, number: 0, title: title, content: args["content"]?.value ?? "",
                                           source: .model(op), messageId: message.id, streaming: running,
                                           failure: nil, date: date),
                           to: docId)
                case .edit:
                    guard let previous = docs[docId]?.latest else { continue }
                    let old = args["old_text"]?.value ?? ""
                    let new = args["new_text"]?.value ?? ""
                    var content = previous.content
                    var failure: String?
                    if args["old_text"]?.complete == true || !running {
                        if let range = DocumentEditing.range(of: old, in: previous.content) {
                            content.replaceSubrange(range, with: new)
                        } else if let restyled = DocumentEditing.replacingFrontMatter(old: old, new: new, in: previous.content) {
                            content = restyled
                        } else if !running {
                            failure = old.isEmpty ? "The edit didn't say what to replace." : "The passage to replace wasn't found."
                        }
                    }
                    append(DocumentVersion(id: callId, number: 0, title: args["title"]?.value.nonEmpty ?? previous.title,
                                           content: content, source: .model(op), messageId: message.id,
                                           streaming: running, failure: failure, date: date),
                           to: docId)
                default:
                    continue
                }
            }
        }
        return order.compactMap { docs[$0] }.filter { !$0.versions.isEmpty }
    }

    /// A document id as the tool makes it from what the model passed (LindaArtifacts.py's `_slug`):
    /// "Q3 Report" → "q3-report". Decomposed as NFKD, then what isn't ASCII is dropped (not turned into a
    /// dash), runs of anything but letters and digits become one dash.
    nonisolated static func slug(_ id: String) -> String {
        let ascii = String(String.UnicodeScalarView(id.decomposedStringWithCompatibilityMapping.unicodeScalars.filter(\.isASCII))).lowercased()
        var out = ""
        var dash = false
        for scalar in ascii.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                out.unicodeScalars.append(scalar)
                dash = false
            } else if !dash {
                out.append("-")
                dash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(trimmed.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

enum DocumentEditing {
    /// The front matter block at the top of `text` (its `---` lines included) and where it ends, or nil.
    static func frontMatterBlock(of text: String) -> (block: String, rest: Substring)? {
        let normalized = SlideDeckParser.normalized(text)
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        guard let (end, _) = SlideDeckParser.frontMatter(lines), end <= lines.count,
              lines[end - 1].trimmingCharacters(in: .whitespaces) == "---" || lines[end - 1].trimmingCharacters(in: .whitespaces) == "..."
        else { return nil }
        let block = lines[0..<end].joined(separator: "\n")
        let rest = lines[end...].joined(separator: "\n")
        return (block, Substring(rest))
    }

    /// An edit whose passage is a whole front matter block that isn't in the text as written: the model restyling
    /// a document from a memory of its front matter that's wrong (or that it never had). Its new front matter
    /// takes the place of the document's, or goes on top when it has none; nil when the edit isn't one of these.
    static func replacingFrontMatter(old: String, new: String, in content: String) -> String? {
        let oldTrimmed = old.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTrimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let oldBlock = frontMatterBlock(of: oldTrimmed), oldBlock.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let replacement: String
        if newTrimmed.isEmpty {
            replacement = ""
        } else {
            guard let newBlock = frontMatterBlock(of: newTrimmed), newBlock.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            replacement = newBlock.block
        }
        let body: String
        if let current = frontMatterBlock(of: content) {
            body = String(current.rest.drop { $0 == "\n" })
        } else {
            body = String(SlideDeckParser.normalized(content).drop { $0 == "\n" })
        }
        return replacement.isEmpty ? body : replacement + "\n\n" + body
    }

    /// Where an edit's passage is: the exact text when it's there once (or first, if more than once),
    /// otherwise the same text with its whitespace and line endings loosened.
    static func range(of passage: String, in content: String) -> Range<String.Index>? {
        guard !passage.isEmpty else { return nil }
        if let exact = content.range(of: passage) { return exact }
        let trimmed = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let found = content.range(of: trimmed) { return found }
        // Loose: runs of whitespace match any run of whitespace.
        let words = trimmed.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty, let regex = try? NSRegularExpression(pattern: words.joined(separator: "\\s+")) else { return nil }
        let ns = NSRange(content.startIndex..., in: content)
        guard let match = regex.firstMatch(in: content, range: ns) else { return nil }
        return Range(match.range, in: content)
    }
}

/// Reads the string fields of a JSON object that may still be arriving (a tool call's arguments as they
/// stream): each top-level string value as far as it has come, and whether its closing quote has arrived.
enum PartialJSON {
    struct Field: Equatable { var value: String; var complete: Bool }

    static func fields(_ text: String) -> [String: Field] {
        var result: [String: Field] = [:]
        let chars = Array(text.unicodeScalars)
        var i = 0
        func skipSpace() { while i < chars.count, chars[i].properties.isWhitespace { i += 1 } }
        /// Reads a string starting at a quote; returns its text and whether it closed.
        func readString() -> (String, Bool) {
            i += 1
            var out = String.UnicodeScalarView()
            var pendingHigh: UInt32?
            while i < chars.count {
                let c = chars[i]
                if c == "\"" { i += 1; return (String(out), true) }
                if c == "\\" {
                    guard i + 1 < chars.count else { i = chars.count; break }
                    let e = chars[i + 1]
                    i += 2
                    switch e {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    case "b": out.append("\u{08}")
                    case "f": out.append("\u{0C}")
                    case "u":
                        guard i + 4 <= chars.count, let code = UInt32(String(String.UnicodeScalarView(chars[i..<i + 4])), radix: 16)
                        else { i = chars.count; continue }
                        i += 4
                        if (0xD800...0xDBFF).contains(code) { pendingHigh = code; continue }
                        if (0xDC00...0xDFFF).contains(code), let high = pendingHigh {
                            let scalar = 0x10000 + ((high - 0xD800) << 10) + (code - 0xDC00)
                            if let s = Unicode.Scalar(scalar) { out.append(s) }
                        } else if let s = Unicode.Scalar(code) { out.append(s) }
                        pendingHigh = nil
                    default: out.append(e)
                    }
                    continue
                }
                out.append(c)
                i += 1
            }
            return (String(out), false)
        }
        /// Skips a non-string value (number, literal, object, array), nesting included.
        func skipValue() {
            var depth = 0
            while i < chars.count {
                let c = chars[i]
                if c == "\"" { _ = readString(); continue }
                if c == "{" || c == "[" { depth += 1 }
                if c == "}" || c == "]" {
                    if depth == 0 { return }
                    depth -= 1
                }
                if c == ",", depth == 0 { return }
                i += 1
            }
        }
        skipSpace()
        guard i < chars.count, chars[i] == "{" else { return result }
        i += 1
        while i < chars.count {
            skipSpace()
            guard i < chars.count else { break }
            if chars[i] == "," { i += 1; continue }
            if chars[i] == "}" { break }
            guard chars[i] == "\"" else { break }
            let (key, closed) = readString()
            guard closed else { break }
            skipSpace()
            guard i < chars.count, chars[i] == ":" else { break }
            i += 1
            skipSpace()
            guard i < chars.count else { break }
            if chars[i] == "\"" {
                let (value, done) = readString()
                result[key] = Field(value: value, complete: done)
            } else {
                skipValue()
            }
        }
        return result
    }
}

extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
