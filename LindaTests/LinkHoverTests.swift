#if os(macOS)
import AppKit
import Testing
@testable import Linda

/// A link in a reply shows a hover fill under the pointer: the text view finds the whole link at a point.
extension SelectableTextTests {
    private func textView(_ text: NSAttributedString) -> SelectableText.ReadOnlyTextView {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = SelectableText.ReadOnlyTextView(frame: CGRect(x: 0, y: 0, width: 600, height: 100), textContainer: container)
        view.storage = storage
        view.textContainerInset = .zero
        layout.ensureLayout(for: container)
        return view
    }

    private func point(at index: Int, in view: SelectableText.ReadOnlyTextView) -> CGPoint {
        let layout = view.layoutManager!, container = view.textContainer!
        let glyph = layout.glyphIndexForCharacter(at: index)
        let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        return CGPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
    }

    @Test func linkUnderThePointerIsTheWholeLink() {
        let font = NSFont.systemFont(ofSize: 14)
        let text = NSMutableAttributedString(string: "See the example page here.", attributes: [.font: font])
        let link = (text.string as NSString).range(of: "example page")
        text.addAttribute(.link, value: URL(string: "https://example.com")!, range: link)
        let view = textView(text)
        #expect(view.link(at: point(at: link.location + 3, in: view)) == link)
        #expect(view.link(at: point(at: 1, in: view)) == nil)
        // Past the end of the line is not on the last word.
        #expect(view.link(at: CGPoint(x: 590, y: point(at: 1, in: view).y)) == nil)
    }
}
#endif
