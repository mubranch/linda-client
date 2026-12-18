import SwiftUI

/// A block being added with the "+" between blocks: it's written into the Markdown when its text is kept.
struct DocInsertion: Equatable {
    /// The block it goes after; -1 for the top.
    var after: Int
    var kind: DocNewBlock
}

/// Editing a document on its rendered page: a working copy of the Markdown that every change rewrites (and the
/// page redraws from at once), the text field that's open, a block being added, and undo. The panel saves the
/// working copy as a new version a moment after the changes stop (DocumentAutosave). The slide editor's
/// SlideEditSession works the same way.
@MainActor @Observable final class DocumentEditSession {
    /// The Markdown as it was when editing started, line endings made `\n`.
    let original: String
    /// The Markdown as last saved (at first, as it was when editing started).
    private(set) var savedMarkdown: String
    /// Called after each change to the working copy (not while a field is only being typed in).
    @ObservationIgnored var onChange: (() -> Void)?
    /// The document's title, for a cover that has none of its own.
    let title: String?
    private(set) var markdown: String
    private(set) var page: DocumentPage

    /// The element whose field is open, and what's typed in it.
    private(set) var editing: DocElement?
    /// A block being added, typed into `draft`.
    private(set) var inserting: DocInsertion?
    var draft = ""
    /// The element under the pointer, outlined.
    var hovered: DocElement?
    /// The gap whose block chooser is open: the block it follows, -1 for the top.
    var choosing: Int?

    private var undoStack: [String] = []
    private var redoStack: [String] = []

    init(markdown: String, title: String? = nil) {
        let text = SlideDeckParser.normalized(markdown)
        original = text
        savedMarkdown = text
        self.title = title
        self.markdown = text
        page = DocumentPage.parse(text, title: title)
    }

    private var draftChanged: Bool {
        if inserting != nil { return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return editing.map { draft != text(of: $0) } ?? false
    }

    var hasChanges: Bool { markdown != original || draftChanged }
    /// Whether the working copy has changes not saved yet (a field still open doesn't count until it's kept).
    var hasUnsavedChanges: Bool { markdown != savedMarkdown }
    /// Whether a field (or a block being added) is open.
    var fieldOpen: Bool { editing != nil || inserting != nil }

    /// Notes that `saved` was saved, so later changes are measured from it.
    func markSaved(_ saved: String) { savedMarkdown = saved }
    var canUndo: Bool { !undoStack.isEmpty || draftChanged }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: Changes

    /// Makes `newMarkdown` the working copy, as one undo step.
    func apply(_ newMarkdown: String) {
        guard newMarkdown != markdown else { return }
        undoStack.append(markdown)
        redoStack.removeAll()
        set(newMarkdown)
    }

    private func set(_ newMarkdown: String) {
        markdown = newMarkdown
        page = DocumentPage.parse(newMarkdown, title: title)
        if let editing, DocMarkdownEdit.source(of: editing, in: page) == nil { self.editing = nil }
        onChange?()
    }

    func undo() {
        if editing != nil || inserting != nil, draftChanged { cancel(); return }
        commit()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(markdown)
        set(previous)
    }

    func redo() {
        commit()
        guard let next = redoStack.popLast() else { return }
        undoStack.append(markdown)
        set(next)
    }

    // MARK: Text

    func text(of element: DocElement) -> String? { DocMarkdownEdit.text(of: element, in: page) }

    /// Opens an element's field, closing (and keeping) the one that was open.
    func begin(_ element: DocElement) {
        if editing == element { return }
        commit()
        choosing = nil
        guard let text = text(of: element) else { return }
        draft = text
        editing = element
    }

    /// Closes the open field, writing what was typed into the Markdown.
    func commit() {
        if let insertion = inserting {
            inserting = nil
            if let (edited, _) = DocMarkdownEdit.insertingBlock(insertion.kind, text: draft, after: insertion.after, in: page, of: markdown) {
                apply(edited)
            }
            return
        }
        guard let element = editing else { return }
        editing = nil
        guard let edited = DocMarkdownEdit.replacing(element, in: page, of: markdown, with: draft) else { return }
        apply(edited)
    }

    /// Closes the open field without keeping what was typed.
    func cancel() {
        editing = nil
        inserting = nil
        choosing = nil
    }

    /// Return in a field: a list item gets a new item after it (so does a list just added); anything else closes.
    func submit() {
        if let insertion = inserting {
            inserting = nil
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let (edited, at) = DocMarkdownEdit.insertingBlock(insertion.kind, text: text, after: insertion.after, in: page, of: markdown) else { return }
            apply(edited)
            if insertion.kind == .bullets || insertion.kind == .numbers, !text.isEmpty, let b = DocMarkdownEdit.block(at: at, in: page) {
                addItem(after: b)
            } else if insertion.kind == .bullets || insertion.kind == .numbers, let b = DocMarkdownEdit.block(at: at, in: page) {
                begin(.block(b))
            }
            return
        }
        guard case .block(let b)? = editing, case .item? = page.blocks[safe: b]?.kind else { commit(); return }
        let wasEmpty = draft.trimmingCharacters(in: .whitespaces).isEmpty
        commit()
        if wasEmpty {
            // Return in an empty item ends the list, as in a word processor.
            if let edited = DocMarkdownEdit.removingItem(b, in: page, of: markdown) { apply(edited) }
            return
        }
        addItem(after: b)
    }

    private func addItem(after b: Int) {
        guard let (edited, at) = DocMarkdownEdit.insertingItem(after: b, in: page, of: markdown) else { return }
        apply(edited)
        if let new = DocMarkdownEdit.block(at: at, in: page) { begin(.block(new)) }
    }

    /// Backspace in an empty list item: the item goes, and the one before it opens.
    /// Returns false when the field should handle the key itself.
    func deleteEmptyItem() -> Bool {
        guard draft.isEmpty, case .block(let b)? = editing, case .item? = page.blocks[safe: b]?.kind,
              let edited = DocMarkdownEdit.removingItem(b, in: page, of: markdown) else { return false }
        editing = nil
        apply(edited)
        if b > 0, case .item? = page.blocks[safe: b - 1]?.kind { begin(.block(b - 1)) }
        return true
    }

    /// Ticks or unticks a task item.
    func toggleTask(_ b: Int) {
        commit()
        if let edited = DocMarkdownEdit.togglingTask(b, in: page, of: markdown) { apply(edited) }
    }

    // MARK: Adding blocks

    /// Opens a field for a new block after block `after` (-1 for the top).
    func beginInsert(_ kind: DocNewBlock, after: Int) {
        commit()
        choosing = nil
        draft = ""
        inserting = DocInsertion(after: after, kind: kind)
    }

    // MARK: Moving

    /// Every editable text in reading order, as Tab visits them.
    var order: [DocElement] {
        var out: [DocElement] = []
        if let cover = page.cover {
            for field in DocCover.Field.allCases where cover.text(field) != nil { out.append(.cover(field)) }
        }
        for block in page.visibleBlocks {
            switch block.kind {
            case .heading, .paragraph, .item, .code: out.append(.block(block.id))
            case .quote(let quote):
                if quote.title != nil { out.append(.calloutTitle(block.id)) }
                out += quote.paragraphs.indices.map { .quote(block.id, $0) }
            case .table(let table):
                if table.caption != nil { out.append(.caption(block.id, 0)) }
                for row in 0...table.rows.count {
                    let count = row == 0 ? table.header.count : table.rows[row - 1].count
                    out += (0..<count).map { .cell(block.id, row: row, column: $0) }
                }
            case .figure(let figure):
                out += figure.images.indices.filter { figure.images[$0].caption != nil }.map { .caption(block.id, $0) }
            default: break
            }
        }
        return out
    }

    /// Opens the next (or previous) text after the open one.
    func move(_ step: Int) {
        let order = order
        guard let editing, let index = order.firstIndex(of: editing), !order.isEmpty else { commit(); return }
        let next = order[(index + step + order.count) % order.count]
        commit()
        // The commit may have removed a block; find the element again by position.
        begin(next)
    }
}
