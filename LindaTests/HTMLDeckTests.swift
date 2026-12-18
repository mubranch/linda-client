import Foundation
import Testing
@testable import Linda

/// Reading HTML decks, as written and while they stream.
struct HTMLDeckParserTests {
    @Test func readsFrontMatterStyleSlidesAndNotes() {
        let deck = HTMLDeckParser.parse("""
        ---
        title: Plan
        theme: midnight
        ---
        <style>.x { color: red; }</style>
        <section class="slide pad"><h1>One</h1><aside class="notes">Say hello.</aside></section>
        <section class="slide"><h2>Two &amp; more</h2></section>
        """)
        #expect(deck.title == "Plan")
        #expect(deck.css.contains(".x { color: red; }"))
        #expect(deck.slides.count == 2)
        #expect(deck.slides[0].notes == "Say hello.")
        #expect(deck.slides[0].classes == ["pad"])
        #expect(deck.slides[1].title == "Two & more")
        #expect(deck.slides.allSatisfy { $0.complete })
    }

    @Test func recognizesHTMLDecks() {
        #expect(HTMLDeckParser.isHTMLDeck("<section class=\"slide\">Hi</section>"))
        #expect(HTMLDeckParser.isHTMLDeck("---\ntitle: A\n---\n<!-- c -->\n<style>p{}</style>"))
        #expect(HTMLDeckParser.isHTMLDeck("---\nformat: html\n---\n"))
        #expect(!HTMLDeckParser.isHTMLDeck("# Title\n\n- a point"))
        #expect(!HTMLDeckParser.isHTMLDeck("---\ntitle: A\n---\n# Markdown"))
    }

    @Test func streamingDeckShowsTheUnfinishedSlide() {
        let deck = HTMLDeckParser.parse("<style>.a{}</style><section class=\"slide\"><h1>Done</h1></section><section class=\"slide\"><h2>Half")
        #expect(deck.slides.count == 2)
        #expect(deck.slides[0].complete)
        #expect(!deck.slides[1].complete)
        // An unfinished style block doesn't count yet.
        #expect(HTMLDeckParser.parse("<style>.a{color:").css.isEmpty)
    }

    @Test func everyExampleReads() {
        for (name, source) in HTMLDeckExamples.all {
            let deck = HTMLDeckParser.parse(source)
            #expect(HTMLDeckParser.isHTMLDeck(source), "\(name)")
            #expect(deck.slides.count >= 4, "\(name)")
            #expect(deck.slides.allSatisfy { $0.complete }, "\(name)")
            #expect(deck.title != nil, "\(name)")
        }
    }
}

/// What may and may not reach the web view.
struct HTMLDeckSanitizerTests {
    func clean(_ html: String) -> HTMLSanitized {
        let bytes = Array(html.utf8)
        return HTMLSanitizer.sanitize(bytes, range: 0..<bytes.count, idPrefix: "s0-")
    }

    @Test func dropsScriptsHandlersAndFrames() {
        let out = clean("""
        <p onclick="steal()">Hi<script>alert(1)</script></p><iframe src="https://x"></iframe><object data="x"></object>
        <embed src="x"><a href="javascript:alert(1)">link</a><img src="x" onerror="alert(1)"><svg onload="alert(1)"><circle r="2"/></svg>
        """).html
        for bad in ["onclick", "<script", "alert(1)", "<iframe", "<object", "<embed", "javascript:", "onerror", "onload"] {
            #expect(!out.contains(bad), "\(bad)")
        }
        #expect(out.contains("Hi"))
        #expect(out.contains("<circle"))
    }

    @Test func imagesGoThroughTheImageScheme() {
        let out = clean(#"<img src="https://example.com/a.png"><img src="/api/v1/files/1/content"><img src="data:image/png;base64,AAAA"><img src="data:image/svg+xml,<svg/>">"#).html
        #expect(out.contains("linda-image://i/"))
        #expect(!out.contains("https://example.com"))
        #expect(out.contains("data:image/png;base64,AAAA"))
        #expect(!out.contains("svg+xml"))
        let url = URL(string: HTMLDeckImageURL.wrap("https://example.com/a.png"))
        #expect(url.flatMap(HTMLDeckImageURL.original) == "https://example.com/a.png")
    }

    @Test func cssLosesImportsFontsAndOutsideURLs() {
        let css = HTMLDeckCSS.sanitize("""
        @import url(https://evil/x.css); @font-face { font-family: X; src: url(https://evil/f.woff); }
        .a { background: url(https://example.com/b.png); } .b { background: url(javascript:alert(1)); } </style><script>
        """)
        #expect(!css.contains("@import"))
        #expect(!css.contains("@font-face"))
        #expect(css.contains("linda-image://i/"))
        #expect(!css.contains("javascript:"))
        #expect(!css.contains("</style"))
    }

    @Test func styleAttributesAreSanitized() {
        let out = clean(#"<div style="background: url(https://x/y.png); color: red">T</div>"#).html
        #expect(out.contains("color: red"))
        #expect(out.contains("linda-image://i/"))
    }

    @Test func textElementsBecomeEditUnitsWithSourceRanges() {
        let source = "<h1>Hello <em>there</em></h1><p>A &amp; B</p><div><span class=\"x\"></span></div>"
        let out = clean(source)
        #expect(out.units.count == 2)
        let bytes = Array(source.utf8)
        let h1 = out.units[0]
        #expect(h1.id == "s0-0")
        #expect(h1.texts == ["Hello ", "there"])
        #expect(h1.textNodes.map { String(decoding: bytes[$0[0]], as: UTF8.self) } == ["Hello ", "there"])
        #expect(out.units[1].texts == ["A & B"])
        #expect(out.html.contains(#"data-lid="s0-0""#))
    }
}

/// The theme as CSS.
struct HTMLDeckThemeTests {
    @Test func variablesFollowTheTheme() {
        let deck = HTMLDeckParser.parse("---\ntheme: midnight\n---\n<section class=\"slide\"></section>")
        let light = HTMLDeckTheme.variables(HTMLDeckTheme.resolve(deck, dark: false, library: ThemeLibrary()))
        for name in ["--bg:", "--text:", "--accent:", "--font-heading:", "--pad:", "--text-4xl:"] {
            #expect(light.contains(name), "\(name)")
        }
        let plain = HTMLDeckTheme.variables(HTMLDeckTheme.resolve(HTMLDeckParser.parse("<section class=\"slide\"></section>"),
                                                                  dark: false, library: ThemeLibrary()))
        #expect(light != plain)
    }

    @Test func pageHasPolicyThemeAndSlides() {
        let deck = HTMLDeckParser.parse(HTMLDeckExamples.pitch)
        let page = HTMLDeckPage.make(deck, theme: HTMLDeckTheme.resolve(deck, dark: false, library: ThemeLibrary()))
        #expect(page.html.contains("Content-Security-Policy"))
        #expect(page.html.contains("script-src 'none'"))
        #expect(page.html.contains("id=\"linda-theme\""))
        #expect(page.slideCount == deck.slides.count)
        #expect(!page.html.contains("<script"))
    }
}

/// Edits mapped back to the deck's text.
struct HTMLDeckEditTests {
    let source = """
    <section class="slide"><h1>Hello <em>there</em></h1>
      <p>A &amp; B</p>
      <aside class="notes">Old notes</aside>
    </section>
    <section class="slide"><h2>Second</h2></section>
    """

    func units(_ source: String, slide: Int = 0) -> [HTMLEditUnit] {
        let deck = HTMLDeckParser.parse(source)
        return HTMLSanitizer.sanitize(Array(deck.source.utf8), range: deck.slides[slide].inner, idPrefix: "s\(slide)-").units
    }

    @Test func editingTextReplacesOnlyItsSpan() throws {
        let unit = try #require(units(source).first)
        let edited = HTMLDeckEdit.applying(["Goodbye ", "now"], to: unit, in: source)
        #expect(edited.contains("<h1>Goodbye <em>now</em></h1>"))
        #expect(edited.contains("<p>A &amp; B</p>"))
        let paragraph = try #require(units(edited)[safe: 1])
        let again = HTMLDeckEdit.applying(["A & C <b>"], to: paragraph, in: edited)
        #expect(again.contains("<p>A &amp; C &lt;b&gt;</p>"))
    }

    @Test func notesAndSlideOperations() {
        var deck = HTMLDeckParser.parse(source)
        let noted = HTMLDeckEdit.settingNotes("New notes", slide: deck.slides[0], in: source)
        #expect(HTMLDeckParser.parse(noted).slides[0].notes == "New notes")
        let added = HTMLDeckEdit.settingNotes("Hi", slide: deck.slides[1], in: source)
        #expect(HTMLDeckParser.parse(added).slides[1].notes == "Hi")

        let inserted = HTMLDeckParser.parse(HTMLDeckEdit.insertingSlide(after: 0, in: deck))
        #expect(inserted.slides.count == 3)
        #expect(inserted.slides[1].title == "New slide")
        let duplicated = HTMLDeckParser.parse(HTMLDeckEdit.duplicatingSlide(0, in: deck))
        #expect(duplicated.slides.map(\.title) == ["Hello there", "Hello there", "Second"])
        let moved = HTMLDeckParser.parse(HTMLDeckEdit.movingSlide(1, by: -1, in: deck))
        #expect(moved.slides.map(\.title) == ["Second", "Hello there"])
        deck = HTMLDeckParser.parse(HTMLDeckEdit.deletingSlide(0, in: deck))
        #expect(deck.slides.map(\.title) == ["Second"])
    }
}

/// A measured slide written as PowerPoint, from a fixed measurement.
struct HTMLDeckPPTXTests {
    static let fixture = """
    {"background": {"color": "rgb(11, 16, 32)", "raster": false},
     "items": [
      {"type": "shape", "z": 0, "rect": {"x": 76, "y": 200, "w": 400, "h": 300}, "name": "div",
       "shape": {"fill": "rgb(22, 29, 54)", "radius": 24, "ellipse": false, "opacity": 1,
                 "line": {"width": 2, "color": "rgb(122, 162, 255)"},
                 "shadow": {"x": 0, "y": 8, "blur": 24, "color": "rgba(0, 0, 0, 0.3)"}}},
      {"type": "shape", "z": 0, "rect": {"x": 600, "y": 200, "w": 400, "h": 300}, "name": "div",
       "shape": {"gradient": "linear-gradient(90deg, rgb(255, 0, 0), rgb(0, 0, 255))", "radius": 0, "ellipse": false, "opacity": 1}},
      {"type": "text", "z": 1, "rect": {"x": 76, "y": 76, "w": 1128, "h": 65}, "name": "h2",
       "text": {"anchor": "t", "lines": 1, "paragraphs": [{"align": "l", "lineHeight": 65, "spaceBefore": 0, "indent": 0,
         "runs": [{"text": "Big & bold", "font": "Inter, sans-serif", "size": 60, "weight": 700, "italic": false,
                   "color": "rgb(232, 236, 247)", "underline": false, "strike": false, "spacing": -1.2, "caps": false, "opacity": 1},
                  {"text": " idea", "font": "Georgia", "size": 60, "weight": 400, "italic": true,
                   "color": "rgba(122, 162, 255, 0.5)", "underline": true, "strike": false, "spacing": 0, "caps": true, "opacity": 1}]}]}},
      {"type": "text", "z": 1, "rect": {"x": 100, "y": 230, "w": 340, "h": 100}, "name": "ul",
       "text": {"anchor": "t", "lines": 2, "paragraphs": [
         {"align": "l", "lineHeight": 36, "spaceBefore": 0, "indent": 28, "bullet": {"kind": "char", "char": "•", "color": "rgb(122, 162, 255)"},
          "runs": [{"text": "First", "font": "Inter", "size": 26, "weight": 400, "italic": false, "color": "rgb(255, 255, 255)",
                    "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]},
         {"align": "l", "lineHeight": 36, "spaceBefore": 12, "indent": 28, "bullet": {"kind": "number", "style": "decimal", "start": 2},
          "runs": [{"text": "Second", "font": "Inter", "size": 26, "weight": 400, "italic": false, "color": "rgb(255, 255, 255)",
                    "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]}]}},
      {"type": "image", "z": 1, "rect": {"x": 600, "y": 520, "w": 200, "h": 150}, "name": "Photo",
       "image": {"src": "data:image/png;base64,iVBORw0KGgo=", "crop": [0.1, 0, 0.1, 0], "radius": 0, "ellipse": true, "opacity": 0.5}},
      {"type": "raster", "z": 2, "rect": {"x": 1000, "y": 40, "w": 100, "h": 100}, "raster": "r1", "mode": "whole"},
      {"type": "table", "z": 1, "rect": {"x": 76, "y": 540, "w": 400, "h": 80}, "name": "table",
       "table": {"columns": [200, 200], "rows": [
         {"height": 40, "cells": [
           {"fill": "rgb(30, 30, 30)", "padding": [8, 12, 8, 12], "borders": [null, null, {"width": 1, "color": "rgb(80, 80, 80)"}, null],
            "text": {"anchor": "ctr", "lines": 1, "paragraphs": [{"align": "l", "lineHeight": 24, "spaceBefore": 0, "indent": 0,
              "runs": [{"text": "Stage", "font": "Inter", "size": 16, "weight": 600, "italic": false, "color": "rgb(200, 200, 200)",
                        "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]}]}},
           {"padding": [8, 12, 8, 12], "borders": [null, null, null, null],
            "text": {"anchor": "ctr", "lines": 1, "paragraphs": [{"align": "r", "lineHeight": 24, "spaceBefore": 0, "indent": 0,
              "runs": [{"text": "3 ms", "font": "Inter", "size": 16, "weight": 400, "italic": false, "color": "rgb(200, 200, 200)",
                        "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]}]}}]},
         {"height": 40, "cells": [
           {"padding": [8, 12, 8, 12], "borders": [null, null, null, null],
            "text": {"anchor": "t", "lines": 1, "paragraphs": [{"align": "l", "lineHeight": 24, "spaceBefore": 0, "indent": 0,
              "runs": [{"text": "Total", "font": "Inter", "size": 16, "weight": 700, "italic": false, "color": "rgb(255, 255, 255)",
                        "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]}]}},
           {"padding": [8, 12, 8, 12], "borders": [null, null, null, null],
            "text": {"anchor": "t", "lines": 1, "paragraphs": [{"align": "r", "lineHeight": 24, "spaceBefore": 0, "indent": 0,
              "runs": [{"text": "50 ms", "font": "Inter", "size": 16, "weight": 700, "italic": false, "color": "rgb(255, 255, 255)",
                        "underline": false, "strike": false, "spacing": 0, "caps": false, "opacity": 1}]}]}}]}]}}
     ]}
    """

    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==") ?? Data()

    func slideXML() throws -> (String, [String: Data]) {
        let measurement = try #require(HTMLDeckMeasurement.decode(Self.fixture))
        let slide = HTMLDeckPPTXSlide(measurement: measurement,
                                      rasters: ["r1": HTMLDeckPicture(data: Self.png, rect: .init(x: 990, y: 30, w: 120, h: 120))],
                                      notes: "Speaker notes here")
        let data = HTMLDeckPPTX.write(title: "Fixture", slides: [slide], images: ["data:image/png;base64,iVBORw0KGgo=": Self.png])
        let files = HTMLDeckZip.entries(data)
        let xml = try #require(files["ppt/slides/slide1.xml"].map { String(decoding: $0, as: UTF8.self) })
        return (xml, files)
    }

    @Test func shapesTextPicturesAndTablesAreNative() throws {
        let (xml, files) = try slideXML()
        // Background, a rounded card with an outline and shadow, a gradient.
        #expect(xml.contains(#"<p:bg><p:bgPr><a:solidFill><a:srgbClr val="0B1020"/>"#))
        #expect(xml.contains(#"prst="roundRect""#))
        #expect(xml.contains("<a:outerShdw"))
        #expect(xml.contains(#"<a:ln w="19050">"#))
        #expect(xml.contains("<a:gradFill"))
        // The card at 76, 200 px, its 2 px outline drawn inside it as CSS does.
        #expect(xml.contains(#"<a:off x="733425" y="1914525"/>"#))
        // Text runs: escaped, bold, 60 px = 45 pt, italic, underlined, caps, translucent.
        #expect(xml.contains("<a:t>Big &amp; bold</a:t>"))
        #expect(xml.contains(#"sz="4500" b="1""#))
        #expect(xml.contains(#"i="1""#))
        #expect(xml.contains(#"u="sng""#))
        #expect(xml.contains(#"cap="all""#))
        #expect(xml.contains(#"<a:alpha val="50000"/>"#))
        // Bullets, numbering and paragraph spacing.
        #expect(xml.contains(#"<a:buChar char="•"/>"#))
        #expect(xml.contains(#"<a:buAutoNum type="arabicPeriod" startAt="2"/>"#))
        #expect(xml.contains(#"<a:spcBef><a:spcPts val="900"/>"#))
        // A cropped, oval, see-through picture and a rasterized part.
        #expect(xml.contains(#"<a:srcRect l="10000" t="0" r="10000" b="0"/>"#))
        #expect(xml.contains(#"prst="ellipse""#))
        #expect(xml.contains(#"<a:alphaModFix amt="50000"/>"#))
        #expect(xml.components(separatedBy: "<p:pic>").count - 1 == 2)
        // A native table with its cells.
        #expect(xml.contains("<a:tbl>"))
        #expect(xml.contains(#"<a:gridCol w="1905000"/>"#))
        #expect(xml.contains("<a:t>50 ms</a:t>"))
        // Notes as a notes slide; pictures stored once.
        let notes = try #require(files["ppt/notesSlides/notesSlide1.xml"].map { String(decoding: $0, as: UTF8.self) })
        #expect(notes.contains("Speaker notes here"))
        #expect(files.keys.filter { $0.hasPrefix("ppt/media/") }.count == 2)
    }

    @Test func packageIsComplete() throws {
        let (_, files) = try slideXML()
        for part in ["[Content_Types].xml", "_rels/.rels", "ppt/presentation.xml", "ppt/_rels/presentation.xml.rels",
                     "ppt/slides/_rels/slide1.xml.rels", "ppt/slideMasters/slideMaster1.xml", "ppt/slideLayouts/slideLayout1.xml",
                     "ppt/theme/theme1.xml", "ppt/notesMasters/notesMaster1.xml", "docProps/core.xml"] {
            #expect(files[part] != nil, "\(part)")
        }
        let presentation = String(decoding: files["ppt/presentation.xml"] ?? Data(), as: UTF8.self)
        #expect(presentation.contains(#"<p:sldSz cx="12192000" cy="6858000"/>"#))
        // Every part parses as XML.
        for (name, data) in files where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            #expect(XMLParser(data: data).parse(), "\(name)")
        }
    }
}

/// The self-contained page for browsers and Open WebUI.
struct HTMLDeckStandaloneTests {
    @Test func pageIsSelfContained() {
        let page = HTMLDeckStandalone.page(source: HTMLDeckExamples.editorial, title: "The <Quiet> Coast", library: ThemeLibrary())
        #expect(!page.contains("{{"))
        #expect(page.contains("<title>The &lt;Quiet&gt; Coast</title>"))
        #expect(page.contains("--bg:"))
        #expect(page.contains(".slide {"))
        #expect(page.contains("@media print"))
        #expect(page.contains("@page { size: 1280px 720px"))
        // Images keep their web addresses, since the browser fetches them itself.
        #expect(page.contains("https://images.unsplash.com/"))
        #expect(!page.contains("linda-image:"))
        // One script, allowed by its hash; nothing else loads.
        #expect(page.components(separatedBy: "<script").count == 2)
        #expect(page.contains("script-src \(HTMLDeckStandalone.scriptHash)"))
        #expect(!page.contains("<link"))
        #expect(!page.contains("@import"))
        #expect(page.components(separatedBy: "data-slide=").count - 1 == HTMLDeckParser.parse(HTMLDeckExamples.editorial).slides.count)
        #expect(page.contains(#"class="slide current""#))
    }

    @Test func slideScriptsNeverReachThePage() {
        let page = HTMLDeckStandalone.page(source: #"<section class="slide"><p onclick="x()">Hi</p><script>evil()</script></section>"#,
                                           title: "T", library: ThemeLibrary())
        #expect(!page.contains("evil()"))
        #expect(!page.contains("onclick"))
    }

    @Test func placeholdersFillOnce() {
        let page = HTMLDeckStandalone.fill(title: "{{SLIDES}}", theme: ":root{}", deckCSS: "", slides: "<section>{{TITLE}}</section>")
        #expect(page.contains("<title>{{SLIDES}}</title>"))
        #expect(page.contains("<section>{{TITLE}}</section>"))
    }
}

/// Reads the stored entries of a ZIP archive like ZipWriter's.
enum HTMLDeckZip {
    static func entries(_ zip: Data) -> [String: Data] {
        var out: [String: Data] = [:]
        let bytes = [UInt8](zip)
        var i = 0
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        while i + 30 <= bytes.count, u32(i) == 0x04034b50 {
            let size = u32(i + 18), nameLength = u16(i + 26), extra = u16(i + 28)
            let name = String(decoding: bytes[(i + 30)..<(i + 30 + nameLength)], as: UTF8.self)
            let start = i + 30 + nameLength + extra
            guard start + size <= bytes.count else { break }
            out[name] = Data(bytes[start..<(start + size)])
            i = start + size
        }
        return out
    }
}
