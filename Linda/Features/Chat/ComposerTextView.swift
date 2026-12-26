import SwiftUI

/// What Return typed in the composer does.
enum ComposerReturn: Equatable {
    /// A new line (or the input method's own use, confirming marked text).
    case newline
    /// Picks the highlighted row of the `/` and `$` list.
    case pick
    case send

    static func action(hasMarkedText: Bool, listHasRows: Bool, sendWithReturn: Bool) -> ComposerReturn {
        if hasMarkedText { return .newline }
        if listHasRows { return .pick }
        return sendWithReturn ? .send : .newline
    }
}

#if os(iOS)
import UIKit

/// The composer's text field on iPhone and iPad: a text view that stays first responder through Send.
/// SwiftUI's multi-line `TextField` ends editing on every Return (it resigns first responder before
/// `onSubmit` runs), so sending with Return closed the keyboard, and even with the focus set straight
/// back, what was typed next was dropped. Here Return goes to `onReturn` and the editing never ends.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var fontSize: CGFloat
    /// The named typeface and weight of the text (Atkinson Hyperlegible Next); the system's font when nil.
    var family: String? = nil
    var weight: CGFloat = 400
    private var font: UIFont {
        family.flatMap { Look.familyFont($0, size: fontSize, weight: weight) } ?? .systemFont(ofSize: fontSize)
    }
    /// The lines the field shows before it scrolls, and the fewest it takes up.
    var lines: ClosedRange<Int>
    /// Return typed in the field, with whether an input method has marked text: what it did.
    var onReturn: (_ hasMarkedText: Bool) -> ComposerReturn
    /// Up, Down, Tab and Escape on a hardware keyboard, for the `/` list; true when taken.
    var onKey: (SlashCommandMenu.Key) -> Bool

    func makeUIView(context: Context) -> KeyTextView {
        let view = KeyTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.textColor = .label
        view.font = font
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.text = text
        return view
    }

    func updateUIView(_ view: KeyTextView, context: Context) {
        context.coordinator.parent = self
        view.onKey = onKey
        // The theme's text color and accent (caret, selection); the system's with no theme.
        let theme = ThemeStore.shared.theme
        let color = theme.map { UIColor($0.text) } ?? .label
        if view.textColor != color { view.textColor = color }
        if context.coordinator.themeID != theme?.id {
            context.coordinator.themeID = theme?.id
            view.tintColor = theme.map { UIColor($0.accent) }
        }
        let font = font
        if view.font != font { view.font = font }
        // Typing changes `text` through the delegate; only a change from elsewhere (Send, a quote, dictation)
        // is written back, and never over marked text the input method is still composing.
        if view.text != text, view.markedTextRange == nil { view.text = text }
        // Outside the view update: becoming or leaving first responder reports back through the delegate.
        if isFocused, !view.isFirstResponder {
            DispatchQueue.main.async { if view.window != nil, !view.isFirstResponder { view.becomeFirstResponder() } }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { if view.isFirstResponder { view.resignFirstResponder() } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: KeyTextView, context: Context) -> CGSize? {
        let width = max(1, (proposal.width ?? 320).rounded(.down))
        let lineHeight = (view.font ?? .systemFont(ofSize: fontSize)).lineHeight
        let content = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = min(max(content, lineHeight * CGFloat(lines.lowerBound)), lineHeight * CGFloat(lines.upperBound))
        let scrolls = content > height + 0.5
        if view.isScrollEnabled != scrolls { view.isScrollEnabled = scrolls }
        return CGSize(width: width, height: ceil(height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        /// The theme whose accent the view has.
        var themeID: String?

        init(parent: ComposerTextView) { self.parent = parent }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            // Return, typed or from the keyboard's key; a pasted text with line breaks goes in as it is.
            guard replacement == "\n" else { return true }
            switch parent.onReturn(view.markedTextRange != nil) {
            case .newline: return true
            case .pick, .send:
                // Send emptied the text (a pick rewrote it): show that now, before the next key arrives,
                // or a key typed straight after Return would land after the sent text and bring it back.
                if view.text != parent.text { view.text = parent.text }
                return false
            }
        }

        func textViewDidChange(_ view: UITextView) {
            if parent.text != view.text { parent.text = view.text }
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }
    }

    /// Hands Up, Down, Tab and Escape from a hardware keyboard to the `/` list before the text view moves
    /// the cursor or inserts a tab.
    final class KeyTextView: UITextView {
        var onKey: ((SlashCommandMenu.Key) -> Bool)?

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var rest = presses
            for press in presses {
                guard let key = press.key, key.modifierFlags.intersection([.shift, .command, .control, .alternate]).isEmpty,
                      let mapped = Self.listKey(key.keyCode), onKey?(mapped) == true else { continue }
                rest.remove(press)
            }
            if !rest.isEmpty { super.pressesBegan(rest, with: event) }
        }

        private static func listKey(_ code: UIKeyboardHIDUsage) -> SlashCommandMenu.Key? {
            switch code {
            case .keyboardUpArrow: .up
            case .keyboardDownArrow: .down
            case .keyboardTab: .pick
            case .keyboardEscape: .escape
            default: nil
            }
        }
    }
}
#endif
