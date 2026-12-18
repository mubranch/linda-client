import SwiftUI

// A ```csv block in a document: comma-separated values (or semicolons, or tabs, whichever the first line uses),
// drawn as a read-only table over its text, its first row the header. Quoted fields can hold the separator, quotes
// written twice and line breaks. Exports write it as a table.

nonisolated struct DocCSV: Equatable, Sendable {
    var header: [String]
    var rows: [[String]]

    /// The table in `source`; nil when it has no cells.
    static func parse(_ source: String) -> DocCSV? {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let separator = Self.separator(text)
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        func endField() {
            record.append(field.trimmingCharacters(in: .whitespaces))
            field = ""
        }
        func endRecord() {
            endField()
            if !(record.count == 1 && record[0].isEmpty) { records.append(record) }
            record = []
        }
        while i < chars.count {
            let ch = chars[i]
            if quoted {
                if ch == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else {
                    field.append(ch)
                }
            } else if ch == "\"", field.trimmingCharacters(in: .whitespaces).isEmpty {
                field = ""
                quoted = true
            } else if ch == separator {
                endField()
            } else if ch == "\n" {
                endRecord()
            } else {
                field.append(ch)
            }
            i += 1
        }
        if !field.isEmpty || !record.isEmpty { endRecord() }
        guard let first = records.first else { return nil }
        let width = records.map(\.count).max() ?? first.count
        func padded(_ r: [String]) -> [String] { r + Array(repeating: "", count: width - r.count) }
        return DocCSV(header: padded(first), rows: records.dropFirst().map(padded))
    }

    /// The separator the first line uses most, outside quotes: a tab, a semicolon or a comma.
    static func separator(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for ch in text {
            if ch == "\n", !quoted { break }
            if ch == "\"" { quoted.toggle() } else if !quoted, counts[ch] != nil { counts[ch, default: 0] += 1 }
        }
        if counts["\t", default: 0] > 0, counts["\t", default: 0] >= counts[",", default: 0] { return "\t" }
        return counts[";", default: 0] > counts[",", default: 0] ? ";" : ","
    }

    /// Whether each column holds numbers, so it lines up on the right.
    var numericColumns: [Bool] {
        header.indices.map { column in
            let cells = rows.compactMap { $0[safe: column] }.filter { !$0.isEmpty }
            return !cells.isEmpty && cells.allSatisfy { DocTable.isNumeric(plain: $0) }
        }
    }

    /// The table as the exports' Markdown block: cells as plain text, numbers on the right.
    var exportBlock: DocumentMarkdown.Block {
        let numeric = numericColumns
        return .table(header: header.map { [.text($0)] },
                      alignments: header.indices.map { numeric[$0] ? .right : .none },
                      rows: rows.map { $0.map { [.text($0)] } }, caption: nil)
    }
}

/// A CSV block on the page: a table in the theme like the page's own (a tinted header, faint stripes, hairlines),
/// read-only, scrolling sideways when it's wider than the page; the first 200 rows, with a count of the rest.
struct DocCSVView: View {
    let source: String
    let style: DocPageStyle
    static let shownRows = 200

    var body: some View {
        if let csv = DocCSV.parse(source) {
            let numeric = csv.numericColumns
            let size = (style.base * 0.86).rounded()
            VStack(alignment: .leading, spacing: style.base * 0.4) {
                ScrollView(.horizontal) {
                    Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            ForEach(Array(csv.header.enumerated()), id: \.offset) { column, cell in
                                self.cell(cell, size: size, weight: .semibold, numeric: numeric[column])
                                    .background(style.surface)
                                    .overlay(alignment: .bottom) { Rectangle().fill(style.text.opacity(0.28)).frame(height: 1) }
                            }
                        }
                        ForEach(Array(csv.rows.prefix(Self.shownRows).enumerated()), id: \.offset) { r, row in
                            GridRow {
                                ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                                    self.cell(cell, size: size, weight: .regular, numeric: numeric[safe: column] == true)
                                        .background(r % 2 == 1 ? style.surface.opacity(0.45) : Color.clear)
                                        .overlay(alignment: .bottom) {
                                            if r < min(csv.rows.count, Self.shownRows) - 1 { Rectangle().fill(style.hairline).frame(height: 0.5) }
                                        }
                                }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(style.hairline, lineWidth: 1))
                    .fixedSize()
                }
                .scrollIndicators(.automatic)
                if csv.rows.count > Self.shownRows {
                    Text("\(csv.rows.count - Self.shownRows) more rows")
                        .font(.system(size: 11)).foregroundStyle(style.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiTestID("document.csv")
        } else {
            Text("Table data")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(style.muted)
                .frame(maxWidth: .infinity, minHeight: style.base * 3)
                .background(style.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func cell(_ text: String, size: CGFloat, weight: Font.Weight, numeric: Bool) -> some View {
        let font = SlideTheme.font(style.theme.bodyFont, size: size, weight: weight)
        return Text(text)
            .font(numeric ? font.monospacedDigit() : font)
            .foregroundStyle(style.text)
            .lineLimit(3)
            .multilineTextAlignment(numeric ? .trailing : .leading)
            .frame(minWidth: 40, maxWidth: 280, alignment: numeric ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, style.base * 0.7)
            .padding(.vertical, style.base * 0.38)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: numeric ? .topTrailing : .topLeading)
    }
}
