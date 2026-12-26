#if os(macOS)
import Testing
import SwiftUI
import AppKit
@testable import Linda

/// Menu icons are the color of the menu's text, whatever tint the window's controls have.
@MainActor
struct MenuIconTests {
    /// The items of a view's right-click menu, as SwiftUI builds them.
    static func menuItems<Content: View>(_ view: Content) throws -> [NSMenuItem] {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: 100, y: 30), modifierFlags: [], timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(host.menu(for: event))
        menu.update()
        return menu.items
    }

    /// The average color an image draws in, as red, green and blue.
    static func color(of image: NSImage, dark: Bool) -> [Double] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            image.draw(in: CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        NSGraphicsContext.restoreGraphicsState()
        var sum = [0.0, 0.0, 0.0], count = 0.0
        for x in 0..<40 { for y in 0..<40 {
            guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.9 else { continue }
            sum[0] += c.redComponent; sum[1] += c.greenComponent; sum[2] += c.blueComponent; count += 1
        } }
        return count == 0 ? [] : sum.map { $0 / count }
    }

    @Test func aTintedMenusIconsAreTemplates() throws {
        let items = try Self.menuItems(Text("Row").frame(width: 200, height: 60)
            .contextMenu {
                Button { } label: { Label("Edit…", systemImage: "pencil") }
                Button(role: .destructive) { } label: { Label("Delete…", systemImage: "trash") }
                Menu { Button { } label: { Label("Inner", systemImage: "star") } } label: { Label("More", systemImage: "ellipsis") }
                Picker("Sort By", selection: .constant(0)) { Label("Name", systemImage: "textformat").tag(0) }
            }
            .tint(Color.blue))
        var all = items
        for item in items { if let submenu = item.submenu { submenu.update(); all += submenu.items } }
        let images = all.compactMap(\.image)
        #expect(images.count >= 4)
        for image in images {
            // A template has no color of its own: the menu draws it as its text, in each state.
            #expect(image.isTemplate)
            for dark in [false, true] {
                let color = Self.color(of: image, dark: dark)
                #expect(!color.isEmpty)
                #expect(color.allSatisfy { $0 < 0.05 })
            }
        }
    }

    @Test func aPaintedSymbolBecomesATemplateOfTheSameSize() throws {
        let symbol = try #require(NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete"))
        let painted = try #require(symbol.withSymbolConfiguration(.init(paletteColors: [.systemRed])))
        painted.isTemplate = false
        let plain = MenuIcons.plain(painted)
        #expect(plain.isTemplate)
        #expect(plain.size == painted.size)
        #expect(MenuIcons.symbolName(of: painted) == "trash")
        #expect(MenuIcons.symbolName(of: plain) == "trash")
        #expect(plain.accessibilityDescription == "Delete")
        // A picture that isn't a symbol, such as a site's icon, keeps its colors.
        let photo = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { NSColor.red.set(); $0.fill(); return true }
        #expect(MenuIcons.plain(photo) === photo)
    }
}
#endif
