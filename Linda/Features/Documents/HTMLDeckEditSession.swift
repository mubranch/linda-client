import Foundation
import Observation

/// An HTML deck being edited in the panel: its text, each change made in place on a slide (a text typed into,
/// notes, a slide added, duplicated, moved or deleted) written back into that text at the exact place it came
/// from, with undo and redo. The autosave saves `source` as a version.
@MainActor @Observable final class HTMLDeckEditSession {
    private(set) var source: String
    /// The text saved last (or the version editing started from).
    private(set) var savedSource: String
    /// The deck as the text reads now.
    private(set) var deck: HTMLDeck
    /// Whether a text on a slide is being typed into (the autosave waits until it closes).
    var fieldOpen = false
    /// The slide being edited in place, if any.
    var activeSlide: Int?
    /// Where on the active slide the click that opened it landed, in slide pixels.
    var activePoint: CGPoint?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var undoStack: [String] = []
    @ObservationIgnored private var redoStack: [String] = []
    /// While typing, one undo step covers the whole field.
    @ObservationIgnored private var typingStart: String?

    init(source: String) {
        self.source = source
        savedSource = source
        deck = HTMLDeckParser.parse(source)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(source)
        set(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(source)
        set(next)
    }

    func markSaved(_ text: String) { savedSource = text }

    /// Nothing to keep: typing reaches the text as it happens.
    func commit() {}

    private func set(_ text: String) {
        guard text != source else { return }
        source = text
        deck = HTMLDeckParser.parse(text)
        onChange?()
    }

    private func change(_ text: String) {
        guard text != source else { return }
        if typingStart == nil {
            undoStack.append(source)
            if undoStack.count > 200 { undoStack.removeFirst() }
        }
        redoStack.removeAll()
        set(text)
    }

    // MARK: Text on a slide

    /// The editable texts of a slide, as its page marks them (`data-lid` "s{slide}-{n}").
    func units(slide: Int) -> [HTMLEditUnit] {
        guard let range = deck.slides[safe: slide]?.inner else { return [] }
        return HTMLSanitizer.sanitize(Array(deck.source.utf8), range: range, idPrefix: "s\(slide)-").units
    }

    /// A text being typed: the texts of the element's text nodes, in order. `done` closes the field.
    func edit(lid: String, texts: [String], done: Bool) {
        let parts = lid.dropFirst().split(separator: "-")
        if let slide = parts.first.flatMap({ Int($0) }), let unit = units(slide: slide).first(where: { $0.id == lid }) {
            if typingStart == nil, texts != unit.texts {
                undoStack.append(source)
                typingStart = source
            }
            change(HTMLDeckEdit.applying(texts, to: unit, in: source))
        }
        fieldOpen = !done
        if done {
            typingStart = nil
            activeSlide = nil
            activePoint = nil
            onChange?()
        }
    }

    /// Opens slide `index` for editing at `point` (slide pixels).
    func begin(slide index: Int, at point: CGPoint) {
        activeSlide = index
        activePoint = point
    }

    // MARK: Notes and slides

    func setNotes(_ notes: String, slide index: Int) {
        guard let slide = deck.slides[safe: index], slide.notes != notes.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        change(HTMLDeckEdit.settingNotes(notes, slide: slide, in: source))
    }

    func addSlide(after index: Int) { change(HTMLDeckEdit.insertingSlide(after: index, in: deck)) }
    func duplicateSlide(_ index: Int) { change(HTMLDeckEdit.duplicatingSlide(index, in: deck)) }
    func deleteSlide(_ index: Int) { change(HTMLDeckEdit.deletingSlide(index, in: deck)) }
    func moveSlide(_ index: Int, by offset: Int) { change(HTMLDeckEdit.movingSlide(index, by: offset, in: deck)) }
}
