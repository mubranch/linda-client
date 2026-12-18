import Foundation

// A chart the model writes in a document or a slide as a fenced block, ```chart, holding a small spec:
//
//     ```chart
//     {"type": "bar", "title": "Revenue by quarter", "x": ["Q1", "Q2", "Q3", "Q4"],
//      "series": [{"name": "2025", "values": [12, 15, 18, 21]}], "unit": "$", "source": "Finance"}
//     ```
//
// Reading it is forgiving, since models vary and it runs on every streamed chunk: JSON with trailing commas,
// comments, single quotes or bare words, or simple YAML; type and key aliases (column, hbar, doughnut; labels,
// categories, datasets, data); values written as "12%" or "$1,200"; data as rows of objects. A spec that's still
// streaming or can't be read is nil, and the page shows a quiet placeholder instead.

/// A fenced block drawn rather than shown as code: a chart, or a Mermaid diagram.
nonisolated enum DocRichBlock: Equatable, Sendable {
    case chart, mermaid

    init?(language: String) {
        switch language.lowercased() {
        case "chart", "charts", "linda-chart", "plot", "graph-json", "chart-json": self = .chart
        case "mermaid", "mmd": self = .mermaid
        default: return nil
        }
    }
}

/// A chart spec, read from a ```chart block.
nonisolated struct DocChart: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable, CaseIterable {
        case bar
        case stackedBar = "stacked-bar"
        case horizontalBar = "horizontal-bar"
        case line, area, pie, donut, scatter

        var isRadial: Bool { self == .pie || self == .donut }
        var isBar: Bool { self == .bar || self == .stackedBar || self == .horizontalBar }

        /// The kind a type name means, by its many spellings; nil for one it doesn't know.
        init?(name: String) {
            switch DocChart.normalizedKey(name) {
            case "bar", "bars", "column", "columns", "vbar", "verticalbar", "barchart", "columnchart", "groupedbar", "grouped",
                 "groupedcolumn", "histogram":
                self = .bar
            case "stackedbar", "stacked", "stackedbars", "stackedcolumn", "stackedcolumns", "barstacked": self = .stackedBar
            case "horizontalbar", "horizontalbars", "hbar", "barh", "horizontal", "row", "rows", "bar_horizontal": self = .horizontalBar
            case "line", "lines", "linechart", "trend", "timeseries", "spline": self = .line
            case "area", "areas", "stackedarea", "areachart": self = .area
            case "pie", "piechart": self = .pie
            case "donut", "doughnut", "ring", "donutchart": self = .donut
            case "scatter", "point", "points", "dot", "dots", "xy", "scatterplot", "bubble": self = .scatter
            default: return nil
            }
        }
    }

    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
    }

    struct Series: Equatable, Sendable {
        var name: String
        /// One value per label; nil is a gap.
        var values: [Double?]
        /// A scatter chart's points.
        var points: [Point] = []
    }

    var kind: Kind = .bar
    var title: String?
    var subtitle: String?
    var caption: String?
    var source: String?
    var xTitle: String?
    var yTitle: String?
    /// The categories along the x axis (a pie's slices).
    var labels: [String] = []
    var series: [Series] = []
    var format = DocValueFormat()
    var yMin: Double?
    var yMax: Double?
    /// Nil shows a legend when there's more than one series, and for pies.
    var legend: Bool?
    var legendOnTop = false
    /// Nil shows values on bars when there are few of them.
    var showValues: Bool?
    /// Colors the model chose, in series (or slice) order.
    var colors: [SlideColor] = []

    /// The most series and values read; the rest are left out.
    static let maxSeries = 12
    static let maxValues = 400

    var showsLegend: Bool { legend ?? (kind.isRadial || (series.count > 1 && kind != .scatter) || (kind == .scatter && series.count > 1)) }

    /// Whether bars carry their values: asked for, else when one series has at most a dozen bars.
    var showsValues: Bool {
        if let showValues { return showValues }
        guard kind.isBar, series.count == 1 else { return false }
        return labels.count <= (kind == .horizontalBar ? 16 : 10)
    }

    /// How many colors the chart uses: one per series, or one per slice.
    var colorCount: Int { kind.isRadial ? labels.count : series.count }

    /// The names colors go to, in order.
    var colorDomain: [String] { kind.isRadial ? labels : series.map(\.name) }

    /// A pie's slices: the first series' positive values with their labels.
    var slices: [(label: String, value: Double)] {
        guard let first = series.first else { return [] }
        return labels.enumerated().compactMap { n, label in
            guard let value = first.values[safe: n] ?? nil, value > 0 else { return nil }
            return (label, value)
        }
    }

    /// The lowest and highest values the value axis has to show: stacked kinds add up each category.
    var valueExtent: (min: Double, max: Double) {
        var low = 0.0, high = 0.0
        if kind == .stackedBar || (kind == .area && series.count > 1) {
            for n in labels.indices {
                var positive = 0.0, negative = 0.0
                for s in series { if let v = s.values[safe: n] ?? nil { if v >= 0 { positive += v } else { negative += v } } }
                high = max(high, positive)
                low = min(low, negative)
            }
        } else if kind == .scatter {
            let ys = series.flatMap { $0.points.map(\.y) }
            low = ys.min() ?? 0
            high = ys.max() ?? 0
        } else {
            let all = series.flatMap { $0.values.compactMap { $0 } }
            low = min(0, all.min() ?? 0)
            high = all.max() ?? 0
            if kind == .line, let lowest = all.min() { low = lowest }
        }
        return (low, high)
    }

    // MARK: Parsing

    /// The chart a block's text describes; nil while it's incomplete or when it has nothing to draw.
    static func parse(_ source: String) -> DocChart? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let value: ChartValue?
        if text.first == "{" {
            var parser = ChartValueParser(text)
            value = parser.document()
        } else {
            value = ChartYAML.parse(text)
        }
        guard case .object(let fields)? = value else { return nil }
        return make(fields)
    }

    /// A key without case, spaces, dashes or underscores: "y_min", "yMin" and "Y-Min" are all "ymin".
    static func normalizedKey(_ key: String) -> String {
        key.lowercased().filter { $0 != "_" && $0 != "-" && $0 != " " }
    }

    private static func make(_ raw: [(String, ChartValue)]) -> DocChart? {
        var fields: [String: ChartValue] = [:]
        for (key, value) in raw where fields[normalizedKey(key)] == nil { fields[normalizedKey(key)] = value }
        func field(_ keys: String...) -> ChartValue? { keys.lazy.compactMap { fields[$0] }.first }
        func text(_ keys: String...) -> String? {
            for key in keys { if let s = fields[key]?.text, !s.isEmpty { return s } }
            return nil
        }

        var chart = DocChart()
        let typeName = text("type", "kind", "chart", "charttype", "style")
        var kind = typeName.flatMap(Kind.init(name:))
        if field("stacked", "stack")?.bool == true {
            if kind == nil || kind == .bar { kind = .stackedBar }
        }
        if field("horizontal")?.bool == true, kind == nil || kind == .bar { kind = .horizontalBar }
        if field("donut", "doughnut")?.bool == true, kind == .pie { kind = .donut }
        chart.title = text("title", "heading")
        chart.subtitle = text("subtitle", "subheading", "description")
        chart.caption = text("caption", "note", "notes", "footnote")
        chart.source = text("source", "sources", "datasource")
        if let xAxis = field("xaxis", "xlabel", "xtitle")?.text { chart.xTitle = xAxis }
        if case .object(let axis)? = field("xaxis") { chart.xTitle = axis.first { normalizedKey($0.0) == "title" || normalizedKey($0.0) == "label" }?.1.text }
        if let yAxis = field("yaxis", "ylabel", "ytitle")?.text { chart.yTitle = yAxis }
        var yAxisObject: [(String, ChartValue)] = []
        if case .object(let axis)? = field("yaxis") {
            yAxisObject = axis
            chart.yTitle = axis.first { normalizedKey($0.0) == "title" || normalizedKey($0.0) == "label" }?.1.text
        }

        // The format and the value axis.
        chart.format = DocValueFormat(unit: text("unit", "units", "valueunit"), format: text("format", "valueformat", "numberformat"),
                                      prefix: text("prefix"), suffix: text("suffix"),
                                      decimals: field("decimals", "precision", "digits")?.number.map { Int($0) })
        chart.yMin = field("ymin", "min", "minimum", "yaxismin", "from")?.number
        chart.yMax = field("ymax", "max", "maximum", "yaxismax", "to")?.number
        for (key, value) in yAxisObject {
            switch normalizedKey(key) {
            case "min": chart.yMin = value.number
            case "max": chart.yMax = value.number
            default: break
            }
        }
        if case .array(let range)? = field("yrange", "range", "ydomain", "domain"), range.count == 2 {
            chart.yMin = range[0].number
            chart.yMax = range[1].number
        }
        if let legend = field("legend", "showlegend") {
            switch legend {
            case .bool(let b): chart.legend = b
            case .string(let s):
                let value = s.lowercased()
                if ["none", "hide", "hidden", "false", "off", "no"].contains(value) { chart.legend = false } else {
                    chart.legend = true
                    chart.legendOnTop = value == "top"
                }
            default: break
            }
        }
        chart.showValues = field("showvalues", "values", "datalabels", "labelsonbars", "valuelabels")?.bool
        if case .array(let list)? = field("colors", "colours", "palette") {
            chart.colors = list.compactMap { $0.text.flatMap(SlideColor.init) }
        }

        // The data.
        var labels: [String] = []
        var numericX: [Double]?
        if let x = field("x", "labels", "categories", "xlabels", "xvalues", "keys", "names") ?? (field("xaxis")?.isArray == true ? field("xaxis") : nil),
           case .array(let items) = x {
            labels = items.map { $0.label }
            let numbers = items.compactMap { $0.number }
            if numbers.count == items.count, !items.isEmpty { numericX = numbers }
        }
        var series: [Series] = []
        let seriesValue = field("series", "datasets", "data", "values", "y", "slices", "items", "points")
        switch seriesValue {
        case .array(let items)?:
            if items.allSatisfy({ $0.isScalar }) {
                // A single list of values.
                series = [Series(name: text("name", "label", "seriesname") ?? chart.title ?? "Value", values: items.map { $0.number })]
            } else if items.allSatisfy({ $0.isPair }), kind == .scatter || (kind == nil && labels.isEmpty) {
                // Points as [x, y] pairs.
                kind = kind ?? .scatter
                let points = items.compactMap { item -> Point? in
                    guard case .array(let pair) = item, let x = pair[0].number, let y = pair[1].number else { return nil }
                    return Point(x: x, y: y)
                }
                series = [Series(name: text("name", "label") ?? "Value", values: [], points: points)]
            } else if items.allSatisfy({ $0.isObject }) {
                let objects = items.compactMap { item -> [(String, ChartValue)]? in if case .object(let o) = item { o } else { nil } }
                if objects.contains(where: { o in o.contains { ["values", "data", "y", "points"].contains(normalizedKey($0.0)) && $0.1.isArray } }) {
                    // A list of series objects.
                    for (n, object) in objects.enumerated() {
                        series.append(seriesObject(object, index: n, kind: kind, numericX: numericX))
                    }
                } else {
                    // Rows: a label and one or more values each ({"month": "Jan", "revenue": 10, "cost": 4}).
                    let rows = rowsTable(objects)
                    if labels.isEmpty { labels = rows.labels }
                    series = rows.series
                    if kind == .scatter, let first = objects.first, first.contains(where: { normalizedKey($0.0) == "x" }) {
                        let points = objects.compactMap { o -> Point? in
                            let map = Dictionary(o.map { (normalizedKey($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
                            guard let x = map["x"]?.number, let y = map["y"]?.number else { return nil }
                            return Point(x: x, y: y)
                        }
                        series = [Series(name: text("name") ?? "Value", values: [], points: points)]
                    }
                }
            }
        case .object(let map)?:
            // Series by name: {"2024": [1, 2], "2025": [3, 4]}, or slices by label: {"Rent": 40, "Food": 25}.
            if map.allSatisfy({ $0.1.isScalar }) {
                labels = map.map(\.0)
                series = [Series(name: text("name", "label") ?? chart.title ?? "Value", values: map.map { $0.1.number })]
            } else {
                for (name, value) in map {
                    if case .array(let items) = value { series.append(Series(name: name, values: items.map { $0.number })) }
                }
            }
        default:
            break
        }
        guard !series.isEmpty else { return nil }
        chart.kind = kind ?? (series.contains { !$0.points.isEmpty } ? .scatter : .bar)

        if chart.kind == .scatter {
            // Values against numeric x labels become points.
            for n in series.indices where series[n].points.isEmpty {
                let xs = numericX ?? series[n].values.indices.map(Double.init)
                series[n].points = zip(xs, series[n].values).compactMap { x, y in y.map { Point(x: x, y: $0) } }
            }
            series = series.filter { !$0.points.isEmpty }
        }
        series = Array(series.prefix(maxSeries))
        let count = series.map { $0.values.count }.max() ?? 0
        if labels.count < count {
            labels += (labels.count..<count).map { String($0 + 1) }
        }
        labels = Array(labels.prefix(maxValues))
        for n in series.indices {
            series[n].values = Array(series[n].values.prefix(labels.count))
            if series[n].values.count < labels.count { series[n].values += Array(repeating: nil, count: labels.count - series[n].values.count) }
            series[n].points = Array(series[n].points.prefix(maxValues))
            if series[n].name.trimmingCharacters(in: .whitespaces).isEmpty { series[n].name = "Series \(n + 1)" }
        }
        chart.labels = unique(labels)
        chart.series = uniqueNames(series)
        if chart.kind.isRadial {
            // A pie draws one series.
            chart.series = Array(chart.series.prefix(1))
            guard !chart.slices.isEmpty else { return nil }
        } else if chart.kind == .scatter {
            guard chart.series.contains(where: { !$0.points.isEmpty }) else { return nil }
        } else {
            guard !chart.labels.isEmpty, chart.series.contains(where: { $0.values.contains { $0 != nil } }) else { return nil }
        }
        return chart
    }

    private static func seriesObject(_ object: [(String, ChartValue)], index: Int, kind: Kind?, numericX: [Double]?) -> Series {
        var series = Series(name: "Series \(index + 1)", values: [])
        for (key, value) in object {
            switch normalizedKey(key) {
            case "name", "label", "title", "series", "key": if let s = value.text { series.name = s }
            case "values", "data", "y":
                guard case .array(let items) = value else { continue }
                if items.allSatisfy({ $0.isPair }), !items.isEmpty {
                    series.points = items.compactMap { item in
                        guard case .array(let pair) = item, let x = pair[0].number, let y = pair[1].number else { return nil }
                        return Point(x: x, y: y)
                    }
                } else if items.allSatisfy({ $0.isObject }) {
                    series.points = items.compactMap { item in
                        guard case .object(let o) = item else { return nil }
                        let map = Dictionary(o.map { (normalizedKey($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
                        guard let x = map["x"]?.number, let y = (map["y"] ?? map["value"])?.number else { return nil }
                        return Point(x: x, y: y)
                    }
                } else {
                    series.values = items.map { $0.number }
                }
            case "points":
                guard case .array(let items) = value else { continue }
                series.points = items.compactMap { item in
                    if case .array(let pair) = item, pair.count >= 2, let x = pair[0].number, let y = pair[1].number { return Point(x: x, y: y) }
                    if case .object(let o) = item {
                        let map = Dictionary(o.map { (normalizedKey($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
                        if let x = map["x"]?.number, let y = map["y"]?.number { return Point(x: x, y: y) }
                    }
                    return nil
                }
            default: break
            }
        }
        return series
    }

    /// Rows of objects as labels and series: the first text field of each row is its label, and every field
    /// with numbers is a series, in the order the first row names them.
    private static func rowsTable(_ rows: [[(String, ChartValue)]]) -> (labels: [String], series: [Series]) {
        var labelKey: String?
        var valueKeys: [String] = []
        for row in rows {
            for (key, value) in row {
                if value.number != nil, !value.isTextNumberLabel(key: key) {
                    if !valueKeys.contains(key) { valueKeys.append(key) }
                } else if labelKey == nil, value.text != nil {
                    labelKey = key
                }
            }
        }
        // A row like {"year": 2024, "sales": 3}: the first key named like a label is the label.
        if labelKey == nil, let key = valueKeys.first(where: { ["year", "x", "label", "date", "month", "name", "category"].contains(normalizedKey($0)) }) {
            labelKey = key
            valueKeys.removeAll { $0 == key }
        }
        let labels = rows.enumerated().map { n, row in row.first { $0.0 == labelKey }?.1.label ?? String(n + 1) }
        let singleName = valueKeys.count == 1 && ["value", "y", "count", "amount"].contains(normalizedKey(valueKeys[0]))
        let series = valueKeys.map { key in
            Series(name: singleName ? "Value" : key, values: rows.map { row in row.first { $0.0 == key }?.1.number })
        }
        return (labels, series)
    }

    private static func unique(_ labels: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return labels.map { label in
            let count = seen[label, default: 0]
            seen[label] = count + 1
            return count == 0 ? label : "\(label) (\(count + 1))"
        }
    }

    private static func uniqueNames(_ series: [Series]) -> [Series] {
        let names = unique(series.map(\.name))
        return zip(series, names).map { s, name in
            var s = s
            s.name = name
            return s
        }
    }
}

// MARK: - Values

/// How a chart writes its values: a currency prefix, a unit after them, compact thousands.
nonisolated struct DocValueFormat: Equatable, Sendable {
    var prefix = ""
    var suffix = ""
    var compact = false
    var decimals: Int?

    var isPercent: Bool { suffix == "%" }

    init(prefix: String = "", suffix: String = "", compact: Bool = false, decimals: Int? = nil) {
        self.prefix = prefix
        self.suffix = suffix
        self.compact = compact
        self.decimals = decimals
    }

    init(unit: String?, format: String?, prefix: String? = nil, suffix: String? = nil, decimals: Int? = nil) {
        self.decimals = decimals.map { min(max($0, 0), 6) }
        func apply(_ word: String) {
            let value = word.trimmingCharacters(in: .whitespaces)
            let key = value.lowercased()
            switch key {
            case "", "number", "decimal", "plain", "integer", "int", "float": break
            case "%", "percent", "percentage", "pct", "percent%": self.suffix = "%"
            case "$", "usd", "dollar", "dollars", "currency", "us$": self.prefix = "$"
            case "€", "eur", "euro", "euros": self.prefix = "€"
            case "£", "gbp", "pound", "pounds": self.prefix = "£"
            case "¥", "jpy", "yen", "cny", "rmb": self.prefix = "¥"
            case "₹", "inr", "rupee", "rupees": self.prefix = "₹"
            case "compact", "short", "abbreviated", "abbr": self.compact = true
            default:
                if value.count <= 2, value.first.map({ "kKmMbBxX×".contains($0) }) == true {
                    self.suffix = value
                } else if value.hasPrefix("$") || value.hasSuffix("$") {
                    self.prefix = "$"
                } else {
                    self.suffix = " " + value
                }
            }
        }
        if let format { apply(format) }
        if let unit { apply(unit) }
        if let prefix { self.prefix = prefix }
        if let suffix { self.suffix = suffix }
    }

    /// A value as the chart writes it, e.g. "$1,250", "42%", "1.2M"; `axis` keeps big numbers compact.
    func string(_ value: Double, axis: Bool = false) -> String {
        guard value.isFinite else { return "" }
        let magnitude = abs(value)
        var number: String
        if compact || (axis && magnitude >= 100_000) {
            let steps: [(Double, String)] = [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
            if let (size, letter) = steps.first(where: { magnitude >= $0.0 }) {
                number = Self.decimal(magnitude / size, decimals: magnitude / size < 10 ? 1 : 0) + letter
            } else {
                number = Self.decimal(magnitude, decimals: decimals)
            }
        } else {
            number = Self.decimal(magnitude, decimals: decimals)
        }
        return (value < 0 ? "−" : "") + prefix + number + suffix
    }

    /// A number with grouping and at most `decimals` places (two when not given, trailing zeros dropped).
    static func decimal(_ value: Double, decimals: Int?) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = decimals ?? 0
        formatter.maximumFractionDigits = decimals ?? (value >= 100 ? 0 : value >= 10 ? 1 : 2)
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

// MARK: - Colors

/// A chart's categorical colors: the theme's accents first, then hues around the accent's wheel, each made to
/// stand out from the background (3:1, the contrast WCAG asks of graphics) and kept apart from the others.
nonisolated enum DocChartPalette {
    /// Graphics' minimum contrast against the page.
    static let contrast = 3.0

    /// Pleasant hues for themes whose accent is a gray, as Linda's slate is.
    static let fallback: [UInt32] = [0x3B6FD8, 0x14A38B, 0xE08A1E, 0xD8456B, 0x7C5CD6, 0x4F9D3A, 0xC2571A, 0x2B9AC8, 0xB0479F, 0x8A7A2E]

    static func colors(count: Int, palette: SlidePalette, custom: [SlideColor] = []) -> [SlideColor] {
        let background = palette.background.withAlpha(1)
        var candidates: [SlideColor] = custom.map { $0.withAlpha(1).over(background) }
        let accent = palette.accent.withAlpha(1).over(background), accent2 = palette.accent2.withAlpha(1).over(background)
        candidates += [accent, accent2]
        let (hue, saturation, lightness) = accent.hsl
        if saturation < 0.18 {
            candidates += fallback.map { SlideColor(hex: $0) }
        } else {
            // Around the wheel from the accent, the most different hues first.
            let s = min(max(saturation, 0.5), 0.78), l = min(max(lightness, 0.38), 0.58)
            for offset in [0.5, 0.17, 0.67, 0.33, 0.83, 0.08, 0.58, 0.25, 0.75, 0.42, 0.92] {
                candidates.append(SlideColor(hue: (hue + offset).truncatingRemainder(dividingBy: 1), saturation: s, lightness: l))
            }
            candidates += fallback.map { SlideColor(hex: $0) }
        }
        var out: [SlideColor] = []
        for candidate in candidates {
            guard out.count < count else { break }
            let readable = readable(candidate, on: background)
            // Keep colors that can be told apart.
            if out.contains(where: { distance($0, readable) < 0.12 }) { continue }
            out.append(readable)
        }
        // More series than distinct hues: repeat the list, lighter.
        var n = 0
        while out.count < count, !out.isEmpty {
            out.append(readable(out[n % out.count].mixed(with: background, 0.35), on: background))
            n += 1
        }
        return out
    }

    /// The color made lighter or darker, keeping its hue, until it stands out from the background.
    static func readable(_ color: SlideColor, on background: SlideColor) -> SlideColor {
        let color = color.withAlpha(1)
        if color.contrast(with: background) >= contrast { return color }
        let darkBehind = background.luminance < 0.4
        let (hue, saturation, lightness) = color.hsl
        for step in 1...20 {
            let l = darkBehind ? lightness + (1 - lightness) * Double(step) / 20 : lightness * (1 - Double(step) / 20)
            let adjusted = SlideColor(hue: hue, saturation: saturation, lightness: l)
            if adjusted.contrast(with: background) >= contrast { return adjusted }
        }
        return darkBehind ? .white : .black
    }

    /// How different two colors look, roughly: the distance between them in RGB weighted for the eye, 0 to 1.
    static func distance(_ a: SlideColor, _ b: SlideColor) -> Double {
        let r = (a.red + b.red) / 2
        let dr = a.red - b.red, dg = a.green - b.green, db = a.blue - b.blue
        return ((2 + r) * dr * dr + 4 * dg * dg + (3 - r) * db * db).squareRoot() / 3
    }
}

// MARK: - Spec values

/// A value in a chart spec, objects keeping their keys' order.
nonisolated enum ChartValue: Equatable, Sendable {
    case number(Double)
    case string(String)
    case bool(Bool)
    case null
    case array([ChartValue])
    case object([(String, ChartValue)])

    static func == (a: ChartValue, b: ChartValue) -> Bool {
        switch (a, b) {
        case (.number(let x), .number(let y)): x == y
        case (.string(let x), .string(let y)): x == y
        case (.bool(let x), .bool(let y)): x == y
        case (.null, .null): true
        case (.array(let x), .array(let y)): x == y
        case (.object(let x), .object(let y)): x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: false
        }
    }

    var isScalar: Bool {
        switch self {
        case .number, .string, .null, .bool: true
        default: false
        }
    }
    var isArray: Bool { if case .array = self { true } else { false } }
    var isObject: Bool { if case .object = self { true } else { false } }
    /// An `[x, y]` pair of numbers.
    var isPair: Bool {
        if case .array(let items) = self, items.count == 2, items[0].number != nil, items[1].number != nil { return true }
        return false
    }

    /// A number, read forgivingly from text: "12%", "$1,200", "3.5k", "−4".
    var number: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s): return Self.number(from: s)
        default: return nil
        }
    }

    static func number(from text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.count <= 32 else { return nil }
        s = s.replacingOccurrences(of: "−", with: "-")
        var negative = false
        if s.hasPrefix("(") && s.hasSuffix(")") { negative = true; s = String(s.dropFirst().dropLast()) }
        s = s.filter { !"$€£¥₹,% _".contains($0) }
        if s.hasPrefix("-") { negative.toggle(); s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
        var multiplier = 1.0
        if let last = s.last, "kKmMbB".contains(last) {
            multiplier = "kK".contains(last) ? 1e3 : "mM".contains(last) ? 1e6 : 1e9
            s.removeLast()
        }
        guard let value = Double(s), value.isFinite, s.first?.isNumber == true || s.first == "." else { return nil }
        return (negative ? -value : value) * multiplier
    }

    var text: String? {
        switch self {
        case .string(let s): s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .number(let n): Self.label(n)
        default: nil
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .string(let s):
            switch s.lowercased() {
            case "true", "yes", "on", "show": return true
            case "false", "no", "off", "none", "hide": return false
            default: return nil
            }
        case .number(let n): return n != 0
        default: return nil
        }
    }

    /// A category label: numbers as written, without grouping (a year stays "2024").
    var label: String {
        switch self {
        case .string(let s): s
        case .number(let n): Self.label(n)
        case .bool(let b): b ? "true" : "false"
        default: ""
        }
    }

    static func label(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        return String(n)
    }

    /// Whether a numeric field reads as a label rather than a value (a year or a date-like key).
    func isTextNumberLabel(key: String) -> Bool {
        if case .string(let s) = self { return DocChart.normalizedKey(key) != "value" && ChartValue.number(from: s) == nil }
        return false
    }
}

/// A forgiving reader for JSON as models write it: trailing commas, `//` and `/* */` comments, single quotes,
/// bare words as strings and unquoted keys. Nil when the text stops before the value ends (still streaming).
nonisolated struct ChartValueParser {
    private let chars: [Character]
    private var i = 0
    /// Bare words also end at a line break (in YAML flow lists).
    var lineEndsWords = false

    init(_ text: String) { chars = Array(text) }

    mutating func document() -> ChartValue? {
        guard let value = value() else { return nil }
        skipSpace()
        return value
    }

    mutating func value() -> ChartValue? {
        skipSpace()
        guard i < chars.count else { return nil }
        switch chars[i] {
        case "{": return object()
        case "[": return array()
        case "\"", "'", "“", "”": return string().map(ChartValue.string)
        default:
            let word = bare()
            guard !word.isEmpty else { return nil }
            switch word.lowercased() {
            case "true", "yes": return .bool(true)
            case "false", "no": return .bool(false)
            case "null", "nil", "none", "~", "nan", "undefined": return .null
            default:
                if let n = Double(word), n.isFinite { return .number(n) }
                return .string(word)
            }
        }
    }

    private mutating func object() -> ChartValue? {
        i += 1
        var fields: [(String, ChartValue)] = []
        while true {
            skipSpace()
            guard i < chars.count else { return nil }
            if chars[i] == "}" { i += 1; return .object(fields) }
            if chars[i] == "," { i += 1; continue }
            let key: String
            if "\"'“”".contains(chars[i]) {
                guard let s = string() else { return nil }
                key = s
            } else {
                var k = ""
                while i < chars.count, chars[i] != ":", chars[i] != "}", chars[i] != "," { k.append(chars[i]); i += 1 }
                key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            skipSpace()
            guard i < chars.count else { return nil }
            guard chars[i] == ":" else {
                if chars[i] == "}" || chars[i] == "," { continue }
                return nil
            }
            i += 1
            guard let v = value() else { return nil }
            fields.append((key, v))
        }
    }

    private mutating func array() -> ChartValue? {
        i += 1
        var items: [ChartValue] = []
        while true {
            skipSpace()
            guard i < chars.count else { return nil }
            if chars[i] == "]" { i += 1; return .array(items) }
            if chars[i] == "," { i += 1; continue }
            guard let v = value() else { return nil }
            items.append(v)
        }
    }

    private mutating func string() -> String? {
        let open = chars[i]
        let close: Character = open == "“" ? "”" : open
        i += 1
        var out = ""
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                let n = chars[i + 1]
                switch n {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "u":
                    if i + 5 < chars.count, let code = UInt32(String(chars[(i + 2)...(i + 5)]), radix: 16), let scalar = Unicode.Scalar(code) {
                        out.append(Character(scalar))
                        i += 6
                        continue
                    }
                    out.append(n)
                default: out.append(n)
                }
                i += 2
                continue
            }
            if c == close || (open == "\"" && c == "”") { i += 1; return out }
            out.append(c)
            i += 1
        }
        return nil
    }

    private mutating func bare() -> String {
        var out = ""
        while i < chars.count {
            let c = chars[i]
            if c == "," || c == "]" || c == "}" || c == ":" && out.isEmpty { break }
            if lineEndsWords, c == "\n" { break }
            if c == "\n" || c == "\r" { break }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" || chars[i + 1] == "*" { break }
            out.append(c)
            i += 1
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private mutating func skipSpace() {
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count, !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                i += 2
                continue
            }
            break
        }
    }
}

/// Simple YAML as a chart spec: `key: value` lines, values in flow style (`[1, 2, 3]`, `{a: 1}`) or plain,
/// nested by indentation, and `- ` lists of values or of `key: value` items.
nonisolated enum ChartYAML {
    private struct Line {
        let indent: Int
        let text: String
    }

    static func parse(_ text: String) -> ChartValue? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { raw -> Line? in
            let line = String(raw).replacingOccurrences(of: "\t", with: "  ")
            let content = stripComment(line).trimmingCharacters(in: .whitespaces)
            guard !content.isEmpty, content != "---" else { return nil }
            return Line(indent: line.prefix { $0 == " " }.count, text: content)
        }
        guard !lines.isEmpty, lines[0].text.contains(":") || lines[0].text.hasPrefix("- ") else { return nil }
        var index = 0
        return block(lines, &index, indent: lines[0].indent)
    }

    /// A line without a ` #` comment (a `#` inside quotes, as in a color, stays).
    private static func stripComment(_ line: String) -> String {
        var quote: Character?
        var previous: Character = " "
        for (n, c) in line.enumerated() {
            if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == "#", previous == " " {
                return String(line.prefix(n))
            }
            previous = c
        }
        return line
    }

    private static func block(_ lines: [Line], _ index: inout Int, indent: Int) -> ChartValue {
        if lines[index].text.hasPrefix("- ") || lines[index].text == "-" {
            var items: [ChartValue] = []
            while index < lines.count, lines[index].indent == indent, lines[index].text.hasPrefix("-") {
                let rest = String(lines[index].text.dropFirst()).trimmingCharacters(in: .whitespaces)
                let itemIndent = indent + 2
                if rest.isEmpty {
                    index += 1
                    if index < lines.count, lines[index].indent > indent { items.append(block(lines, &index, indent: lines[index].indent)) }
                    continue
                }
                if let (key, value) = pair(rest) {
                    // An item that's a mapping: its first key on the dash's line, the rest indented under it.
                    var fields: [(String, ChartValue)] = []
                    index += 1
                    fields.append((key, value ?? nested(lines, &index, parent: indent)))
                    while index < lines.count, lines[index].indent > indent, !lines[index].text.hasPrefix("- ") || lines[index].indent > itemIndent {
                        let lineIndent = lines[index].indent
                        guard let (k, v) = pair(lines[index].text) else { index += 1; continue }
                        index += 1
                        fields.append((k, v ?? nested(lines, &index, parent: lineIndent)))
                    }
                    items.append(.object(fields))
                } else {
                    items.append(scalar(rest))
                    index += 1
                }
            }
            return .array(items)
        }
        var fields: [(String, ChartValue)] = []
        while index < lines.count, lines[index].indent == indent {
            guard let (key, value) = pair(lines[index].text) else { index += 1; continue }
            index += 1
            fields.append((key, value ?? nested(lines, &index, parent: indent)))
        }
        return .object(fields)
    }

    /// The block indented under a key with no value of its own; null when there's none.
    private static func nested(_ lines: [Line], _ index: inout Int, parent: Int) -> ChartValue {
        guard index < lines.count else { return .null }
        // A list may sit at the key's own indent.
        if lines[index].indent > parent || (lines[index].indent == parent && lines[index].text.hasPrefix("- ")) {
            return block(lines, &index, indent: lines[index].indent)
        }
        return .null
    }

    /// `key: value`, the value nil when nothing follows the colon.
    private static func pair(_ text: String) -> (String, ChartValue?)? {
        var quote: Character?
        for (n, c) in text.enumerated() {
            if let q = quote { if c == q { quote = nil }; continue }
            if c == "\"" || c == "'" { quote = c; continue }
            if c == "[" || c == "{" { return nil }
            if c == ":" {
                let key = String(text.prefix(n)).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                let rest = String(text.dropFirst(n + 1)).trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { return nil }
                return (key, rest.isEmpty ? nil : scalar(rest))
            }
        }
        return nil
    }

    private static func scalar(_ text: String) -> ChartValue {
        if text.first == "[" || text.first == "{" || text.first == "\"" || text.first == "'" {
            var parser = ChartValueParser(text)
            if let value = parser.document() { return value }
        }
        var parser = ChartValueParser(text)
        return parser.value() ?? .string(text)
    }
}
