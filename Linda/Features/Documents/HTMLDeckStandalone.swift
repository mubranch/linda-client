import Foundation
import CryptoKit

// An HTML deck as one self-contained web page, for any browser and for Open WebUI's own web app (where the server
// side of the Linda Artifacts tool builds the same page in Python and returns it as an inline Rich UI embed):
// the theme's variables, the utility stylesheet, the deck's CSS and its sanitized slides, every slide scaled to
// fit the window, ← → / space / click / swipe to move, a slide counter, and a print stylesheet with one 16:9 page
// per slide. Nothing loads but the slides' own images. The little navigation script is the only script, allowed
// by its hash; Linda's own rendering never runs it.
//
// The template is plain text with these placeholders, each replaced once:
//
//   {{TITLE}}          the deck's title, HTML-escaped
//   {{SCRIPT_HASH}}    'sha256-…' of the text between <script> and </script> (constant: `scriptHash`)
//   {{THEME_CSS}}      the `:root { --bg: …; … }` rule for the deck's theme (HTMLDeckTheme.variables, light look)
//   {{UTILITIES_CSS}}  HTMLDeckTheme.utilities, as is
//   {{DECK_CSS}}       the deck's own CSS, sanitized (HTMLDeckCSS.sanitize), plus any `<style>` found in slides
//   {{SLIDES}}         every slide as `<section data-slide="N" class="slide …">…</section>`, sanitized, the first with
//                      `current` in its classes; images keep their written https, data: or server-relative URLs

nonisolated enum HTMLDeckStandalone {
    /// The navigation script; `{{SCRIPT_HASH}}` is its SHA-256.
    static let script = """
    (function () {
      var slides = [].slice.call(document.querySelectorAll('.deck > .slide')), index = 0;
      var counter = document.getElementById('counter');
      function fit() {
        var f = Math.min(window.innerWidth / 1280, window.innerHeight / 720);
        document.documentElement.style.setProperty('--fit', String(f));
      }
      function go(n) {
        if (!slides.length) return;
        index = Math.max(0, Math.min(slides.length - 1, n));
        slides.forEach(function (s, k) { s.classList.toggle('current', k === index); });
        counter.textContent = (index + 1) + ' / ' + slides.length;
        try { if (location.hash !== '#' + (index + 1)) history.replaceState(null, '', '#' + (index + 1)); } catch (e) {}
      }
      window.addEventListener('resize', fit);
      window.addEventListener('keydown', function (e) {
        var k = e.key;
        if (k === 'ArrowRight' || k === 'ArrowDown' || k === ' ' || k === 'PageDown' || k === 'Enter') { go(index + 1); e.preventDefault(); }
        else if (k === 'ArrowLeft' || k === 'ArrowUp' || k === 'PageUp' || k === 'Backspace') { go(index - 1); e.preventDefault(); }
        else if (k === 'Home') { go(0); } else if (k === 'End') { go(slides.length - 1); }
      });
      window.addEventListener('click', function (e) { go(e.clientX < window.innerWidth / 3 ? index - 1 : index + 1); });
      var startX = null;
      window.addEventListener('touchstart', function (e) { startX = e.touches[0].clientX; }, { passive: true });
      window.addEventListener('touchend', function (e) {
        if (startX === null) return;
        var dx = e.changedTouches[0].clientX - startX;
        if (Math.abs(dx) > 40) go(dx < 0 ? index + 1 : index - 1);
        startX = null;
      });
      fit();
      go((parseInt(location.hash.slice(1), 10) || 1) - 1);
    })();
    """

    /// `'sha256-…'` of `script`, for the page's content security policy.
    static let scriptHash: String = "'sha256-" + Data(SHA256.hash(data: Data(script.utf8))).base64EncodedString() + "'"

    static let template = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data: blob: 'self'; style-src 'unsafe-inline'; script-src {{SCRIPT_HASH}}; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
    <title>{{TITLE}}</title>
    <style>
    {{THEME_CSS}}
    </style>
    <style>
    {{UTILITIES_CSS}}
    </style>
    <style>
    {{DECK_CSS}}
    </style>
    <style>
    html, body { height: 100%; }
    body { background: #0d0d0f; overflow: hidden; cursor: default; }
    .deck { position: fixed; inset: 0; }
    .deck > .slide { position: absolute; left: 50%; top: 50%; display: none;
      transform: translate(-50%, -50%) scale(var(--fit, 1)); transform-origin: center center;
      box-shadow: 0 24px 80px rgba(0, 0, 0, 0.45); }
    .deck > .slide.current { display: block; }
    .counter { position: fixed; right: 18px; bottom: 14px; padding: 5px 11px; border-radius: 999px;
      font: 500 13px -apple-system, "Helvetica Neue", Arial, sans-serif; font-variant-numeric: tabular-nums;
      color: rgba(255, 255, 255, 0.72); background: rgba(255, 255, 255, 0.1); pointer-events: none; }
    @page { size: 1280px 720px; margin: 0; }
    @media print {
      html, body { height: auto; overflow: visible; background: none; }
      .deck { position: static; }
      .deck > .slide { display: block !important; position: relative; left: 0; top: 0; transform: none; box-shadow: none;
        break-after: page; page-break-after: always; }
      .counter { display: none; }
    }
    </style>
    </head>
    <body>
    <main class="deck" id="deck">
    {{SLIDES}}
    </main>
    <div class="counter" id="counter"></div>
    <script>\(script)</script>
    </body>
    </html>
    """

    /// The page for a deck's text.
    static func page(source: String, title: String, library: ThemeLibrary = ThemeLibrary.current) -> String {
        let deck = HTMLDeckParser.parse(source)
        let theme = HTMLDeckTheme.resolve(deck, dark: false, library: library)
        let bytes = Array(deck.source.utf8)
        var slides: [String] = []
        var slideCSS: [String] = []
        for slide in deck.slides {
            let sanitized = HTMLSanitizer.sanitize(bytes, range: slide.inner, idPrefix: "", editable: false)
            var attributes = slide.attributes.filter { $0.name != "class" && $0.name != "data-slide" }
            let classes = (["slide"] + slide.classes.filter { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }
                           + (slide.id == 0 ? ["current"] : [])).joined(separator: " ")
            attributes.insert(HTMLAttribute(name: "class", value: classes, range: 0..<0), at: 0)
            let tag = HTMLSanitizer.startTag("section", attributes, id: nil) ?? "<section class=\"slide\">"
            let open = tag.replacingOccurrences(of: "<section", with: "<section data-slide=\"\(slide.id)\"", options: .anchored)
            slides.append(open + sanitized.html + "</section>")
            slideCSS.append(sanitized.css)
        }
        let deckCSS = ([HTMLDeckCSS.sanitize(deck.css)] + slideCSS.filter { !$0.isEmpty }).joined(separator: "\n")
        return fill(title: title, theme: HTMLDeckTheme.variables(theme), deckCSS: unwrapImages(deckCSS, css: true),
                    slides: unwrapImages(slides.joined(separator: "\n")))
    }

    /// The template with its placeholders filled.
    static func fill(title: String, theme: String, deckCSS: String, slides: String) -> String {
        // Placeholders go in one pass, so text in one can't be mistaken for another.
        let values = ["{{TITLE}}": HTMLEntities.escapeText(title.isEmpty ? "Slides" : title), "{{SCRIPT_HASH}}": scriptHash,
                      "{{THEME_CSS}}": unwrapImages(theme, css: true), "{{UTILITIES_CSS}}": HTMLDeckTheme.utilities,
                      "{{DECK_CSS}}": deckCSS, "{{SLIDES}}": slides]
        var out = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            if let close = rest[open.upperBound...].range(of: "}}"),
               let value = values[String(rest[open.lowerBound..<close.upperBound])] {
                out += value
                rest = rest[close.upperBound...]
            } else {
                out += "{{"
                rest = rest[open.upperBound...]
            }
        }
        return out + rest
    }

    /// `linda-image:` addresses back to the ones the model wrote, since a browser fetches them itself.
    static func unwrapImages(_ text: String, css: Bool = false) -> String {
        guard text.contains(HTMLDeckImageURL.scheme + "://") else { return text }
        var out = ""
        var rest = Substring(text)
        let prefix = HTMLDeckImageURL.scheme + "://i/"
        while let start = rest.range(of: prefix) {
            out += rest[..<start.lowerBound]
            let encoded = rest[start.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            let end = rest.index(start.upperBound, offsetBy: encoded.count)
            if let url = URL(string: prefix + encoded), let original = HTMLDeckImageURL.original(url) {
                let safe = original.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                    .replacingOccurrences(of: "\"", with: "%22")
                out += css ? safe : HTMLEntities.escapeAttribute(safe)
            }
            rest = rest[end...]
        }
        return out + rest
    }
}
