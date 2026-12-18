import Foundation
import Testing
@testable import Linda

/// The full-screen sheet's size and the snippet page that scales a diagram to fit it.
struct FullScreenArtifactTests {
    @Test func sheetNearlyFillsTheWindow() {
        let size = FullScreenArtifact.sheetSize(window: CGSize(width: 1400, height: 900))
        #expect(size == CGSize(width: 1352, height: 876))
    }

    @Test func sheetNeverGoesBelowTheMinimum() {
        #expect(FullScreenArtifact.sheetSize(window: CGSize(width: 500, height: 400)) == FullScreenArtifact.minimumSize)
        #expect(FullScreenArtifact.sheetSize(window: nil) == CGSize(width: 1152, height: 836))
    }

    @Test func fitPageScalesTheDiagramAndInlineDoesNot() {
        let inline = SnippetHTML.mermaid("graph TD; A-->B", fontSize: 14)
        let fit = SnippetHTML.mermaid("graph TD; A-->B", fontSize: 14, fit: true)
        #expect(!inline.contains(SnippetHTML.fitStyle))
        #expect(fit.contains(SnippetHTML.fitStyle))
        #expect(fit.contains("width: 100% !important"))
        // The page lets the sheet scroll rather than clipping.
        #expect(fit.range(of: "overflow: auto") != nil)
    }

    @Test func onlyDiagramsAndDisplayMathOpenFullScreen() {
        #expect(WebSnippetView.Kind.mermaid("graph TD").opensFullScreen)
        #expect(WebSnippetView.Kind.mathBlock("x^2").opensFullScreen)
        #expect(!WebSnippetView.Kind.mathParagraph("a $x$ b").opensFullScreen)
        #expect(WebSnippetView.html(.mathBlock("x"), bodySize: 10, fit: true).contains("font: 16px"))
    }
}
