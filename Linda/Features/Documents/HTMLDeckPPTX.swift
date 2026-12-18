import Foundation
import ImageIO

// An HTML deck as an editable PowerPoint file, from each slide's measurement (HTMLDeckMeasure): boxes become
// rectangles, rounded rectangles and ellipses with their fills, gradients, borders and shadows; texts become text
// boxes at the same place with the same runs (font, size, weight, color, letter spacing, caps), lists keep their
// bullets or numbers, simple tables become native tables, images become pictures cropped as the slide crops them;
// what PowerPoint can't draw arrives as pictures of those parts (taken by the export). 1 CSS pixel is 9525 EMU,
// so the 1280×720 slide is PowerPoint's 13.333×7.5 inch widescreen page.

/// One slide for the writer: its measurement, the pictures of its rasters, and its speaker notes.
nonisolated struct HTMLDeckPPTXSlide: Sendable {
    var measurement: HTMLDeckMeasurement
    /// Pictures by raster id (`background` for the slide's own background): PNG bytes and where they go.
    var rasters: [String: HTMLDeckPicture]
    var notes: String
}

nonisolated struct HTMLDeckPicture: Sendable, Equatable {
    var data: Data
    var rect: HTMLDeckMeasurement.Rect
}

nonisolated enum HTMLDeckPPTX {
    static let emuPerPixel = 9525.0
    static func emu(_ px: Double) -> Int { Int((px * emuPerPixel).rounded()) }
    /// Hundredths of a point, from CSS pixels (1px is 0.75pt).
    static func centipoints(_ px: Double) -> Int { Int((px * 75).rounded()) }

    static let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
    static let ns = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main""#
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let group = #"<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>"#

    // MARK: Package

    /// The whole file. `images` are the pictures' bytes by the address the measurement reports (PNG or JPEG).
    static func write(title: String, slides: [HTMLDeckPPTXSlide], images: [String: Data]) -> Data {
        var zip = ZipWriter()
        let slides = slides.isEmpty ? [HTMLDeckPPTXSlide(measurement: HTMLDeckMeasurement(
            background: .init(color: "#FFFFFF", gradient: nil, raster: false), items: []), rasters: [:], notes: "")] : slides
        let notesCount = slides.filter { !$0.notes.isEmpty }.count
        var mediaFiles: [(name: String, data: Data)] = []
        var mediaBySource: [String: String] = [:]

        func media(_ data: Data, key: String?) -> String? {
            if let key, let name = mediaBySource[key] { return name }
            guard let ext = imageExtension(data) else { return nil }
            let name = "image\(mediaFiles.count + 1).\(ext)"
            mediaFiles.append((name, data))
            if let key { mediaBySource[key] = name }
            return name
        }

        var slideParts: [(xml: String, rels: [(String, String, String)])] = []
        for (offset, slide) in slides.enumerated() {
            var builder = SlideXML()
            builder.build(slide, images: images, media: media)
            var rels: [(String, String, String)] = [("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")]
            if !slide.notes.isEmpty { rels.append(("rId2", "notesSlide", "../notesSlides/notesSlide\(offset + 1).xml")) }
            for item in builder.media { rels.append((item.rId, "image", "../media/\(item.name)")) }
            slideParts.append((builder.xml, rels))
        }

        zip.add("[Content_Types].xml", contentTypes(slides: slides))
        zip.add("_rels/.rels", header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="\(relNS)/officeDocument" Target="ppt/presentation.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
        <Relationship Id="rId3" Type="\(relNS)/extended-properties" Target="docProps/app.xml"/>\
        </Relationships>
        """)
        let date = ISO8601DateFormatter().string(from: Date())
        zip.add("docProps/core.xml", header + """
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
        <dc:title>\(title.xmlEscaped)</dc:title><dc:creator>Linda</dc:creator>\
        <dcterms:created xsi:type="dcterms:W3CDTF">\(date)</dcterms:created>\
        <dcterms:modified xsi:type="dcterms:W3CDTF">\(date)</dcterms:modified></cp:coreProperties>
        """)
        zip.add("docProps/app.xml", header + """
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" \
        xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">\
        <Application>Linda</Application><PresentationFormat>Widescreen</PresentationFormat>\
        <Slides>\(slides.count)</Slides><Notes>\(notesCount)</Notes></Properties>
        """)

        var ids = ""
        for n in 0..<slides.count { ids += #"<p:sldId id="\#(256 + n)" r:id="rId\#(n + 2)"/>"# }
        let notesId = slides.count + 2
        let notesList = notesCount > 0 ? #"<p:notesMasterIdLst><p:notesMasterId r:id="rId\#(notesId)"/></p:notesMasterIdLst>"# : ""
        zip.add("ppt/presentation.xml", header + """
        <p:presentation \(ns) saveSubsetFonts="1">\
        <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>\(notesList)\
        <p:sldIdLst>\(ids)</p:sldIdLst>\
        <p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/>\
        <p:defaultTextStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr></p:defaultTextStyle></p:presentation>
        """)
        var presRels: [(String, String, String)] = [("rId1", "slideMaster", "slideMasters/slideMaster1.xml")]
        for n in 1...slides.count { presRels.append(("rId\(n + 1)", "slide", "slides/slide\(n).xml")) }
        var next = notesId
        if notesCount > 0 {
            presRels.append(("rId\(next)", "notesMaster", "notesMasters/notesMaster1.xml"))
            next += 1
        }
        presRels += [("rId\(next)", "presProps", "presProps.xml"), ("rId\(next + 1)", "viewProps", "viewProps.xml"),
                     ("rId\(next + 2)", "theme", "theme/theme1.xml"), ("rId\(next + 3)", "tableStyles", "tableStyles.xml")]
        zip.add("ppt/_rels/presentation.xml.rels", rels(presRels))
        zip.add("ppt/presProps.xml", header + "<p:presentationPr \(ns)/>")
        zip.add("ppt/viewProps.xml", header + """
        <p:viewPr \(ns)><p:normalViewPr><p:restoredLeft sz="15620"/><p:restoredTop sz="94660"/></p:normalViewPr>\
        <p:gridSpacing cx="76200" cy="76200"/></p:viewPr>
        """)
        zip.add("ppt/tableStyles.xml", header + #"<a:tblStyleLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" def="{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"/>"#)
        zip.add("ppt/theme/theme1.xml", theme)
        zip.add("ppt/slideMasters/slideMaster1.xml", master)
        zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([
            ("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "theme", "../theme/theme1.xml"),
        ]))
        zip.add("ppt/slideLayouts/slideLayout1.xml", layout)
        zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")]))
        if notesCount > 0 {
            zip.add("ppt/theme/theme2.xml", theme)
            zip.add("ppt/notesMasters/notesMaster1.xml", notesMaster)
            zip.add("ppt/notesMasters/_rels/notesMaster1.xml.rels", rels([("rId1", "theme", "../theme/theme2.xml")]))
        }
        for (offset, part) in slideParts.enumerated() {
            let n = offset + 1
            zip.add("ppt/slides/slide\(n).xml", part.xml)
            zip.add("ppt/slides/_rels/slide\(n).xml.rels", rels(part.rels))
            let notes = slides[offset].notes
            if !notes.isEmpty {
                zip.add("ppt/notesSlides/notesSlide\(n).xml", notesSlide(notes))
                zip.add("ppt/notesSlides/_rels/notesSlide\(n).xml.rels", rels([
                    ("rId1", "notesMaster", "../notesMasters/notesMaster1.xml"), ("rId2", "slide", "../slides/slide\(n).xml"),
                ]))
            }
        }
        for file in mediaFiles { zip.add("ppt/media/\(file.name)", data: file.data) }
        return zip.finish()
    }

    static func imageExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8]) { return "jpeg" }
        return nil
    }

    private static func contentTypes(slides: [HTMLDeckPPTXSlide]) -> String {
        let pml = "application/vnd.openxmlformats-officedocument.presentationml"
        var xml = header + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Default Extension="png" ContentType="image/png"/>\
        <Default Extension="jpeg" ContentType="image/jpeg"/>\
        <Override PartName="/ppt/presentation.xml" ContentType="\(pml).presentation.main+xml"/>\
        <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="\(pml).slideMaster+xml"/>\
        <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="\(pml).slideLayout+xml"/>\
        <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>\
        <Override PartName="/ppt/presProps.xml" ContentType="\(pml).presProps+xml"/>\
        <Override PartName="/ppt/viewProps.xml" ContentType="\(pml).viewProps+xml"/>\
        <Override PartName="/ppt/tableStyles.xml" ContentType="\(pml).tableStyles+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
        <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
        """
        if slides.contains(where: { !$0.notes.isEmpty }) {
            xml += #"<Override PartName="/ppt/theme/theme2.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>"#
            xml += #"<Override PartName="/ppt/notesMasters/notesMaster1.xml" ContentType="\#(pml).notesMaster+xml"/>"#
        }
        for (offset, slide) in slides.enumerated() {
            xml += #"<Override PartName="/ppt/slides/slide\#(offset + 1).xml" ContentType="\#(pml).slide+xml"/>"#
            if !slide.notes.isEmpty {
                xml += #"<Override PartName="/ppt/notesSlides/notesSlide\#(offset + 1).xml" ContentType="\#(pml).notesSlide+xml"/>"#
            }
        }
        return xml + "</Types>"
    }

    static func rels(_ items: [(String, String, String)]) -> String {
        var xml = header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
        for (id, type, target) in items {
            xml += #"<Relationship Id="\#(id)" Type="\#(relNS)/\#(type)" Target="\#(target)"/>"#
        }
        return xml + "</Relationships>"
    }

    static let theme: String = {
        let fill = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let line = #"<a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>"#
        let effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        func color(_ name: String, _ hex: String) -> String { #"<a:\#(name)><a:srgbClr val="\#(hex)"/></a:\#(name)>"# }
        let font = #"<a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/>"#
        return header + """
        <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Linda"><a:themeElements>\
        <a:clrScheme name="Linda">\(color("dk1", "191919"))\(color("lt1", "FFFFFF"))\(color("dk2", "2F4B6E"))\(color("lt2", "F4F4F2"))\
        \(color("accent1", "2F4B6E"))\(color("accent2", "C2643F"))\(color("accent3", "5E8A6B"))\(color("accent4", "8A4F86"))\
        \(color("accent5", "C08A1E"))\(color("accent6", "2F7FB8"))\(color("hlink", "2F4B6E"))\(color("folHlink", "8A4F86"))</a:clrScheme>\
        <a:fontScheme name="Linda"><a:majorFont>\(font)</a:majorFont><a:minorFont>\(font)</a:minorFont></a:fontScheme>\
        <a:fmtScheme name="Linda"><a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst>\
        <a:lnStyleLst>\(line)\(line)\(line)</a:lnStyleLst>\
        <a:effectStyleLst>\(effect)\(effect)\(effect)</a:effectStyleLst>\
        <a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme>\
        </a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>
        """
    }()

    static let clrMap = #"<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>"#

    static let master: String = header + """
    <p:sldMaster \(ns)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>\
    <p:spTree>\(group)</p:spTree></p:cSld>\(clrMap)\
    <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>\
    <p:txStyles><p:titleStyle><a:lvl1pPr><a:defRPr sz="4400"/></a:lvl1pPr></p:titleStyle>\
    <p:bodyStyle><a:lvl1pPr><a:defRPr sz="2000"/></a:lvl1pPr></p:bodyStyle>\
    <p:otherStyle><a:defPPr><a:defRPr lang="en-US"/></a:defPPr></p:otherStyle></p:txStyles></p:sldMaster>
    """

    static let layout: String = header + """
    <p:sldLayout \(ns) type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>\(group)</p:spTree></p:cSld>\
    <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
    """

    static let notesMaster: String = header + """
    <p:notesMaster \(ns)><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>\(group)\
    <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr>\
    <p:nvPr><p:ph type="sldImg" idx="2"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="1143000"/><a:ext cx="5486400" cy="3086100"/></a:xfrm>\
    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln w="12700"><a:solidFill><a:prstClr val="black"/></a:solidFill></a:ln></p:spPr></p:sp>\
    <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr>\
    <p:nvPr><p:ph type="body" sz="quarter" idx="3"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="4400550"/><a:ext cx="5486400" cy="3600450"/></a:xfrm>\
    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="45720" rIns="91440" bIns="45720" rtlCol="0"/>\
    <a:lstStyle/><a:p><a:r><a:rPr lang="en-US"/><a:t>Notes</a:t></a:r></a:p></p:txBody></p:sp>\
    </p:spTree></p:cSld>\(clrMap)\
    <p:notesStyle><a:lvl1pPr marL="0" algn="l"><a:defRPr sz="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill>\
    <a:latin typeface="+mn-lt"/></a:defRPr></a:lvl1pPr></p:notesStyle></p:notesMaster>
    """

    static func notesSlide(_ notes: String) -> String {
        let paragraphs = notes.components(separatedBy: "\n").map { line in
            line.isEmpty ? #"<a:p><a:endParaRPr lang="en-US"/></a:p>"#
                : #"<a:p><a:r><a:rPr lang="en-US" dirty="0"/><a:t>\#(line.xmlEscaped)</a:t></a:r></a:p>"#
        }.joined()
        return header + """
        <p:notes \(ns)><p:cSld><p:spTree>\(group)\
        <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>\
        <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr>\
        <p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/>\
        <p:txBody><a:bodyPr/><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>\
        </p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>
        """
    }

    // MARK: Colors, fonts and gradients

    /// A computed CSS color: `rgb()`, `rgba()` (comma or space separated), `color(srgb r g b / a)`, hex or a name.
    static func color(_ text: String?) -> SlideColor? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty, text != "transparent" else { return nil }
        if text.hasPrefix("color(") {
            let inner = text.dropFirst(6).prefix { $0 != ")" }
            let parts = inner.split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
            guard parts.count >= 4, ["srgb", "display-p3", "srgb-linear"].contains(parts[0]),
                  let r = Double(parts[1]), let g = Double(parts[2]), let b = Double(parts[3]) else { return nil }
            var a = 1.0
            if parts.count > 4 {
                let raw = parts[4]
                if raw.hasSuffix("%"), let v = Double(raw.dropLast()) { a = v / 100 } else if let v = Double(raw) { a = v }
            }
            return SlideColor(red: r, green: g, blue: b, alpha: a)
        }
        return SlideColor(text)
    }

    /// `<a:srgbClr>` with an alpha when it's translucent.
    static func srgb(_ color: SlideColor, opacity: Double = 1) -> String {
        let alpha = color.alpha * opacity
        if alpha >= 0.999 { return #"<a:srgbClr val="\#(color.hex)"/>"# }
        return #"<a:srgbClr val="\#(color.hex)"><a:alpha val="\#(Int((max(0, alpha) * 100_000).rounded()))"/></a:srgbClr>"#
    }

    static func solidFill(_ color: SlideColor, opacity: Double = 1) -> String {
        "<a:solidFill>\(srgb(color, opacity: opacity))</a:solidFill>"
    }

    /// A gradient stop.
    struct Stop: Equatable { var color: SlideColor; var position: Double }

    /// Reads `linear-gradient(…)` as computed: its CSS angle (180 is top to bottom) and stops (positions 0…1).
    static func linearGradient(_ text: String) -> (angle: Double, stops: [Stop])? {
        guard let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), open < close else { return nil }
        var args: [String] = []
        var depth = 0, current = ""
        for ch in text[text.index(after: open)..<close] {
            if ch == "(" { depth += 1 }
            if ch == ")" { depth -= 1 }
            if ch == ",", depth == 0 { args.append(current.trimmingCharacters(in: .whitespaces)); current = "" } else { current.append(ch) }
        }
        args.append(current.trimmingCharacters(in: .whitespaces))
        var angle = 180.0
        if let first = args.first {
            if first.hasPrefix("to ") {
                let words = Set(first.dropFirst(3).split(separator: " ").map(String.init))
                let x: Double = words.contains("right") ? 1 : words.contains("left") ? -1 : 0
                let y: Double = words.contains("bottom") ? 1 : words.contains("top") ? -1 : 0
                var degrees = atan2(x, -y) * 180 / .pi
                if degrees < 0 { degrees += 360 }
                angle = degrees
                args.removeFirst()
            } else if first.hasSuffix("deg"), let v = Double(first.dropLast(3)) {
                angle = v; args.removeFirst()
            } else if first.hasSuffix("turn"), let v = Double(first.dropLast(4)) {
                angle = v * 360; args.removeFirst()
            } else if first.hasSuffix("rad"), let v = Double(first.dropLast(3)) {
                angle = v * 180 / .pi; args.removeFirst()
            }
        }
        var stops: [(SlideColor, Double?)] = []
        for arg in args {
            // The color, then any position after it.
            var colorPart = arg, position: Double?
            if let paren = arg.lastIndex(of: ")") {
                colorPart = String(arg[...paren])
                let rest = arg[arg.index(after: paren)...].split(separator: " ")
                if let p = rest.first, p.hasSuffix("%"), let v = Double(p.dropLast()) { position = v / 100 }
            } else {
                let parts = arg.split(separator: " ")
                colorPart = String(parts.first ?? "")
                if parts.count > 1, parts[1].hasSuffix("%"), let v = Double(parts[1].dropLast()) { position = v / 100 }
            }
            if let c = color(colorPart) { stops.append((c, position)) }
        }
        guard stops.count >= 2 else { return nil }
        let count = stops.count
        let filled = stops.enumerated().map { i, stop in Stop(color: stop.0, position: stop.1 ?? Double(i) / Double(count - 1)) }
        return (angle, filled)
    }

    /// `<a:gradFill>` for a CSS linear gradient. DrawingML's angle runs clockwise from left-to-right; CSS's from
    /// bottom-to-top.
    static func gradientFill(_ text: String, opacity: Double = 1) -> String? {
        guard let (angle, stops) = linearGradient(text) else { return nil }
        var ang = (angle - 90).truncatingRemainder(dividingBy: 360)
        if ang < 0 { ang += 360 }
        let list = stops.map { #"<a:gs pos="\#(Int((min(max($0.position, 0), 1) * 100_000).rounded()))">\#(srgb($0.color, opacity: opacity))</a:gs>"# }
            .joined()
        return #"<a:gradFill rotWithShape="1"><a:gsLst>\#(list)</a:gsLst><a:lin ang="\#(Int((ang * 60_000).rounded()))" scaled="0"/></a:gradFill>"#
    }

    /// The typeface PowerPoint gets for a CSS font family and weight, and whether it's bold: system families become
    /// the closest common font; Helvetica Neue and Avenir Next keep their light and medium faces.
    static func typeface(_ family: String, weight: Int) -> (name: String, bold: Bool) {
        let first = family.split(separator: ",").first.map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        } ?? ""
        let key = first.lowercased()
        let base: String
        switch key {
        case "-apple-system", "system-ui", "blinkmacsystemfont", "sf pro", "sf pro text", "sf pro display", "sans-serif",
             "ui-sans-serif", "ui-rounded", "sf pro rounded", "helvetica", "helvetica neue", "arial", "":
            base = "Helvetica Neue"
        case "new york", "ui-serif", "serif", "times", "times new roman":
            base = "Georgia"
        case "ui-monospace", "sf mono", "monospace", "menlo", "courier", "courier new", "monaco":
            base = "Menlo"
        default:
            base = SlideFont(first)?.familyName ?? first
        }
        switch base {
        case "Helvetica Neue":
            if weight <= 300 { return ("Helvetica Neue Light", false) }
            if weight == 500 { return ("Helvetica Neue Medium", false) }
        case "Avenir Next":
            if weight == 500 { return ("Avenir Next Medium", false) }
            if weight == 600 { return ("Avenir Next Demi Bold", false) }
            if weight >= 800 { return ("Avenir Next Heavy", false) }
        default: break
        }
        return (base, weight >= 600)
    }

    static func numbering(_ style: String?) -> String {
        switch style ?? "decimal" {
        case "lower-alpha", "lower-latin": "alphaLcPeriod"
        case "upper-alpha", "upper-latin": "alphaUcPeriod"
        case "lower-roman": "romanLcPeriod"
        case "upper-roman": "romanUcPeriod"
        default: "arabicPeriod"
        }
    }

    // MARK: Text

    /// The `<a:p>` paragraphs of a text.
    static func paragraphs(_ text: HTMLDeckMeasurement.Text) -> String {
        var xml = ""
        let numberStart = text.paragraphs.first { $0.bullet?.kind == "number" }?.bullet?.start ?? 1
        for paragraph in text.paragraphs {
            var pPr = #"<a:pPr algn="\#(paragraph.align)""#
            if paragraph.indent > 0.5 {
                pPr += paragraph.bullet != nil ? #" marL="\#(emu(paragraph.indent))" indent="\#(-emu(paragraph.indent))""#
                    : #" marL="\#(emu(paragraph.indent))" indent="0""#
            }
            pPr += ">"
            if paragraph.lineHeight > 0 { pPr += #"<a:lnSpc><a:spcPts val="\#(centipoints(paragraph.lineHeight))"/></a:lnSpc>"# }
            pPr += #"<a:spcBef><a:spcPts val="\#(centipoints(paragraph.spaceBefore))"/></a:spcBef>"#
            if let bullet = paragraph.bullet {
                if let c = color(bullet.color) { pPr += "<a:buClr>\(srgb(c))</a:buClr>" }
                if bullet.kind == "number" {
                    pPr += #"<a:buFont typeface="+mj-lt"/><a:buAutoNum type="\#(numbering(bullet.style))" startAt="\#(numberStart)"/>"#
                } else {
                    pPr += #"<a:buFont typeface="Arial"/><a:buChar char="\#((bullet.char ?? "•").xmlEscaped)"/>"#
                }
            } else {
                pPr += "<a:buNone/>"
            }
            pPr += "</a:pPr>"
            var body = ""
            var lastSize = paragraph.runs.first { $0.br != true }?.size ?? 18
            for run in paragraph.runs {
                if run.br == true {
                    body += #"<a:br><a:rPr lang="en-US" sz="\#(centipoints(lastSize))"/></a:br>"#
                    continue
                }
                lastSize = run.size
                body += "<a:r>\(runProperties(run))<a:t>\(run.text.xmlEscaped)</a:t></a:r>"
            }
            xml += "<a:p>\(pPr)\(body)<a:endParaRPr lang=\"en-US\" sz=\"\(centipoints(lastSize))\" dirty=\"0\"/></a:p>"
        }
        return xml
    }

    static func runProperties(_ run: HTMLDeckMeasurement.Run) -> String {
        let face = typeface(run.font, weight: run.weight)
        var attributes = #"lang="en-US" sz="\#(max(100, centipoints(run.size)))""#
        if face.bold { attributes += #" b="1""# }
        if run.italic { attributes += #" i="1""# }
        if run.underline { attributes += #" u="sng""# }
        if run.strike { attributes += #" strike="sngStrike""# }
        if abs(run.spacing) > 0.05 { attributes += #" spc="\#(centipoints(run.spacing))""# }
        if run.caps { attributes += #" cap="all""# }
        attributes += #" dirty="0""#
        let fill = color(run.color).map { solidFill($0, opacity: run.opacity) } ?? ""
        let font = face.name.xmlEscaped
        return #"<a:rPr \#(attributes)>\#(fill)<a:latin typeface="\#(font)"/><a:ea typeface="\#(font)"/><a:cs typeface="\#(font)"/></a:rPr>"#
    }

    // MARK: Slide

    struct SlideXML {
        private(set) var shapes = ""
        private(set) var background = ""
        private(set) var media: [(rId: String, name: String)] = []
        private var nextId = 2

        var xml: String {
            HTMLDeckPPTX.header + """
            <p:sld \(HTMLDeckPPTX.ns)><p:cSld>\(background)<p:spTree>\(HTMLDeckPPTX.group)\(shapes)</p:spTree></p:cSld>\
            <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
            """
        }

        private mutating func id() -> Int {
            defer { nextId += 1 }
            return nextId
        }

        private mutating func rId(for name: String) -> String {
            if let existing = media.first(where: { $0.name == name }) { return existing.rId }
            let rId = "rId\(media.count + 3)"
            media.append((rId, name))
            return rId
        }

        static func xfrm(_ r: HTMLDeckMeasurement.Rect) -> String {
            #"<a:xfrm><a:off x="\#(emu(r.x))" y="\#(emu(r.y))"/><a:ext cx="\#(max(emu(r.w), 1))" cy="\#(max(emu(r.h), 1))"/></a:xfrm>"#
        }

        static func geometry(radius: Double, ellipse: Bool, rect: HTMLDeckMeasurement.Rect) -> String {
            if ellipse { return #"<a:prstGeom prst="ellipse"><a:avLst/></a:prstGeom>"# }
            let side = min(rect.w, rect.h)
            guard radius > 0.5, side > 0 else { return #"<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>"# }
            let adj = Int(min(50_000, (radius / side * 100_000).rounded()))
            return #"<a:prstGeom prst="roundRect"><a:avLst><a:gd name="adj" fmla="val \#(adj)"/></a:avLst></a:prstGeom>"#
        }

        static func line(_ line: HTMLDeckMeasurement.Line?, opacity: Double) -> String {
            guard let line, let c = HTMLDeckPPTX.color(line.color), line.width > 0 else { return "<a:ln><a:noFill/></a:ln>" }
            let dash: String
            switch line.dash {
            case "dashed": dash = #"<a:prstDash val="dash"/>"#
            case "dotted": dash = #"<a:prstDash val="sysDot"/>"#
            default: dash = ""
            }
            return #"<a:ln w="\#(emu(line.width))">\#(HTMLDeckPPTX.solidFill(c, opacity: opacity))\#(dash)</a:ln>"#
        }

        mutating func build(_ slide: HTMLDeckPPTXSlide, images: [String: Data], media add: (Data, String?) -> String?) {
            let m = slide.measurement
            if m.background.raster, let picture = slide.rasters["background"], let name = add(picture.data, nil) {
                background = #"<p:bg><p:bgPr><a:blipFill dpi="0" rotWithShape="1"><a:blip r:embed="\#(rId(for: name))"/><a:srcRect/><a:stretch><a:fillRect/></a:stretch></a:blipFill><a:effectLst/></p:bgPr></p:bg>"#
            } else if let gradient = m.background.gradient, let fill = HTMLDeckPPTX.gradientFill(gradient) {
                background = "<p:bg><p:bgPr>\(fill)<a:effectLst/></p:bgPr></p:bg>"
            } else {
                let c = HTMLDeckPPTX.color(m.background.color)?.over(.white) ?? .white
                background = "<p:bg><p:bgPr>\(HTMLDeckPPTX.solidFill(c))<a:effectLst/></p:bgPr></p:bg>"
            }
            // Painted in order: by stacking level, then as the page has them.
            let ordered = m.items.enumerated().sorted { ($0.element.z, $0.offset) < ($1.element.z, $1.offset) }.map(\.element)
            for item in ordered {
                switch item.type {
                case "shape": if let shape = item.shape { addShape(shape, rect: item.rect, name: item.name) }
                case "text": if let text = item.text { addText(text, rect: item.rect, name: item.name) }
                case "image":
                    if let image = item.image, let data = images[image.src], let name = add(data, image.src) {
                        addPicture(name: name, rect: item.rect, crop: image.crop, radius: image.radius, ellipse: image.ellipse,
                                   opacity: image.opacity, label: item.name ?? "Picture")
                    }
                case "raster":
                    if let id = item.raster, let picture = slide.rasters[id], let name = add(picture.data, nil) {
                        addPicture(name: name, rect: picture.rect, crop: [0, 0, 0, 0], radius: 0, ellipse: false, opacity: 1,
                                   label: item.name ?? "Graphic")
                    }
                case "table": if let table = item.table { addTable(table, rect: item.rect) }
                default: continue
                }
            }
        }

        mutating func addShape(_ shape: HTMLDeckMeasurement.Shape, rect: HTMLDeckMeasurement.Rect, name: String?) {
            guard rect.w > 0.1, rect.h > 0.1 else { return }
            let opacity = shape.opacity
            var fill = "<a:noFill/>"
            if let gradient = shape.gradient, let g = HTMLDeckPPTX.gradientFill(gradient, opacity: opacity) {
                fill = g
            } else if let c = HTMLDeckPPTX.color(shape.fill), c.alpha * opacity > 0.001 {
                fill = HTMLDeckPPTX.solidFill(c, opacity: opacity)
            }
            var effects = "<a:effectLst/>"
            if let shadow = shape.shadow, let c = HTMLDeckPPTX.color(shadow.color) {
                let dist = (shadow.x * shadow.x + shadow.y * shadow.y).squareRoot()
                var dir = atan2(shadow.y, shadow.x) * 180 / .pi
                if dir < 0 { dir += 360 }
                effects = #"<a:effectLst><a:outerShdw blurRad="\#(emu(shadow.blur * 0.75))" dist="\#(emu(dist))" dir="\#(Int((dir * 60_000).rounded()))" algn="ctr" rotWithShape="0">\#(HTMLDeckPPTX.srgb(c, opacity: opacity))</a:outerShdw></a:effectLst>"#
            }
            if fill != "<a:noFill/>" || shape.line != nil || shape.shadow != nil {
                // A CSS border is inside the box; a PowerPoint line is centered on the edge.
                var r = rect
                if let line = shape.line {
                    r = .init(x: rect.x + line.width / 2, y: rect.y + line.width / 2, w: max(0.5, rect.w - line.width),
                              h: max(0.5, rect.h - line.width))
                }
                let geometry = Self.geometry(radius: max(0, shape.radius - (shape.line?.width ?? 0) / 2), ellipse: shape.ellipse, rect: r)
                shapes += """
                <p:sp><p:nvSpPr><p:cNvPr id="\(id())" name="\((name ?? "Shape").xmlEscaped)"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>\
                <p:spPr>\(Self.xfrm(r))\(geometry)\(fill)\(Self.line(shape.line, opacity: opacity))\(effects)</p:spPr></p:sp>
                """
            }
            // Borders that differ by side: a thin bar for each.
            if let sides = shape.sides {
                for (index, side) in sides.enumerated() {
                    guard let side, let c = HTMLDeckPPTX.color(side.color) else { continue }
                    let bar: HTMLDeckMeasurement.Rect
                    switch index {
                    case 0: bar = .init(x: rect.x, y: rect.y, w: rect.w, h: side.width)
                    case 1: bar = .init(x: rect.x + rect.w - side.width, y: rect.y, w: side.width, h: rect.h)
                    case 2: bar = .init(x: rect.x, y: rect.y + rect.h - side.width, w: rect.w, h: side.width)
                    default: bar = .init(x: rect.x, y: rect.y, w: side.width, h: rect.h)
                    }
                    shapes += """
                    <p:sp><p:nvSpPr><p:cNvPr id="\(id())" name="Border"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>\
                    <p:spPr>\(Self.xfrm(bar))<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>\(HTMLDeckPPTX.solidFill(c, opacity: opacity))<a:ln><a:noFill/></a:ln></p:spPr></p:sp>
                    """
                }
            }
        }

        mutating func addText(_ text: HTMLDeckMeasurement.Text, rect: HTMLDeckMeasurement.Rect, name: String?) {
            guard text.paragraphs.contains(where: { $0.runs.contains { $0.br != true } }) else { return }
            // PowerPoint's fonts can be a little wider than the slide's: one line never wraps, and a longer text gets
            // a little more room (on the side its alignment leaves free).
            let single = text.lines <= 1 && text.paragraphs.count == 1
            var r = rect
            // As much wider as PowerPoint's fonts are, so the lines break where the slide's do. One line gets more
            // room still, since some readers (Quick Look among them) wrap even a box that says not to.
            let ratio = min(max(text.widthRatio ?? 1, 1), 1.3)
            let extra = rect.w * (ratio - 1) + (single ? rect.w * 0.08 + 10 : min(16, rect.w * 0.015 + 3))
            do {
                switch text.paragraphs.first?.align {
                case "ctr": r.x -= extra / 2; r.w += extra
                case "r": r.x -= extra; r.w += extra
                default: r.w += extra
                }
            }
            let label = name.map { "Text \($0)" } ?? "Text"
            shapes += """
            <p:sp><p:nvSpPr><p:cNvPr id="\(id())" name="\(label.xmlEscaped)"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>\
            <p:spPr>\(Self.xfrm(r))<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>\
            <p:txBody><a:bodyPr wrap="\(single ? "none" : "square")" lIns="0" tIns="0" rIns="0" bIns="0" anchor="\(text.anchor)" rtlCol="0"><a:noAutofit/></a:bodyPr>\
            <a:lstStyle/>\(HTMLDeckPPTX.paragraphs(text))</p:txBody></p:sp>
            """
        }

        mutating func addPicture(name: String, rect: HTMLDeckMeasurement.Rect, crop: [Double], radius: Double, ellipse: Bool,
                                 opacity: Double, label: String) {
            guard rect.w > 0.5, rect.h > 0.5 else { return }
            let rId = rId(for: name)
            func pct(_ v: Double) -> Int { Int((max(0, v) * 100_000).rounded()) }
            let c = crop.count == 4 ? crop : [0, 0, 0, 0]
            let src = c.allSatisfy({ abs($0) < 0.0001 }) ? "<a:srcRect/>"
                : #"<a:srcRect l="\#(pct(c[0]))" t="\#(pct(c[1]))" r="\#(pct(c[2]))" b="\#(pct(c[3]))"/>"#
            let alpha = opacity < 0.999 ? #"<a:alphaModFix amt="\#(pct(opacity))"/>"# : ""
            let title = String(label.prefix(60))
            shapes += """
            <p:pic><p:nvPicPr><p:cNvPr id="\(id())" name="\(title.xmlEscaped)" descr="\(label.xmlEscaped)"/>\
            <p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>\
            <p:blipFill><a:blip r:embed="\(rId)">\(alpha)</a:blip>\(src)<a:stretch><a:fillRect/></a:stretch></p:blipFill>\
            <p:spPr>\(Self.xfrm(rect))\(Self.geometry(radius: radius, ellipse: ellipse, rect: rect))</p:spPr></p:pic>
            """
        }

        mutating func addTable(_ table: HTMLDeckMeasurement.Table, rect: HTMLDeckMeasurement.Rect) {
            guard !table.rows.isEmpty, !table.columns.isEmpty else { return }
            let grid = table.columns.map { #"<a:gridCol w="\#(emu($0))"/>"# }.joined()
            func ln(_ tag: String, _ line: HTMLDeckMeasurement.Line?) -> String {
                guard let line, let c = HTMLDeckPPTX.color(line.color) else { return "<a:\(tag) w=\"0\"><a:noFill/></a:\(tag)>" }
                return #"<a:\#(tag) w="\#(emu(line.width))">\#(HTMLDeckPPTX.solidFill(c))</a:\#(tag)>"#
            }
            var rows = ""
            for row in table.rows {
                var cells = ""
                for cell in row.cells {
                    let p = cell.padding.count == 4 ? cell.padding : [0, 0, 0, 0]
                    let b = cell.borders.count == 4 ? cell.borders : [nil, nil, nil, nil]
                    let fill = HTMLDeckPPTX.color(cell.fill).map { HTMLDeckPPTX.solidFill($0) } ?? "<a:noFill/>"
                    let text = HTMLDeckPPTX.paragraphs(cell.text)
                    let body = cell.text.paragraphs.contains { !$0.runs.isEmpty } ? text : #"<a:p><a:endParaRPr lang="en-US"/></a:p>"#
                    cells += """
                    <a:tc><a:txBody><a:bodyPr/><a:lstStyle/>\(body)</a:txBody>\
                    <a:tcPr marL="\(emu(p[3]))" marR="\(emu(p[1]))" marT="\(emu(p[0]))" marB="\(emu(p[2]))" anchor="\(cell.text.anchor)">\
                    \(ln("lnL", b[3]))\(ln("lnR", b[1]))\(ln("lnT", b[0]))\(ln("lnB", b[2]))\(fill)</a:tcPr></a:tc>
                    """
                }
                rows += #"<a:tr h="\#(emu(row.height))">\#(cells)</a:tr>"#
            }
            shapes += """
            <p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="\(id())" name="Table"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>\
            <p:xfrm><a:off x="\(emu(rect.x))" y="\(emu(rect.y))"/><a:ext cx="\(emu(rect.w))" cy="\(emu(rect.h))"/></p:xfrm>\
            <a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr firstRow="0" bandRow="0"/>\
            <a:tblGrid>\(grid)</a:tblGrid>\(rows)</a:tbl></a:graphicData></a:graphic></p:graphicFrame>
            """
        }
    }
}
