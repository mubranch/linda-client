//
//  KeyboardShortcutFormatStyle.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

struct KeyboardShortcutFormatStyle: FormatStyle {
    typealias FormatInput = KeyboardShortcut?
    typealias FormatOutput = String

    func format(_ value: KeyboardShortcut?) -> String {
        guard let value else { return "" }

        var result = ""
        if value.modifiers.contains(.control) { result += "⌃" }
        if value.modifiers.contains(.option) { result += "⌥" }
        if value.modifiers.contains(.shift) { result += "⇧" }
        if value.modifiers.contains(.command) { result += "⌘" }
        result += formattedKey(value.key)
        return result
    }

    private func formattedKey(_ key: KeyEquivalent) -> String {
        switch key {
        case .return:
            "↩"
        case .escape:
            "⎋"
        case .tab:
            "⇥"
        case .space:
            "␣"
        case .delete:
            "⌫"
        case .deleteForward:
            "⌦"
        case .upArrow:
            "↑"
        case .downArrow:
            "↓"
        case .leftArrow:
            "←"
        case .rightArrow:
            "→"
        default:
            String(key.character).uppercased()
        }
    }
}

extension FormatStyle where Self == KeyboardShortcutFormatStyle {
    static var keyboardShortcut: Self { .init() }
}
