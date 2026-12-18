#if os(macOS)
import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import Linda

/// A gallery Markdown deck with every layout, for the conversion to HTML decks (HTMLDeckConvertTests,
/// HTMLDeckRenderTests), and the slide themes' colors.
struct SlideRenderTests {
    static let gallery = """
    # Designing Calm Software
    Notes from a year of building Linda

    ---

    ## Why it matters

    - People read more than they click
    - **Quiet interfaces** let the content lead
    - Every control should earn its place
      - Fewer modes, fewer surprises
      - Defaults that just work
    - Speed is a feature, not an afterthought

    <!-- notes: Open with the story about the first prototype. -->

    ---

    # Part Two
    What we changed

    ---

    <!-- layout: two-column -->
    ## Before and after

    ### Before
    - Three toolbars
    - Settings in five places
    - Modal dialogs everywhere

    ### After
    - One toolbar
    - Settings where you need them
    - Inline, undoable actions

    ---

    ## Response times

    | Action | Before | After | Change |
    |:--|--:|--:|:-:|
    | Open chat | 420 ms | 90 ms | −79% |
    | Search | 1.2 s | 180 ms | −85% |
    | Send | 300 ms | 60 ms | −80% |
    | Switch model | 800 ms | 120 ms | −85% |

    ---

    ## Parsing a deck

    ```swift
    let deck = SlideDeck.parse(markdown)
    for slide in deck.slides {
        print(slide.title ?? "Untitled", slide.layout)
    }
    ```

    The parser runs on every streamed chunk, so it has to be *fast* and forgiving.

    ---

    > The details are not the details. They make the design.
    > — Charles Eames

    ---

    ## Everything we shipped this year

    1. A new sidebar with folders, pinned chats and date headings that stay out of the way
    2. Search across every chat, including the ones in folders, with instant results
    3. Quick Ask from anywhere on the Mac with a global shortcut
    4. Artifacts that open full screen: diagrams, math, embeds, images and code
    5. Documents and slide decks written by the model, shown next to the chat
    6. Exports to PDF, Word and PowerPoint that open without repair
    7. Automated UI tests that drive the real app against a live server
    8. A long-thread test with essays and lists, scrolled while replies stream
    9. Markdown rendering that keeps up with fast models without dropping frames
    10. Thousands of small fixes to spacing, type and color across Mac and iPhone
    11. Accessibility labels on every control, and full keyboard navigation
    12. Better offline behaviour, with queued messages that send when you're back

    ---

    ## Mixed content

    A short paragraph that sets up the list below it, with `inline code` and a [link](https://example.com).

    - First point with a little more text so that it wraps onto a second line at this size
    - Second point

    > A quote inside a content slide, set off with a bar.

    ---

    <!-- layout: image -->
    ## A picture

    ![Gradient](https://example.com/gradient.png)

    A caption under the image.

    ---

    ## Far too much text

    This slide has far more text than fits at the normal size, so the body steps down until it fits. Nothing is clipped, and the title keeps its size so the deck still feels consistent from slide to slide.

    The model sometimes writes paragraphs like this when it should have written bullets. Rather than cutting the text off at the bottom of the slide, the renderer picks a smaller type size for the whole body.

    - Every block shrinks together
    - Lists, code and tables included
    - The PowerPoint export estimates the same thing

    A final paragraph that pushes it over the edge once more, to be sure that the smallest steps work as well as the larger ones do, even with a very long line of text at the end.

    | A | B |
    |---|---|
    | 1 | 2 |
    """
}

// MARK: Themes

/// Resolving a theme: presets, appearance, inversion and the readability guard.
extension SlideRenderTests {
    @Test func defaultThemeMatchesTheOriginalLook() {
        let light = SlideResolvedTheme.resolve(SlideThemeSpec(), dark: false)
        #expect(light.palette.background == .white)
        #expect(light.palette.text == SlideColor(hex: 0x191919))
        #expect(light.palette.accent == SlideColor(hex: 0x2F4B6E))
        #expect(light.palette.surface == SlideColor(hex: 0xF4F4F2))
        #expect(light.headingFont == .sans && light.corners == .soft && light.density == .comfortable)
        let dark = SlideResolvedTheme.resolve(SlideThemeSpec(), dark: true)
        #expect(dark.palette.background == SlideColor(hex: 0x1A1A1A))
        #expect(dark.palette.accent == SlideColor(hex: 0x8FB4D6))
    }

    @Test func fixedPresetsIgnoreTheAppearanceAndAreReadable() {
        for preset in SlideThemePreset.allCases {
            var spec = SlideThemeSpec()
            spec.preset = preset
            let light = SlideResolvedTheme.resolve(spec, dark: false)
            let dark = SlideResolvedTheme.resolve(spec, dark: true)
            if !preset.followsAppearance { #expect(light == dark, "\(preset) changed with the appearance") }
            for theme in [light, dark] {
                let palette = theme.palette
                // The presets are readable as they are: the guard changes nothing.
                #expect(palette == preset.palette(dark: theme == dark), "\(preset)")
                #expect(palette.text.contrast(with: palette.background) >= 4.5, "\(preset) text")
                #expect(palette.muted.contrast(with: palette.background) >= 3.5, "\(preset) muted")
                #expect(palette.accent.contrast(with: palette.background) >= 3, "\(preset) accent")
                // Inverted, it stays readable too.
                let inverted = SlideResolvedTheme.resolve(spec, style: SlideStyle(invert: true), dark: theme == dark).palette
                #expect(inverted.text.over(inverted.background).contrast(with: inverted.background) >= 4.5, "\(preset) inverted")
                #expect(inverted.background == palette.text.over(palette.background))
            }
        }
    }

    @Test func contrastGuardPicksReadableText() {
        // Dark text asked for on a near-black slide: the guard swaps in a light text color.
        var spec = SlideThemeSpec()
        spec.preset = .paper
        let dim = SlideResolvedTheme.resolve(spec, style: SlideStyle(background: .color(SlideColor(hex: 0x111111))), dark: false)
        #expect(dim.palette.text.contrast(with: SlideColor(hex: 0x111111)) >= 4.5)
        #expect(dim.palette.muted.contrast(with: SlideColor(hex: 0x111111)) >= 3.5)
        #expect(dim.palette.accent.contrast(with: SlideColor(hex: 0x111111)) >= 3)
        // A text override that can't be read is replaced.
        spec.text = SlideColor(hex: 0xF6F1E7)
        let unreadable = SlideResolvedTheme.resolve(spec, dark: false)
        #expect(unreadable.palette.text.contrast(with: unreadable.palette.background) >= 4.5)
        // A gradient: readable against both ends.
        let gradient = SlideBackground.gradient([SlideColor(hex: 0x0B1020), SlideColor(hex: 0x4338CA)], angle: 135)
        let onGradient = SlideResolvedTheme.resolve(SlideThemeSpec(), style: SlideStyle(background: gradient), dark: false)
        for stop in gradient.contrastColors { #expect(onGradient.palette.text.contrast(with: stop) >= 4.5) }
        // A photo: a scrim, and light text over it.
        let photo = SlideResolvedTheme.resolve(SlideThemeSpec(), style: SlideStyle(background: .image(URL(string: "https://example.com/a.jpg")!)), dark: false)
        #expect(photo.scrim != nil)
        #expect(photo.palette.text.contrast(with: SlideResolvedTheme.imageBackdrop) >= 4.5)
        // An accent too close to the background falls back to a readable one.
        let lowAccent = SlideResolvedTheme.resolve(SlideThemeSpec(), style: SlideStyle(accent: SlideColor(hex: 0xF4F4F4)), dark: false)
        #expect(lowAccent.palette.accent.contrast(with: .white) >= 3)
    }

    @Test func contrastRatios() {
        #expect(abs(SlideColor.black.contrast(with: .white) - 21) < 0.01)
        #expect(abs(SlideColor.white.contrast(with: .white) - 1) < 0.01)
        // WCAG's example: #777 on white is about 4.48.
        #expect(abs(SlideColor(hex: 0x777777).contrast(with: .white) - 4.48) < 0.02)
    }
}
#endif
