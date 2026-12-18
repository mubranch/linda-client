import Foundation

/// The "Theme designer" Open WebUI skill (it was the "Slide theme designer"; its id stays): how to design a
/// slide or document theme and save it with the linda_documents tool's save_theme. Open WebUI lists the person's active skills to the model, which loads
/// one when it fits, so the know-how is there when someone asks for a brand look without filling every
/// turn's system prompt. Linda installs it beside the tool and updates an older copy; a server without
/// skills, or an account that may not make them, just goes without.
enum ThemeSkill {
    static let id = "linda-slide-theme-designer"
    static let name = "Theme designer"
    static let description = "Design a reusable theme for Linda slide decks or documents (brand colors, palette, fonts, house style) and save it with save_theme. Use when the user wants a brand look, a custom palette or a style to reuse."
    /// Bumped whenever `content` changes; it's written into the content, which servers keep as it is.
    static let revision = 2
    static let marker = "linda-skill-revision:"

    /// The revision a copy on the server has, from its marker; 0 when there's none.
    static func revision(of content: String?) -> Int {
        guard let content, let range = content.range(of: marker) else { return 0 }
        let digits = content[range.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    /// Creates the skill, or updates a copy with an older revision. Errors are only logged.
    static func ensureInstalled(_ api: APIClient) async {
        do {
            let existing: WorkspaceSkill?
            do {
                existing = try await api.workspaceSkill(id)
            } catch let error as APIError where error.status == 404 || error.status == 400 {
                existing = nil
            }
            if let existing {
                guard revision(of: existing.content) < revision, existing.writeAccess != false else { return }
                try await api.updateSkill(id, body: WorkspaceSkill.updateBody(id: id, name: name, description: description,
                                                                              content: content, isActive: existing.isActive))
            } else {
                try await api.createSkill(WorkspaceSkill.createBody(id: id, name: name, description: description, content: content))
            }
        } catch {
            print("LINDA theme skill", error)
        }
    }

    static let content = """
    # Theme designer

    Make a theme for Linda's slide decks or documents and save it so the user can reuse it. Linda draws every slide and page from a theme's tokens, so content and design stay apart: the same text looks right in any theme. Decks and documents have separate themes: pass kind "slides" (the default) or "docs" to save_theme.

    ## When to use it
    - The user asks for a brand look ("use Acme's colors"), a custom palette, a style to reuse, or a theme by mood ("calm and editorial", "bold startup pitch").
    - A one-off tweak to a single deck (one accent color) doesn't need a saved theme: set it in that deck's front matter instead.

    ## 1. Pick a palette of 3 to 5 colors
    - **background**: the slide color. Light (near-white, cream, pale tint) or dark (navy, charcoal, deep green). Avoid saturated mid-tones as backgrounds.
    - **text**: near-black on light backgrounds, near-white on dark ones. It needs a WCAG contrast of at least **4.5:1** with the background (save_theme refuses less).
    - **accent**: the brand or signature color, used for title bars, big numbers and highlights. It needs at least **3:1** with the background, or Linda lightens or darkens it.
    - **accent2**: a second color that goes with the accent (complementary or analogous), for variety in charts, cards and timelines.
    - **muted** (secondary text) and **surface** (cards, code) are optional: leave them out and Linda derives them.
    - Contrast quick check: on white, mid-tone blues, greens, reds and purples pass 3:1; yellows, ambers, light cyans and pastels don't (darken them, or use a dark background). On navy or charcoal, pastels and bright accents pass; dark blues and maroons don't.
    - A gradient background is written `linear-gradient(#0B1020, #312E81, 135deg)`; keep both stops dark or both light so one text color reads on all of it. A photo background is `image: https://…` (Linda darkens it; use light text).

    ## 2. From a brand
    - Logo or brand colors given: the strongest brand color is the accent; if it is light or bright, prefer a dark background so it reads, else a white or tinted-white one. A second brand color is accent2.
    - Only a brand name or description: choose colors that fit its industry and tone (finance: navy and green; health: teal and white; food: warm reds and creams; tech: deep blue or near-black with an electric accent; luxury: black, ivory and gold; nature: forest green and sand). Say which colors you chose and that the user can give exact hex codes.
    - Tint the background toward the brand (#F5F8FF for a blue brand) for a softer look than pure white.

    ## 3. Choose type
    Fonts come from Linda's list only: sans (San Francisco), serif (New York), rounded, mono, avenir, helvetica, futura, gill-sans, optima, georgia, palatino, baskerville, charter, didot.
    Pairings that work (heading / body):
    - Modern and neutral: helvetica / helvetica, avenir / avenir, sans / sans
    - Editorial: didot / georgia, baskerville / charter, serif / serif
    - Friendly: rounded / rounded, futura / avenir
    - Classic and corporate: optima / avenir, palatino / sans
    - Technical: mono / sans
    Use at most two families; display faces (didot, futura) for headings only.

    ## 4. Shape and spacing
    - corners: sharp (precise, corporate, editorial), soft (default), round (friendly, playful).
    - density: compact (data-heavy), comfortable (default), airy (keynotes, few words per slide).
    - title_align: left (default, reads fast) or center (keynote style).
    - base: the built-in theme closest in feeling (linda, midnight, paper, forest, ocean, sunset, mono, ember, lavender, slate); anything you don't set comes from it.

    ## 5. Save and use it
    1. Call `save_theme` with a short distinctive name (not a built-in theme's name), a one-line description, base and the tokens. Hex colors as "#RRGGBB".
    2. If it answers "Not saved", fix what it names (usually contrast) and call it again.
    3. Use the id it gives in the deck's front matter: `theme: acme-brand`. Don't repeat the tokens in the deck.
    4. Tell the user in one sentence what the theme looks like and that it's in Settings › Slides, where they can make it their default.

    To change a saved theme, call save_theme again with the same name and every token; to remove one, delete_theme (only when the user asks).

    ## Document themes (kind "docs")
    A document theme is a house style for reports, memos, letters and articles: a quieter look than a deck, read for minutes at a time.
    - base: the built-in document theme closest in feeling: linda (Linda's own page, follows light and dark), report (white, navy, blue accent, Avenir headings over a rule), editorial (ivory, Baskerville and Charter, narrow), memo (Helvetica, small-capital headings), technical (cool white, teal accent bar, wide), academic (Palatino, scholarly blue, narrow), warm (cream, burnt orange, Futura and Avenir) or dark (near-black, sky blue).
    - background: a plain hex color only (no gradients or photos). Keep pages light (white, ivory, a faint brand tint such as #F7F9FC) unless the user asks for a dark document; long text reads best dark on light.
    - text needs **4.5:1** with the background and accent **3:1**, as for decks. The accent colors links, the cover's rule, a note callout and the accent-bar heading style.
    - surface tints code blocks and table headers; muted is captions and the cover's subtitle. Leave them out to derive them.
    - font (headings) and body-font from the same list. Serif bodies (charter, georgia, palatino, serif) suit long reading; a sans body suits technical and business writing.
    - measure: narrow (letters, essays), normal, wide (tables, code).
    - heading_style: plain, rule (a hairline under top headings), accent-bar (a bar in the accent beside them) or caps (small capitals, for memos and formal documents).
    - Don't pass the slide-only tokens (accent2, corners, density, title_align) with kind "docs", or measure and heading_style with slides.
    Tell the user the theme is in Settings › Docs, where they can make it their default.

    <!-- \(marker) \(revision) -->
    """
}
