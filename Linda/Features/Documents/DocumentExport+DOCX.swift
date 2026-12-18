import Foundation

extension DocumentExport {
    /// The document as a Word file (.docx) that opens in Word, Pages and LibreOffice, with real
    /// headings, lists, tables and links, and the title in its properties.
    ///
    /// The theme carries over as Word styles: page color (Word shows it in Print Layout and prints it only when
    /// "Print background colors" is on), fonts by name (Word substitutes ones the reader doesn't have; Linda's
    /// system designs become Aptos, Georgia and Menlo), text, link and heading colors, the heading style, the
    /// measure as page margins, callouts as tinted, bordered paragraphs (without their icons), page breaks and
    /// the cover page. Charts, diagrams and figures' images are pictures from `assets` (DocumentAssets), with
    /// their captions; a chart without one is written as a table of its data.
    static func docx(title: String, markdown: String, library: ThemeLibrary = ThemeLibrary.current, assets: [String: DocAsset] = [:]) -> Data {
        let (theme, cover, blocks) = prepared(title: title, markdown: markdown, library: library)
        var writer = WordWriter(theme: theme, assets: assets)
        if let cover { writer.writeCover(cover) }
        writer.write(blocks)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)

        var zip = ZipWriter()
        zip.add("[Content_Types].xml", WordPackage.contentTypes)
        zip.add("_rels/.rels", WordPackage.packageRelationships)
        zip.add("word/document.xml", writer.documentXML)
        zip.add("word/styles.xml", WordPackage.styles(theme))
        zip.add("word/numbering.xml", writer.numberingXML)
        zip.add("word/settings.xml", WordPackage.settings(background: theme.palette.background.hex != "FFFFFF"))
        zip.add("word/_rels/document.xml.rels", writer.relationshipsXML)
        for item in writer.media { zip.add("word/media/\(item.name)", data: item.data) }
        zip.add("docProps/core.xml", WordPackage.core(title: name.isEmpty ? "Untitled" : name))
        zip.add("docProps/app.xml", WordPackage.app)
        return zip.finish()
    }
}

/// Builds WordprocessingML for parsed Markdown: the body, the numbering for its lists and the
/// relationships for its links.
private struct WordWriter {
    let theme: DocResolvedTheme
    private var body = ""
    /// Numbered lists, each with its own `w:num` so its numbering restarts: (num id, level, start).
    private var numberedLists: [(id: Int, level: Int, start: Int)] = []
    private var hyperlinks: [(id: String, url: String)] = []
    private var nextNumID = 2 // 1 is the shared bullet list.

    static let bulletNumID = 1
    static let bulletAbstract = 0
    static let decimalAbstract = 1
    /// Indentation per list or quote level, in twentieths of a point.
    static let levelIndent = 360
    /// The side margin for the theme's measure, in twentieths of a point.
    var sideMargin: Int { Int((12240 - theme.measure.pageInches * 1440) / 2) }
    /// The text width on a Letter page, in twentieths of a point.
    var textWidth: Int { 12240 - 2 * sideMargin }

    let assets: [String: DocAsset]
    /// Pictures in the package: relationship id, file name under word/media, PNG data.
    private(set) var media: [(id: String, name: String, data: Data)] = []
    private var pictureCount = 0

    init(theme: DocResolvedTheme, assets: [String: DocAsset] = [:]) {
        self.theme = theme
        self.assets = assets
    }

    /// A cover page: the title, subtitle, an accent rule and the author and date, then a page break.
    mutating func writeCover(_ cover: DocumentExport.ExportCover) {
        body += "<w:p><w:pPr><w:pStyle w:val=\"Title\"/><w:spacing w:before=\"3600\" w:after=\"200\"/></w:pPr>\(runs(cover.title))</w:p>"
        if let subtitle = cover.subtitle {
            body += "<w:p><w:pPr><w:pStyle w:val=\"Subtitle\"/></w:pPr>\(runs(subtitle))</w:p>"
        }
        body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"24\" w:space=\"1\" w:color=\"\(theme.palette.accent.hex)\"/></w:pBdr>"
            + "<w:ind w:right=\"\(textWidth - 1000)\"/><w:spacing w:after=\"360\"/></w:pPr></w:p>"
        if let meta = cover.meta {
            body += "<w:p><w:pPr><w:pStyle w:val=\"Subtitle\"/></w:pPr><w:r><w:rPr><w:sz w:val=\"21\"/></w:rPr>"
                + "<w:t xml:space=\"preserve\">\(meta.xmlEscaped)</w:t></w:r></w:p>"
        }
        body += Self.pageBreak
    }

    static let pageBreak = "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>"

    private struct Context {
        var quoteDepth = 0
        /// The list level a paragraph sits in (-1 outside lists).
        var listLevel = -1
    }

    mutating func write(_ blocks: [DocumentMarkdown.Block]) {
        write(blocks, Context())
        if case .table = blocks.last { body += "<w:p/>" }
    }

    private mutating func write(_ blocks: [DocumentMarkdown.Block], _ context: Context) {
        for block in blocks { write(block, context) }
    }

    private func indentLeft(_ context: Context) -> Int {
        context.quoteDepth * Self.levelIndent + (context.listLevel + 1) * Self.levelIndent * 2
    }

    private mutating func write(_ block: DocumentMarkdown.Block, _ context: Context) {
        switch block {
        case .heading(let level, let text):
            paragraph(style: "Heading\(level)", indent: context.listLevel >= 0 || context.quoteDepth > 0 ? indentLeft(context) : nil,
                      runs: runs(text))
        case .paragraph(let text):
            let style = context.quoteDepth > 0 ? "Quote" : context.listLevel >= 0 ? "ListParagraph" : nil
            let indent = context.quoteDepth > 1 || context.listLevel >= 0 ? indentLeft(context) : nil
            paragraph(style: style, indent: indent, runs: runs(text))
        case .code(let language, let text) where DocRichBlock(language: language) != nil:
            writeDrawn(language, text, context)
        case .code(let language, let text) where DocExtraBlock(language: language) != nil:
            writeExtra(language, text, context)
        case .code(_, let text):
            let lines = text.components(separatedBy: "\n")
            let content = lines.enumerated().map { n, line in
                (n > 0 ? "<w:r><w:br/></w:r>" : "") + codeLine(line)
            }.joined()
            let indent = context.listLevel >= 0 || context.quoteDepth > 0 ? indentLeft(context) : nil
            paragraph(style: "SourceCode", indent: indent, runs: content)
        case .quote(let blocks):
            var inner = context
            inner.quoteDepth += 1
            write(blocks, inner)
        case .rule:
            body += "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"\(theme.opaqueHairline.hex)\"/></w:pBdr>"
                + "<w:spacing w:before=\"120\" w:after=\"240\"/></w:pPr></w:p>"
        case .list(let list):
            writeList(list, context)
        case .table(let header, let alignments, let rows, let caption):
            if let caption {
                body += "<w:p><w:pPr><w:pStyle w:val=\"Caption\"/><w:keepNext/></w:pPr>\(runs(caption, bold: true))</w:p>"
            }
            writeTable(header: header, alignments: alignments, rows: rows)
        case .figure(let images):
            writeFigure(images, context)
        case .pageBreak:
            body += Self.pageBreak
        case .callout(let kind, let title, let blocks):
            let color = theme.calloutColor(kind).hex, fill = theme.calloutFill(kind).hex
            let frame = "<w:pBdr><w:left w:val=\"single\" w:sz=\"24\" w:space=\"8\" w:color=\"\(color)\"/></w:pBdr>"
                + "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(fill)\"/><w:ind w:left=\"\(indentLeft(context) + 200)\" w:right=\"120\"/>"
            var titleRuns = ""
            if let title {
                var style = RunStyle(); style.bold = true; style.color = color
                titleRuns = runs(title, style)
            } else {
                titleRuns = "<w:r><w:rPr><w:b/><w:color w:val=\"\(color)\"/></w:rPr><w:t>\(kind.label)</w:t></w:r>"
            }
            body += "<w:p><w:pPr><w:keepNext/>\(frame)<w:spacing w:before=\"120\" w:after=\"60\"/></w:pPr>\(titleRuns)</w:p>"
            for (n, inner) in blocks.enumerated() {
                let last = n == blocks.count - 1
                let spacing = "<w:spacing w:before=\"0\" w:after=\"\(last ? 220 : 80)\"/>"
                if case .paragraph(let text) = inner {
                    body += "<w:p><w:pPr>\(frame)\(spacing)</w:pPr>\(runs(text))</w:p>"
                } else {
                    write(inner, context)
                }
            }
        }
    }

    private mutating func writeList(_ list: DocumentMarkdown.List, _ context: Context) {
        let level = min(context.listLevel + 1, 8)
        var numID = Self.bulletNumID
        if list.ordered {
            numID = nextNumID
            nextNumID += 1
            numberedLists.append((numID, level, list.start))
        }
        var inner = context
        inner.listLevel = level
        for item in list.items {
            var blocks = item.blocks
            var firstRuns = ""
            if case .paragraph(let text)? = blocks.first {
                firstRuns = runs(text)
                blocks.removeFirst()
            }
            let spacing = list.loose ? "" : "<w:spacing w:after=\"40\"/>"
            if let checked = item.checked {
                // Task items show a box in place of the bullet.
                let box = "<w:r><w:rPr><w:rFonts w:ascii=\"Segoe UI Symbol\" w:hAnsi=\"Segoe UI Symbol\"/></w:rPr>"
                    + "<w:t>\(checked ? "\u{2611}" : "\u{2610}")</w:t><w:tab/></w:r>"
                let left = indentLeft(inner)
                body += "<w:p><w:pPr><w:pStyle w:val=\"ListParagraph\"/>\(spacing)"
                    + "<w:ind w:left=\"\(left)\" w:hanging=\"\(Self.levelIndent)\"/></w:pPr>\(box)\(firstRuns)</w:p>"
            } else {
                body += "<w:p><w:pPr><w:pStyle w:val=\"ListParagraph\"/>"
                    + "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(numID)\"/></w:numPr>\(spacing)</w:pPr>"
                    + "\(firstRuns)</w:p>"
            }
            write(blocks, inner)
        }
    }

    // MARK: Pictures

    /// A chart or a diagram as a centered picture; a chart that wasn't drawn as a table of its numbers, a
    /// diagram as its source.
    private mutating func writeDrawn(_ language: String, _ source: String, _ context: Context) {
        let kind = DocRichBlock(language: language)
        let chart = kind == .chart ? DocChart.parse(source) : nil
        if let asset = assets[DocAssetKey.block(language, source)] {
            let available = Double(textWidth - indentLeft(context)) / 20
            let scale = min(1, available / max(Double(asset.size.width), 1))
            let picture = drawing(asset, width: Double(asset.size.width) * scale, height: Double(asset.size.height) * scale,
                                  description: chart?.title ?? (kind == .chart ? "Chart" : "Diagram"))
            body += "<w:p><w:pPr><w:jc w:val=\"center\"/><w:spacing w:before=\"120\" w:after=\"240\"/></w:pPr>\(picture)</w:p>"
        } else if let chart {
            let header: [[DocumentMarkdown.Inline]] = [[.text("")]] + chart.series.map { [.text($0.name)] }
            let rows = chart.labels.enumerated().map { n, label -> [[DocumentMarkdown.Inline]] in
                [[.text(label)]] + chart.series.map { s in [.text((s.values[safe: n] ?? nil).map { chart.format.string($0) } ?? "")] }
            }
            write(.table(header: header, alignments: [.left] + chart.series.map { _ in .right }, rows: rows, caption: chart.title.map { [.text($0)] }), context)
            body += "<w:p/>"
        } else {
            write(.code(language: "", text: source), context)
        }
    }

    /// A formula as a centered picture (its source when it couldn't be drawn), or CSV data as a table.
    private mutating func writeExtra(_ language: String, _ source: String, _ context: Context) {
        if DocExtraBlock(language: language) == .csv {
            if let csv = DocCSV.parse(source) {
                write(csv.exportBlock, context)
                body += "<w:p/>"
            }
            return
        }
        guard let asset = assets[DocAssetKey.block(language, source)] else {
            write(.code(language: "", text: source), context)
            return
        }
        let available = Double(textWidth - indentLeft(context)) / 20
        let scale = min(1, available / max(Double(asset.size.width), 1))
        let picture = drawing(asset, width: Double(asset.size.width) * scale, height: Double(asset.size.height) * scale,
                              description: DocLatex.formulas(source).joined(separator: "\n"))
        body += "<w:p><w:pPr><w:jc w:val=\"center\"/><w:spacing w:before=\"120\" w:after=\"240\"/></w:pPr>\(picture)</w:p>"
    }

    /// A figure: one picture centered with its caption under it, or several side by side in a borderless table.
    private mutating func writeFigure(_ images: [DocumentMarkdown.FigureImage], _ context: Context) {
        let available = Double(textWidth - indentLeft(context)) / 20
        if images.count == 1, let image = images[safe: 0] {
            body += "<w:p><w:pPr><w:jc w:val=\"center\"/><w:keepNext/><w:spacing w:before=\"120\" w:after=\"80\"/></w:pPr>"
                + figurePicture(image, available: available) + "</w:p>"
            if let caption = image.caption { body += "<w:p><w:pPr><w:pStyle w:val=\"Caption\"/><w:jc w:val=\"center\"/></w:pPr>\(runs(caption))</w:p>" }
            return
        }
        let gap = 240
        let columnTwips = (Int(available * 20) - gap * (images.count - 1)) / max(images.count, 1)
        var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:jc w:val=\"center\"/><w:tblBorders>"
            + ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"nil\"/>" }.joined()
            + "</w:tblBorders><w:tblLayout w:type=\"fixed\"/><w:tblCellMar><w:left w:w=\"\(gap / 2)\" w:type=\"dxa\"/><w:right w:w=\"\(gap / 2)\" w:type=\"dxa\"/></w:tblCellMar>"
            + "<w:tblLook w:val=\"0000\"/></w:tblPr><w:tblGrid>"
        xml += String(repeating: "<w:gridCol w:w=\"\(columnTwips)\"/>", count: images.count) + "</w:tblGrid><w:tr><w:trPr><w:cantSplit/></w:trPr>"
        for image in images {
            var cell = "<w:tc><w:tcPr><w:tcW w:w=\"\(columnTwips)\" w:type=\"dxa\"/></w:tcPr>"
            cell += "<w:p><w:pPr><w:jc w:val=\"center\"/><w:spacing w:after=\"80\"/></w:pPr>" + figurePicture(image, available: Double(columnTwips - gap) / 20) + "</w:p>"
            if let caption = image.caption {
                cell += "<w:p><w:pPr><w:pStyle w:val=\"Caption\"/><w:jc w:val=\"center\"/></w:pPr>\(runs(caption))</w:p>"
            } else {
                cell += "<w:p/>"
            }
            xml += cell + "</w:tc>"
        }
        body += xml + "</w:tr></w:tbl><w:p/>"
    }

    /// A figure's image at its asked-for width (or its own, within `available` points); its alt text in
    /// brackets when it couldn't be loaded.
    private mutating func figurePicture(_ image: DocumentMarkdown.FigureImage, available: Double) -> String {
        guard let asset = assets[image.url], asset.size.width > 0, asset.size.height > 0 else {
            return "<w:r><w:rPr><w:i/></w:rPr><w:t xml:space=\"preserve\">[\((image.alt.isEmpty ? "Image" : image.alt).xmlEscaped)]</w:t></w:r>"
        }
        let width = min(image.width?.points(in: available) ?? Double(asset.size.width), available)
        return drawing(asset, width: width, height: width * Double(asset.size.height / asset.size.width), description: image.alt)
    }

    /// An inline picture `width` by `height` points.
    private mutating func drawing(_ asset: DocAsset, width: Double, height: Double, description: String) -> String {
        pictureCount += 1
        let id = "rIdImg\(pictureCount)", name = "image\(pictureCount).png"
        media.append((id, name, asset.png))
        let cx = Int(width * 12700), cy = Int(height * 12700)
        return """
        <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/>\
        <wp:effectExtent l="0" t="0" r="0" b="0"/><wp:docPr id="\(pictureCount)" name="Picture \(pictureCount)" descr="\(description.xmlEscaped)"/>\
        <wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>\
        <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="\(pictureCount)" name="\(name)"/>\
        <pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
        <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
        </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
        """
    }

    private mutating func writeTable(header: [[DocumentMarkdown.Inline]], alignments: [DocumentMarkdown.Alignment],
                                     rows: [[[DocumentMarkdown.Inline]]]) {
        let columns = max(header.count, 1)
        let width = textWidth / columns
        var xml = "<w:tbl><w:tblPr><w:tblStyle w:val=\"DocumentTable\"/><w:tblW w:w=\"5000\" w:type=\"pct\"/>"
            + "<w:tblLook w:val=\"04A0\" w:firstRow=\"1\" w:lastRow=\"0\" w:firstColumn=\"0\" w:lastColumn=\"0\" w:noHBand=\"1\" w:noVBand=\"1\"/>"
            + "</w:tblPr><w:tblGrid>"
        xml += String(repeating: "<w:gridCol w:w=\"\(width)\"/>", count: columns)
        xml += "</w:tblGrid>"
        let numeric = DocumentMarkdown.numericColumns(header: columns, rows: rows)
        let stripe = theme.palette.surface.withAlpha(theme.palette.surface.alpha * 0.45).over(theme.palette.background.withAlpha(1)).hex
        func row(_ cells: [[DocumentMarkdown.Inline]], header: Bool, striped: Bool = false) -> String {
            var out = "<w:tr>" + (header ? "<w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>" : "<w:trPr><w:cantSplit/></w:trPr>")
            for column in 0..<columns {
                let content = column < cells.count ? cells[column] : []
                var alignment = column < alignments.count ? alignments[column] : .none
                if alignment == .none, numeric[safe: column] == true { alignment = .right }
                let jc: String
                switch alignment {
                case .center: jc = "<w:jc w:val=\"center\"/>"
                case .right: jc = "<w:jc w:val=\"right\"/>"
                default: jc = ""
                }
                let shading = header ? "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(theme.opaqueSurface.hex)\"/>"
                    : striped ? "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(stripe)\"/>" : ""
                out += "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>\(shading)</w:tcPr>"
                    + "<w:p><w:pPr><w:pStyle w:val=\"TableText\"/>\(jc)</w:pPr>\(runs(content, bold: header))</w:p></w:tc>"
            }
            return out + "</w:tr>"
        }
        xml += row(header, header: true)
        for (n, r) in rows.enumerated() { xml += row(r, header: false, striped: n % 2 == 1) }
        xml += "</w:tbl>"
        body += xml
    }

    private mutating func paragraph(style: String?, indent: Int?, runs: String) {
        var properties = ""
        if let style { properties += "<w:pStyle w:val=\"\(style)\"/>" }
        if let indent { properties += "<w:ind w:left=\"\(indent)\"/>" }
        body += "<w:p>" + (properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>") + runs + "</w:p>"
    }

    private func codeLine(_ line: String) -> String {
        // Tabs become real tab characters; everything else keeps its spaces.
        line.components(separatedBy: "\t").enumerated().map { n, piece in
            (n > 0 ? "<w:r><w:tab/></w:r>" : "") + (piece.isEmpty ? "" : "<w:r><w:t xml:space=\"preserve\">\(piece.xmlEscaped)</w:t></w:r>")
        }.joined()
    }

    private struct RunStyle {
        var bold = false
        var italic = false
        var strike = false
        var code = false
        var link = false
        /// A color of its own, `RRGGBB`.
        var color: String?

        var properties: String {
            var xml = ""
            if code { xml += "<w:rStyle w:val=\"InlineCode\"/>" } else if link { xml += "<w:rStyle w:val=\"Hyperlink\"/>" }
            if bold { xml += "<w:b/><w:bCs/>" }
            if italic { xml += "<w:i/><w:iCs/>" }
            if strike { xml += "<w:strike/>" }
            if let color { xml += "<w:color w:val=\"\(color)\"/>" }
            return xml.isEmpty ? "" : "<w:rPr>\(xml)</w:rPr>"
        }
    }

    private mutating func runs(_ spans: [DocumentMarkdown.Inline], bold: Bool = false) -> String {
        var style = RunStyle()
        style.bold = bold
        return runs(spans, style)
    }

    private mutating func runs(_ spans: [DocumentMarkdown.Inline], _ style: RunStyle) -> String {
        var xml = ""
        for span in spans {
            switch span {
            case .text(let s):
                xml += textRun(s, style)
            case .strong(let c):
                var s = style; s.bold = true
                xml += runs(c, s)
            case .emphasis(let c):
                var s = style; s.italic = true
                xml += runs(c, s)
            case .strike(let c):
                var s = style; s.strike = true
                xml += runs(c, s)
            case .code(let code):
                var s = style; s.code = true
                xml += textRun(code, s)
            case .image(let alt, _):
                var s = style; s.italic = true
                xml += textRun("[\(alt.isEmpty ? "Image" : alt)]", s)
            case .lineBreak:
                xml += "<w:r><w:br/></w:r>"
            case .link(let text, let url):
                var s = style; s.link = true
                let inner = runs(text, s)
                if let id = relationship(for: url) {
                    xml += "<w:hyperlink r:id=\"\(id)\" w:history=\"1\">\(inner)</w:hyperlink>"
                } else {
                    xml += inner
                }
            }
        }
        return xml
    }

    private func textRun(_ text: String, _ style: RunStyle) -> String {
        guard !text.isEmpty else { return "" }
        return "<w:r>\(style.properties)<w:t xml:space=\"preserve\">\(text.xmlEscaped)</w:t></w:r>"
    }

    /// The relationship id for an external link, or nil for one Word can't open (an anchor or a script).
    private mutating func relationship(for url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
              let scheme = URL(string: trimmed)?.scheme?.lowercased(),
              ["http", "https", "mailto", "ftp", "tel"].contains(scheme) else { return nil }
        if let existing = hyperlinks.first(where: { $0.url == trimmed }) { return existing.id }
        let id = "rIdLink\(hyperlinks.count + 1)"
        hyperlinks.append((id, trimmed))
        return id
    }

    // MARK: - Parts

    var documentXML: String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">\
        \(theme.palette.background.hex == "FFFFFF" ? "" : "<w:background w:color=\"\(theme.palette.background.hex)\"/>")\
        <w:body>\(body)\
        <w:sectPr><w:pgSz w:w="12240" w:h="15840"/>\
        <w:pgMar w:top="1080" w:right="\(sideMargin)" w:bottom="1080" w:left="\(sideMargin)" w:header="720" w:footer="720" w:gutter="0"/>\
        </w:sectPr></w:body></w:document>
        """
    }

    var relationshipsXML: String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        <Relationship Id="rIdNumbering" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>\
        <Relationship Id="rIdSettings" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>
        """
        for item in media {
            xml += "<Relationship Id=\"\(item.id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/\(item.name)\"/>"
        }
        for link in hyperlinks {
            xml += "<Relationship Id=\"\(link.id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\""
                + " Target=\"\(link.url.xmlEscaped)\" TargetMode=\"External\"/>"
        }
        return xml + "</Relationships>"
    }

    var numberingXML: String {
        let bullets = ["\u{2022}", "\u{25E6}", "\u{25AA}"]
        let formats = ["decimal", "lowerLetter", "lowerRoman"]
        func level(_ n: Int, format: String, text: String, font: String?) -> String {
            let left = (n + 1) * Self.levelIndent * 2
            let fonts = font.map { "<w:rPr><w:rFonts w:ascii=\"\($0)\" w:hAnsi=\"\($0)\" w:hint=\"default\"/></w:rPr>" } ?? ""
            return "<w:lvl w:ilvl=\"\(n)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/>"
                + "<w:lvlText w:val=\"\(text)\"/><w:lvlJc w:val=\"left\"/>"
                + "<w:pPr><w:ind w:left=\"\(left)\" w:hanging=\"\(Self.levelIndent)\"/></w:pPr>\(fonts)</w:lvl>"
        }
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        """
        xml += "<w:abstractNum w:abstractNumId=\"\(Self.bulletAbstract)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
        for n in 0..<9 { xml += level(n, format: "bullet", text: bullets[n % 3], font: "Arial") }
        xml += "</w:abstractNum>"
        xml += "<w:abstractNum w:abstractNumId=\"\(Self.decimalAbstract)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
        for n in 0..<9 { xml += level(n, format: formats[n % 3], text: "%\(n + 1).", font: nil) }
        xml += "</w:abstractNum>"
        xml += "<w:num w:numId=\"\(Self.bulletNumID)\"><w:abstractNumId w:val=\"\(Self.bulletAbstract)\"/></w:num>"
        for list in numberedLists {
            xml += "<w:num w:numId=\"\(list.id)\"><w:abstractNumId w:val=\"\(Self.decimalAbstract)\"/>"
                + "<w:lvlOverride w:ilvl=\"\(list.level)\"><w:startOverride w:val=\"\(list.start)\"/></w:lvlOverride></w:num>"
        }
        return xml + "</w:numbering>"
    }
}

/// The fixed parts of a Word package.
private enum WordPackage {
    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/>\
    <Default Extension="png" ContentType="image/png"/>\
    <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
    <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
    <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>\
    <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>\
    <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
    <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>\
    </Types>
    """

    static let packageRelationships = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
    <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>\
    </Relationships>
    """

    static func settings(background: Bool) -> String { """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
    \(background ? "<w:displayBackgroundShape/>" : "")<w:defaultTabStop w:val="720"/><w:characterSpacingControl w:val="doNotCompress"/><w:compat>\
    <w:compatSetting w:name="compatibilityMode" w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat>\
    </w:settings>
    """
    }

    static let app = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">\
    <Application>Linda</Application></Properties>
    """

    static func core(title: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let now = formatter.string(from: Date())
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
        <dc:title>\(title.xmlEscaped)</dc:title>\
        <dcterms:created xsi:type="dcterms:W3CDTF">\(now)</dcterms:created>\
        <dcterms:modified xsi:type="dcterms:W3CDTF">\(now)</dcterms:modified>\
        </cp:coreProperties>
        """
    }

    /// A face as Word fonts: Office's Aptos for the system sans, else the name a PowerPoint export uses.
    private static func fonts(_ face: SlideFont) -> String {
        let name = face == .sans ? "Aptos" : face.powerPointName
        return "<w:rFonts w:ascii=\"\(name)\" w:hAnsi=\"\(name)\" w:eastAsia=\"\(name)\" w:cs=\"\(name)\"/>"
    }
    private static let mono = "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\" w:eastAsia=\"Menlo\" w:cs=\"Consolas\"/>"

    private static func heading(_ level: Int, size: Int, before: Int, theme: DocResolvedTheme, muted: Bool = false) -> String {
        let color = muted ? theme.palette.muted.hex : theme.palette.text.hex
        var border = ""
        var caps = ""
        switch theme.headingStyle {
        case .plain: break
        case .rule where level <= 2:
            border = "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"4\" w:space=\"4\" w:color=\"\(theme.opaqueHairline.hex)\"/></w:pBdr>"
        case .accentBar where level <= 2:
            border = "<w:pBdr><w:left w:val=\"single\" w:sz=\"32\" w:space=\"8\" w:color=\"\(theme.palette.accent.hex)\"/></w:pBdr>"
        case .caps where level <= 3:
            caps = "<w:caps/><w:spacing w:val=\"30\"/>"
        default: break
        }
        let size = theme.headingStyle == .caps && level <= 3 ? size * 3 / 4 : size
        return """
        <w:style w:type="paragraph" w:styleId="Heading\(level)"><w:name w:val="heading \(level)"/>\
        <w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/>\
        <w:pPr><w:keepNext/><w:keepLines/>\(border)<w:spacing w:before="\(before)" w:after="120" w:line="264" w:lineRule="auto"/>\
        <w:outlineLvl w:val="\(level - 1)"/></w:pPr>\
        <w:rPr>\(fonts(theme.headingFont))<w:b/><w:bCs/>\(caps)<w:color w:val="\(color)"/><w:sz w:val="\(size)"/><w:szCs w:val="\(size)"/></w:rPr></w:style>
        """
    }

    static func styles(_ theme: DocResolvedTheme) -> String {
        let p = theme.palette
        let text = p.text.hex, muted = p.muted.hex, accent = p.accent.hex
        let surface = theme.opaqueSurface.hex, hairline = theme.opaqueHairline.hex
        return """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
    <w:docDefaults><w:rPrDefault><w:rPr>\(fonts(theme.bodyFont))<w:color w:val="\(text)"/><w:sz w:val="22"/><w:szCs w:val="22"/>\
    <w:lang w:val="en-US"/></w:rPr></w:rPrDefault>\
    <w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
    <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>\
    <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/>\
    <w:uiPriority w:val="1"/><w:semiHidden/><w:unhideWhenUsed/></w:style>\
    <w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:uiPriority w:val="99"/>\
    <w:semiHidden/><w:unhideWhenUsed/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar>\
    <w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/>\
    </w:tblCellMar></w:tblPr></w:style>\
    <w:style w:type="numbering" w:default="1" w:styleId="NoList"><w:name w:val="No List"/><w:uiPriority w:val="99"/>\
    <w:semiHidden/><w:unhideWhenUsed/></w:style>\
    <w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/>\
    <w:uiPriority w:val="10"/><w:qFormat/><w:pPr><w:spacing w:after="240" w:line="240" w:lineRule="auto"/></w:pPr>\
    <w:rPr>\(fonts(theme.headingFont))<w:b/><w:bCs/><w:kern w:val="28"/><w:sz w:val="64"/><w:szCs w:val="64"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/>\
    <w:uiPriority w:val="11"/><w:qFormat/><w:pPr><w:spacing w:after="200"/></w:pPr>\
    <w:rPr>\(fonts(theme.headingFont))<w:color w:val="\(muted)"/><w:sz w:val="30"/><w:szCs w:val="30"/></w:rPr></w:style>\
    \(heading(1, size: 44, before: 360, theme: theme))\
    \(heading(2, size: 34, before: 320, theme: theme))\
    \(heading(3, size: 28, before: 280, theme: theme))\
    \(heading(4, size: 24, before: 240, theme: theme))\
    \(heading(5, size: 22, before: 240, theme: theme))\
    \(heading(6, size: 20, before: 200, theme: theme, muted: true))\
    <w:style w:type="paragraph" w:styleId="SourceCode"><w:name w:val="Source Code"/><w:basedOn w:val="Normal"/>\
    <w:qFormat/><w:pPr><w:keepLines/><w:pBdr><w:top w:val="single" w:sz="2" w:space="4" w:color="\(surface)"/>\
    <w:left w:val="single" w:sz="2" w:space="4" w:color="\(surface)"/><w:bottom w:val="single" w:sz="2" w:space="4" w:color="\(surface)"/>\
    <w:right w:val="single" w:sz="2" w:space="4" w:color="\(surface)"/></w:pBdr><w:shd w:val="clear" w:color="auto" w:fill="\(surface)"/>\
    <w:spacing w:before="60" w:after="220" w:line="240" w:lineRule="auto"/><w:ind w:left="86" w:right="86"/></w:pPr>\
    <w:rPr>\(mono)<w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/>\
    <w:uiPriority w:val="29"/><w:qFormat/><w:pPr><w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="\(hairline)"/></w:pBdr>\
    <w:ind w:left="240"/></w:pPr><w:rPr><w:color w:val="\(muted)"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/>\
    <w:uiPriority w:val="34"/><w:qFormat/><w:pPr><w:spacing w:after="80"/><w:ind w:left="720"/></w:pPr></w:style>\
    <w:style w:type="paragraph" w:styleId="Caption"><w:name w:val="caption"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/>\
    <w:uiPriority w:val="35"/><w:qFormat/><w:pPr><w:spacing w:before="40" w:after="240" w:line="240" w:lineRule="auto"/></w:pPr>\
    <w:rPr><w:color w:val="\(muted)"/><w:sz w:val="19"/><w:szCs w:val="19"/></w:rPr></w:style>\
    <w:style w:type="paragraph" w:styleId="TableText"><w:name w:val="Table Text"/><w:basedOn w:val="Normal"/>\
    <w:qFormat/><w:pPr><w:spacing w:before="40" w:after="40" w:line="240" w:lineRule="auto"/></w:pPr>\
    <w:rPr><w:sz w:val="20"/><w:szCs w:val="20"/></w:rPr></w:style>\
    <w:style w:type="table" w:styleId="DocumentTable"><w:name w:val="Document Table"/><w:basedOn w:val="TableNormal"/>\
    <w:uiPriority w:val="39"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/>\
    <w:left w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/><w:bottom w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/>\
    <w:right w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/>\
    <w:insideV w:val="single" w:sz="4" w:space="0" w:color="\(hairline)"/></w:tblBorders><w:tblCellMar>\
    <w:top w:w="40" w:type="dxa"/><w:left w:w="100" w:type="dxa"/><w:bottom w:w="40" w:type="dxa"/><w:right w:w="100" w:type="dxa"/>\
    </w:tblCellMar></w:tblPr></w:style>\
    <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:basedOn w:val="DefaultParagraphFont"/>\
    <w:uiPriority w:val="99"/><w:unhideWhenUsed/><w:rPr><w:color w:val="\(accent)"/><w:u w:val="single"/></w:rPr></w:style>\
    <w:style w:type="character" w:styleId="InlineCode"><w:name w:val="Inline Code"/><w:basedOn w:val="DefaultParagraphFont"/>\
    <w:qFormat/><w:rPr>\(mono)<w:sz w:val="19"/><w:szCs w:val="19"/><w:shd w:val="clear" w:color="auto" w:fill="\(surface)"/></w:rPr></w:style>\
    </w:styles>
    """
    }
}
