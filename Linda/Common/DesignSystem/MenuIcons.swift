#if os(macOS)
import AppKit

/// Menu icons are the color of the menu's text, in every menu: right-click menus, pop-up and pull-down menus,
/// pickers and the menu bar (he asked for no colored menu icons anywhere).
///
/// A window's controls take the accent through `controlTint()`, and SwiftUI paints that tint into the symbol it
/// hands a menu item, so the icon stayed blue beside black text, also on the highlighted row. This is the one
/// place every menu item's picture passes, so a painted symbol becomes a template again here: the menu then draws
/// it as it draws the text, white when highlighted and dimmed when disabled. A new menu needs nothing.
enum MenuIcons {
    /// Called once, when the app starts.
    static func install() {
        guard !installed,
              let original = class_getInstanceMethod(NSMenuItem.self, #selector(setter: NSMenuItem.image)),
              let replacement = class_getInstanceMethod(NSMenuItem.self, #selector(NSMenuItem.linda_setImage(_:))) else { return }
        installed = true
        method_exchangeImplementations(original, replacement)
    }
    nonisolated(unsafe) private static var installed = false

    /// A symbol painted in a color, as a template of the same shape. Other pictures (a template already, or a
    /// photo such as a site's icon) are returned as they are.
    static func plain(_ image: NSImage) -> NSImage {
        guard !image.isTemplate, !image.representations.isEmpty,
              image.representations.allSatisfy({ NSStringFromClass(type(of: $0)).contains("Symbol") }) else { return image }
        // The same symbol from the system, unpainted, where its name can be read; else the painted one's shape.
        let plain = symbolName(of: image).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? NSImage(size: image.size, flipped: false) { rect in
                image.draw(in: rect)
                NSColor.black.set()
                rect.fill(using: .sourceIn)
                return true
            }
        plain.isTemplate = true
        plain.alignmentRect = image.alignmentRect
        plain.accessibilityDescription = image.accessibilityDescription
        return plain
    }

    /// "pencil" from the image's own description ("… symbol = pencil>"), which is the only place AppKit says it.
    static func symbolName(of image: NSImage) -> String? {
        guard let match = image.description.range(of: #"symbol = [A-Za-z0-9.]+"#, options: .regularExpression) else { return nil }
        return String(image.description[match].dropFirst("symbol = ".count))
    }
}

extension NSMenuItem {
    /// Stands in for the `image` setter (the two are exchanged, so calling this name runs the original).
    @objc dynamic func linda_setImage(_ image: NSImage?) {
        linda_setImage(image.map(MenuIcons.plain))
    }
}
#endif
