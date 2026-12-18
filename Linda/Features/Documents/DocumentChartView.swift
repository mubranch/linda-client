import Charts
import SwiftUI

// A ```chart block drawn with Swift Charts in its page's or slide's theme: the theme's accents and a categorical
// palette that reads on its background, its fonts, quiet gridlines, values in the chart's own format. The same
// view draws the panel, the slide PDF (vector) and the PNGs embedded in HTML, Word and PowerPoint.

/// What a chart is drawn with: the theme's colors and fonts, and the size of its text.
struct DocChartLook {
    var palette: SlidePalette
    var headingFont: SlideFont
    var bodyFont: SlideFont
    /// The body text's size; labels and titles are sized from it.
    var size: CGFloat
    /// The plot's height; nil for one from the text size.
    var plotHeight: CGFloat?
    /// Leaves out the chart's own title (a slide's title says it already).
    var showsTitle = true

    var background: SlideColor { palette.background.withAlpha(1) }
    var text: Color { palette.text.color }
    var muted: Color { palette.muted.color }
    var grid: Color { palette.text.withAlpha(background.isDark ? 0.16 : 0.1).color }
    var axisLine: Color { palette.text.withAlpha(0.32).color }

    func font(_ scale: CGFloat, _ weight: Font.Weight = .regular, heading: Bool = false) -> Font {
        SlideTheme.font(heading ? headingFont : bodyFont, size: (size * scale).rounded(), weight: weight)
    }
}

struct DocChartView: View {
    let chart: DocChart
    let look: DocChartLook

    private var colors: [SlideColor] {
        DocChartPalette.colors(count: max(chart.colorCount, 1), palette: look.palette, custom: chart.colors)
    }

    var body: some View {
        let colors = colors
        VStack(alignment: .leading, spacing: look.size * 0.5) {
            if look.showsTitle, chart.title != nil || chart.subtitle != nil {
                VStack(alignment: .leading, spacing: look.size * 0.15) {
                    if let title = chart.title {
                        Text(title).font(look.font(1.02, .semibold, heading: true)).foregroundStyle(look.text)
                    }
                    if let subtitle = chart.subtitle {
                        Text(subtitle).font(look.font(0.86)).foregroundStyle(look.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if chart.showsLegend, chart.legendOnTop, !chart.kind.isRadial { legend(colors) }
            if chart.kind.isRadial {
                radial(colors)
            } else if chart.kind == .horizontalBar {
                horizontalBars(colors)
                if chart.showsLegend, !chart.legendOnTop { legend(colors) }
            } else {
                plot(colors)
                    .frame(height: plotHeight)
                if chart.showsLegend, !chart.legendOnTop { legend(colors) }
            }
            if let note = footnote {
                Text(note).font(look.font(0.74)).foregroundStyle(look.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, look.size * 0.2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var plotHeight: CGFloat {
        if let height = look.plotHeight { return height }
        return (look.size * 17).rounded()
    }

    /// The caption and the source, under the chart.
    private var footnote: String? {
        let parts = [chart.caption, chart.source.map { "Source: " + $0 }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    private var accessibilityText: String {
        var parts = [chart.title ?? "Chart"]
        if chart.kind.isRadial {
            parts += chart.slices.map { "\($0.label) \(chart.format.string($0.value))" }
        } else {
            for s in chart.series {
                let values = zip(chart.labels, s.values).compactMap { label, v in v.map { "\(label) \(chart.format.string($0))" } }
                parts.append((chart.series.count > 1 ? s.name + ": " : "") + values.joined(separator: ", "))
            }
        }
        return parts.joined(separator: ". ")
    }

    // MARK: Rows

    private struct Row: Identifiable {
        let id: Int
        let label: String
        let series: String
        let value: Double
    }

    private var rows: [Row] {
        var out: [Row] = []
        for s in chart.series {
            for (n, label) in chart.labels.enumerated() {
                if let value = s.values[safe: n] ?? nil { out.append(Row(id: out.count, label: label, series: s.name, value: value)) }
            }
        }
        return out
    }

    // MARK: Cartesian

    @ViewBuilder private func plot(_ colors: [SlideColor]) -> some View {
        let names = chart.series.map(\.name)
        let range = colors.prefix(names.count).map(\.color)
        let base = Chart {
            marks
        }
        .chartForegroundStyleScale(domain: names, range: range)
        .chartLegend(.hidden)
        if chart.kind == .scatter {
            base
                .chartXAxis { valueAxis(vertical: false) }
                .chartYAxis { valueAxis(vertical: true) }
                .modifier(AxisTitles(x: chart.xTitle, y: chart.yTitle, look: look))
        } else {
            base
                .chartXAxis {
                    AxisMarks(preset: .aligned) { _ in
                        AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(look.axisLine)
                        AxisValueLabel(collisionResolution: .greedy).font(look.font(0.78)).foregroundStyle(look.muted)
                    }
                }
                .chartYAxis { valueAxis(vertical: true) }
                .chartYScale(domain: valueDomain)
                .modifier(AxisTitles(x: chart.xTitle, y: chart.yTitle, look: look))
        }
    }

    private func valueAxis(vertical: Bool) -> some AxisContent {
        AxisMarks(position: vertical ? .leading : .bottom, values: .automatic(desiredCount: 5)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(look.grid)
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(chart.format.string(number, axis: true)).font(look.font(0.74).monospacedDigit()).foregroundStyle(look.muted)
                }
            }
        }
    }

    /// The value axis's range: the spec's own bounds, else from zero (or the lowest value, for lines) to a little
    /// over the highest, so bars are honest and labels have room.
    private var valueDomain: ClosedRange<Double> {
        let extent = chart.valueExtent
        var low = chart.yMin ?? extent.min
        var high = chart.yMax ?? extent.max
        if chart.yMax == nil {
            let span = max(high - low, abs(high) * 0.1, 1e-9)
            high += span * (chart.showsValues ? 0.12 : 0.04)
        }
        if chart.yMin == nil, chart.kind == .line, low > 0 {
            let span = max(high - low, 1e-9)
            low = max(0, low - span * 0.15)
        }
        if chart.yMin == nil, low < 0 { low -= max(high - low, 1e-9) * 0.04 }
        if high <= low { high = low + 1 }
        return low...high
    }

    @ChartContentBuilder private var marks: some ChartContent {
        let multi = chart.series.count > 1
        let rows = rows
        switch chart.kind {
        case .bar:
            if multi {
                ForEach(rows) { row in
                    BarMark(x: .value("Category", row.label), y: .value("Value", row.value), width: .ratio(0.82))
                        .foregroundStyle(by: .value("Series", row.series))
                        .position(by: .value("Series", row.series))
                        .cornerRadius(2.5)
                        .annotation(position: row.value < 0 ? .bottom : .top, spacing: 3) { valueLabel(row.value) }
                }
            } else {
                ForEach(rows) { row in
                    BarMark(x: .value("Category", row.label), y: .value("Value", row.value), width: .ratio(0.62))
                        .foregroundStyle(by: .value("Series", row.series))
                        .cornerRadius(2.5)
                        .annotation(position: row.value < 0 ? .bottom : .top, spacing: 3) { valueLabel(row.value) }
                }
            }
        case .stackedBar:
            ForEach(rows) { row in
                BarMark(x: .value("Category", row.label), y: .value("Value", row.value), width: .ratio(0.62))
                    .foregroundStyle(by: .value("Series", row.series))
            }
        case .line:
            ForEach(rows) { row in
                LineMark(x: .value("Category", row.label), y: .value("Value", row.value), series: .value("Series", row.series))
                    .foregroundStyle(by: .value("Series", row.series))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: max(2, look.size * 0.16), lineCap: .round, lineJoin: .round))
            }
            if chart.labels.count <= 24 {
                ForEach(rows) { row in
                    PointMark(x: .value("Category", row.label), y: .value("Value", row.value))
                        .foregroundStyle(by: .value("Series", row.series))
                        .symbolSize(look.size * 2.4)
                }
            }
        case .area:
            ForEach(rows) { row in
                AreaMark(x: .value("Category", row.label), y: .value("Value", row.value), stacking: multi ? .standard : .unstacked)
                    .foregroundStyle(by: .value("Series", row.series))
                    .interpolationMethod(.monotone)
                    .opacity(multi ? 0.85 : 0.28)
            }
            if !multi {
                ForEach(rows) { row in
                    LineMark(x: .value("Category", row.label), y: .value("Value", row.value))
                        .foregroundStyle(by: .value("Series", row.series))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: max(2, look.size * 0.16), lineCap: .round, lineJoin: .round))
                }
            }
        case .scatter:
            ForEach(Array(chart.series.enumerated()), id: \.offset) { _, s in
                ForEach(Array(s.points.enumerated()), id: \.offset) { _, point in
                    PointMark(x: .value("X", point.x), y: .value("Y", point.y))
                        .foregroundStyle(by: .value("Series", s.name))
                        .symbolSize(look.size * 3.2)
                        .opacity(0.85)
                }
            }
        case .pie, .donut, .horizontalBar:
            // Drawn by their own views.
            ForEach(rows) { row in
                BarMark(x: .value("Category", row.label), y: .value("Value", row.value))
            }
        }
    }

    @ViewBuilder private func valueLabel(_ value: Double) -> some View {
        if chart.showsValues {
            Text(chart.format.string(value)).font(look.font(0.7, .medium).monospacedDigit()).foregroundStyle(look.text.opacity(0.78))
        }
    }

    // MARK: Horizontal bars

    /// Bars along rows, each labelled at its end, their categories in a column to the left; several series make
    /// a group of thinner bars per category. Drawn directly, so labels and bars always line up.
    private func horizontalBars(_ colors: [SlideColor]) -> some View {
        let all = chart.series.flatMap { $0.values.compactMap { $0 } }
        let high = max(chart.yMax ?? (all.max() ?? 0), 0), low = min(chart.yMin ?? 0, all.min() ?? 0, 0)
        let span = max(high - low, 1e-9)
        let multi = chart.series.count > 1
        let barHeight = (look.size * (multi ? 0.95 : 1.35)).rounded()
        let labelWidth = min(look.size * 11, CGFloat(chart.labels.map(\.count).max() ?? 4) * look.size * 0.52 + look.size * 0.5)
        return VStack(alignment: .leading, spacing: look.size * (multi ? 0.8 : 0.55)) {
            ForEach(Array(chart.labels.enumerated()), id: \.offset) { n, label in
                HStack(alignment: .center, spacing: look.size * 0.7) {
                    Text(label).font(look.font(0.8)).foregroundStyle(look.text.opacity(0.85))
                        .lineLimit(2).multilineTextAlignment(.trailing)
                        .frame(width: labelWidth, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(chart.series.enumerated()), id: \.offset) { s, series in
                            let value = series.values[safe: n] ?? nil
                            GeometryReader { geo in
                                let room = geo.size.width - look.size * 4
                                let width = max(CGFloat(((value ?? 0) - low) / span) * room, value == nil ? 0 : 2)
                                HStack(spacing: look.size * 0.35) {
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .fill((colors[safe: s] ?? .black).color)
                                        .frame(width: width)
                                    if let value, chart.showValues != false {
                                        Text(chart.format.string(value)).font(look.font(0.72, .medium).monospacedDigit())
                                            .foregroundStyle(look.text.opacity(0.78)).fixedSize()
                                    }
                                }
                            }
                            .frame(height: barHeight)
                        }
                    }
                }
            }
        }
        .padding(.vertical, look.size * 0.2)
    }

    // MARK: Pie and donut

    private func radial(_ colors: [SlideColor]) -> some View {
        let slices = chart.slices
        let total = slices.reduce(0) { $0 + $1.value }
        let side = look.plotHeight ?? (look.size * 14).rounded()
        let domain = chart.labels
        let range = colors.prefix(domain.count).map(\.color)
        return HStack(alignment: .center, spacing: look.size * 2) {
            Chart {
                ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                    SectorMark(angle: .value("Value", slice.value), innerRadius: .ratio(chart.kind == .donut ? 0.6 : 0),
                               angularInset: 1.2)
                        .cornerRadius(chart.kind == .donut ? 3 : 2)
                        .foregroundStyle(by: .value("Slice", slice.label))
                }
            }
            .chartForegroundStyleScale(domain: domain, range: range)
            .chartLegend(.hidden)
            .chartBackground { _ in
                if chart.kind == .donut, !chart.format.isPercent {
                    VStack(spacing: 0) {
                        Text(chart.format.string(total)).font(look.font(1.15, .semibold, heading: true).monospacedDigit())
                            .foregroundStyle(look.text)
                        Text("Total").font(look.font(0.7)).foregroundStyle(look.muted)
                    }
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(side * 0.2)
                }
            }
            .frame(width: side, height: side)
            if chart.showsLegend {
                VStack(alignment: .leading, spacing: look.size * 0.45) {
                    ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                        let n = domain.firstIndex(of: slice.label) ?? 0
                        HStack(alignment: .firstTextBaseline, spacing: look.size * 0.5) {
                            Circle().fill((colors[safe: n] ?? .black).color).frame(width: look.size * 0.6, height: look.size * 0.6)
                            Text(slice.label).font(look.font(0.82)).foregroundStyle(look.text).lineLimit(1).fixedSize()
                            Spacer(minLength: look.size * 0.5)
                            Text(chart.format.isPercent ? chart.format.string(slice.value) : chart.format.string(slice.value) + "  " + percent(slice.value, of: total))
                                .font(look.font(0.78).monospacedDigit()).foregroundStyle(look.muted).lineLimit(1).fixedSize()
                        }
                    }
                }
                .frame(maxWidth: look.size * 15)
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func percent(_ value: Double, of total: Double) -> String {
        guard total > 0 else { return "" }
        let share = value / total * 100
        return (share < 10 ? String(format: "%.1f", share) : String(format: "%.0f", share)) + "%"
    }

    // MARK: Legend

    private func legend(_ colors: [SlideColor]) -> some View {
        FlowLayout(spacing: look.size * 1.1, leading: true) {
            ForEach(Array(chart.series.enumerated()), id: \.offset) { n, s in
                HStack(spacing: look.size * 0.4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill((colors[safe: n] ?? .black).color)
                        .frame(width: look.size * 0.75, height: chart.kind == .line ? max(2.5, look.size * 0.18) : look.size * 0.6)
                    Text(s.name).font(look.font(0.78)).foregroundStyle(look.text.opacity(0.85)).fixedSize()
                }
            }
        }
    }
}

/// Axis titles, only when the spec gives them (an empty one would still take room).
private struct AxisTitles: ViewModifier {
    let x: String?
    let y: String?
    let look: DocChartLook

    func body(content: Content) -> some View {
        switch (x, y) {
        case (let x?, let y?):
            content.chartXAxisLabel(alignment: .center) { title(x) }.chartYAxisLabel(position: .leading) { title(y) }
        case (let x?, nil): content.chartXAxisLabel(alignment: .center) { title(x) }
        case (nil, let y?): content.chartYAxisLabel(position: .leading) { title(y) }
        case (nil, nil): content
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(look.font(0.74, .medium)).foregroundStyle(look.muted)
    }
}

/// A chart block that can't be drawn yet (still streaming, or not a chart spec): a quiet card.
struct DocChartPlaceholder: View {
    let look: DocChartLook
    var label = "Chart"

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(look.palette.surface.color)
            .frame(height: (look.size * 9).rounded())
            .overlay {
                Label(label, systemImage: "chart.bar.xaxis")
                    .font(look.font(0.82))
                    .foregroundStyle(look.muted)
            }
            .accessibilityLabel(label)
    }
}

extension DocChartView {
    /// The chart as a PNG `width` points wide at `scale`, for an export; nil when it can't be drawn.
    @MainActor static func png(_ chart: DocChart, look: DocChartLook, width: CGFloat, scale: CGFloat = 2) -> (data: Data, size: CGSize)? {
        let renderer = ImageRenderer(content:
            DocChartView(chart: chart, look: look)
                .frame(width: width)
                .padding(.horizontal, 2)
                .background(look.palette.background.withAlpha(1).color)
                .environment(\.colorScheme, look.background.isDark ? .dark : .light)
        )
        renderer.proposedSize = ProposedViewSize(width: width + 4, height: nil)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        guard let data = DocImageData.png(image) else { return nil }
        return (data, CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }
}
