import Foundation
import SwiftUI
import Testing
@testable import Linda

/// The app icons to pick in Settings › Appearance: the list against what the app carries, the saved choice,
/// and the Mac's icon shape.
@MainActor struct AppIconTests {
    private func emptyDefaults() -> UserDefaults {
        let name = "AppIconTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func theListStartsWithTheOriginalAndNamesEachIconOnce() {
        #expect(AppIconChoice.all.count == 6)
        #expect(AppIconChoice.all.map(\.id) == ["original"] + ["candy", "snow", "newyear", "terminal", "pixel"])
        #expect(Set(AppIconChoice.all.map(\.id)).count == 6)
        #expect(Set(AppIconChoice.all.map(\.name)).count == 6)
        #expect(AppIconChoice.original.alternateIconName == nil && AppIconChoice.original.dockAsset == nil)
        #expect(AppIconChoice.choice("candy").alternateIconName == "AppIcon-candy")
    }

    @Test func everyIconHasItsPictureInTheApp() {
        for icon in AppIconChoice.all {
            #expect(PlatformImage(named: icon.artAsset) != nil, "\(icon.id) has no picture for Settings")
        }
    }

    #if os(iOS)
    /// What the app tells the system it can switch to is the list's alternates, no more and no fewer.
    @Test func theAlternateIconsTheAppDeclaresAreTheLists() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        #expect(Set(alternates.keys) == Set(AppIconChoice.all.compactMap(\.alternateIconName)))
    }
    #endif

    #if os(macOS)
    @Test func everyAlternateHasItsFullSizePictureForTheDock() throws {
        for icon in AppIconChoice.all where !icon.isOriginal {
            let name = try #require(icon.dockAsset)
            let art = try #require(NSImage(named: name), "\(icon.id) has no picture for the Dock")
            #expect(art.representations.contains { $0.pixelsWide == 1024 && $0.pixelsHigh == 1024 })
        }
    }

    /// The Dock's picture: clear at the canvas's corner and in the margin, the art inside the rounded square.
    @Test func theDockPictureSitsInsideTheMacsIconShape() throws {
        let art = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }
        let icon = MacIconShape.image(art)
        #expect(icon.size == NSSize(width: 1024, height: 1024))
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
        NSGraphicsContext.restoreGraphicsState()
        #expect(bitmap.colorAt(x: 4, y: 4)?.alphaComponent == 0)
        // Just inside the square's own corner, which the rounding cuts away (only the shadow may reach it).
        #expect((bitmap.colorAt(x: 104, y: 104)?.alphaComponent ?? 1) < 0.5)
        let center = try #require(bitmap.colorAt(x: 512, y: 512))
        #expect(center.alphaComponent == 1 && center.redComponent > 0.9 && center.greenComponent < 0.1)
        #expect(MacIconShape.frame == CGRect(x: 100, y: 100, width: 824, height: 824))
    }
    #endif

    @Test func nothingSavedIsTheOriginal() {
        #expect(AppIcons.saved(in: emptyDefaults()) == .original)
    }

    @Test func aPickedIconIsSavedAndReadBack() {
        let defaults = emptyDefaults()
        AppIcons.save(AppIconChoice.choice("terminal"), in: defaults)
        #expect(defaults.string(forKey: AppIcons.key) == "terminal")
        #expect(AppIcons.saved(in: defaults).name == "Terminal")
    }

    @Test func goingBackToTheOriginalSavesNothing() {
        let defaults = emptyDefaults()
        AppIcons.save(AppIconChoice.choice("pixel"), in: defaults)
        AppIcons.save(.original, in: defaults)
        #expect(defaults.object(forKey: AppIcons.key) == nil)
    }

    @Test func anIconLindaNoLongerHasFallsBackToTheOriginal() {
        let defaults = emptyDefaults()
        defaults.set("an-icon-since-removed", forKey: AppIcons.key)
        #expect(AppIcons.saved(in: defaults) == .original)
        #expect(AppIconChoice.choice(nil) == .original)
    }

    @Test func anIconsCornersGrowWithItsWidth() {
        #expect(ThemePreviewShape.icon.cornerRadius(width: 80) == 18)
        #expect(ThemePreviewShape.desktop.cornerRadius(width: 80) == ThemeCard.previewRadius)
        #expect(ThemePreviewShape.icon.aspect == 1)
    }
}
