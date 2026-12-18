import Foundation
import Testing
@testable import Linda

/// The theme grid in Settings: a theme's name as its preview slide's title, and how many cards a row holds.
struct ThemeGridTests {
    @Test func shortNamesStayOnOneLine() {
        #expect(SlideThemePreview.title("Midnight") == "Midnight")
        #expect(SlideThemePreview.title("Acme Navy") == "Acme Navy")
    }

    @Test func longNamesWrapToTwoLines() {
        #expect(SlideThemePreview.title("Northwind Quarterly") == "Northwind\nQuarterly")
        #expect(SlideThemePreview.title("Northwind Quarterly Review") == "Northwind\nQuarterly…")
        #expect(SlideThemePreview.title("Supercalifragilisticexpialidocious") == "Supercalifragil…")
    }

    #if os(macOS)
    @Test func columnsFollowTheWidth() {
        // The Mac's Settings pane is 643 points wide.
        #expect(ThemeGrid.columnCount(width: 643, shape: .slide) == 4)
        #expect(ThemeGrid.columnCount(width: 643, shape: .page) == 5)
        #expect(ThemeGrid.columnCount(width: 100, shape: .slide) == 1)
    }
    #endif
}
