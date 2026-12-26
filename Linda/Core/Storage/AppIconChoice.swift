import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The app icons a person can pick in Settings › Appearance. The pictures are drawn from Tools/AppIcons/*.svg
// by Tools/render-app-icons.py into Assets.xcassets/AppIcons. On iPhone and iPad they are alternate app icons,
// which the system keeps on the Home Screen. The Mac has no such thing: Linda puts the picked icon in the Dock
// itself while it runs, inside the Mac's icon shape, and Finder and the Dock of a Linda that isn't running show
// the icon it ships with.

/// One icon to pick.
struct AppIconChoice: Identifiable, Equatable {
    let id: String
    let name: String
    /// What it shows, for VoiceOver.
    let detail: String

    /// The icon Linda ships with (the purple one in a development build).
    static let original = AppIconChoice(id: "original", name: "Original", detail: "The icon Linda ships with.")

    /// In the order Settings shows them. The same ids as Tools/AppIcons/icons.json and, for all but the first,
    /// as ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES in the project.
    static let all: [AppIconChoice] = [
        original,
        AppIconChoice(id: "candy", name: "Candy Cane", detail: "Christmas. A striped carabiner on pine green with snow."),
        AppIconChoice(id: "snow", name: "First Snow", detail: "Winter. A white carabiner standing in fresh snow."),
        AppIconChoice(id: "newyear", name: "Midnight", detail: "New Year's. A gold carabiner under fireworks."),
        AppIconChoice(id: "terminal", name: "Terminal", detail: "Phosphor green on black."),
        AppIconChoice(id: "pixel", name: "Pixel", detail: "The carabiner redrawn on a coarse grid."),
    ]

    var isOriginal: Bool { id == Self.original.id }

    /// The icon with this id; the original for no id and for one Linda doesn't have (an icon since removed).
    static func choice(_ id: String?) -> AppIconChoice {
        all.first { $0.id == id } ?? original
    }

    /// Its picture in Settings: the whole square, unrounded.
    var artAsset: String { "AppIconArt-\(id)" }
    /// What iPhone and iPad call it; nil is the app's own icon.
    var alternateIconName: String? { isOriginal ? nil : "AppIcon-\(id)" }
    /// The Mac's full-size picture for the Dock; the original needs none.
    var dockAsset: String? { isOriginal ? nil : "AppIconDock-\(id)" }
}

/// Keeps the picked icon and shows it.
enum AppIcons {
    /// Where the picked icon's id is kept, on this device only.
    static let key = "appIcon"

    static func saved(in defaults: UserDefaults = .standard) -> AppIconChoice {
        AppIconChoice.choice(defaults.string(forKey: key))
    }

    /// The original is kept as no value at all.
    static func save(_ choice: AppIconChoice, in defaults: UserDefaults = .standard) {
        if choice.isOriginal { defaults.removeObject(forKey: key) } else { defaults.set(choice.id, forKey: key) }
    }

    /// Whether this device can show another icon (the Mac, iPhone and iPad can).
    static var supported: Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        UIApplication.shared.supportsAlternateIcons
        #else
        false
        #endif
    }

    /// At launch: the Mac's Dock gets the saved icon again, and an iPhone whose icon isn't the saved one (a
    /// restored device) is given it.
    static func applySaved() {
        let choice = saved()
        #if os(macOS)
        show(choice)
        #elseif os(iOS)
        guard supported, UIApplication.shared.alternateIconName != choice.alternateIconName else { return }
        Task { _ = await select(choice) }
        #endif
    }

    /// Shows the icon and keeps the choice. It answers why it couldn't, or nil when it did; the choice is kept
    /// only then.
    @discardableResult static func select(_ choice: AppIconChoice, in defaults: UserDefaults = .standard) async -> String? {
        #if os(macOS)
        show(choice)
        #elseif os(iOS)
        guard supported else { return "This device can't change the app's icon." }
        if UIApplication.shared.alternateIconName != choice.alternateIconName {
            do { try await UIApplication.shared.setAlternateIconName(choice.alternateIconName) } catch { return error.localizedDescription }
        }
        #else
        return "This device can't change the app's icon."
        #endif
        save(choice, in: defaults)
        return nil
    }

    #if os(macOS)
    /// The Dock, the app switcher and About show the icon while Linda runs; nil gives the app's own icon back.
    private static func show(_ choice: AppIconChoice) {
        NSApplication.shared.applicationIconImage = choice.dockAsset.flatMap { NSImage(named: $0) }.map(MacIconShape.image)
    }
    #endif
}

#if os(macOS)
/// A full square picture as a Mac icon: inside the rounded square the Mac's icons share, which leaves a margin
/// around it on the canvas, over a soft shadow. Without it the picture would sit in the Dock larger than its
/// neighbors and with square corners.
enum MacIconShape {
    /// The canvas, in points.
    static let canvas: CGFloat = 1024
    /// The rounded square's side on that canvas.
    static let side: CGFloat = 824
    /// Its corner radius, with continuous corners.
    static let radius: CGFloat = 185.4

    static var frame: CGRect {
        let margin = (canvas - side) / 2
        return CGRect(x: margin, y: margin, width: side, height: side)
    }

    static func image(_ art: NSImage) -> NSImage {
        NSImage(size: NSSize(width: canvas, height: canvas), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let outline = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: frame).cgPath
            // The shadow, cast down by a filled shape that the picture then covers.
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: CGColor(gray: 0, alpha: 0.3))
            context.addPath(outline)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.addPath(outline)
            context.clip()
            art.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
    }
}
#endif
