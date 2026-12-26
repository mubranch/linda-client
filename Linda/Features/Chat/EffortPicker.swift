import SwiftUI

/// Thinking levels. Only the levels a model accepts are offered.
enum Effort {
    static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

    static func sorted(_ levels: [String]) -> [String] {
        levels.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
    }

    /// A gauge for the level, its needle further along the more thinking; nil (Default) leaves it to the model.
    static func symbol(_ level: String?) -> String {
        switch level {
        case nil: "sparkles"
        case "none": "gauge.with.dots.needle.0percent"
        case "minimal", "low": "gauge.with.dots.needle.33percent"
        case "medium": "gauge.with.dots.needle.50percent"
        case "high": "gauge.with.dots.needle.67percent"
        default: "gauge.with.dots.needle.100percent"
        }
    }

    static func title(_ level: String) -> String {
        switch level {
        case "none": "Off"
        case "xhigh": "Extra high"
        default: level.capitalized
        }
    }

    private static func key(_ model: String) -> String { "effort." + model }
    static func chosen(for model: String) -> String? { UserDefaults.standard.string(forKey: key(model)) }
    static func set(_ level: String?, for model: String) { UserDefaults.standard.set(level, forKey: key(model)) }

    /// Models offered once per level (for example gemini-4-neon-low … -xhigh): the level is part of the id.
    static func variants(of id: String, in models: [AIModel]) -> [(level: String, id: String)] {
        guard let level = order.first(where: { id.hasSuffix("-" + $0) }) else { return [] }
        let base = String(id.dropLast(level.count + 1))
        let found = order.compactMap { l in models.first { $0.id == base + "-" + l }.map { (l, $0.id) } }
        return found.count > 1 ? found : []
    }
}

/// The thinking level as a submenu of the Mac toolbar's model menu. Left out for models without levels.
struct EffortMenu: View {
    @Environment(AppModel.self) private var app
    @Binding var model: String
    /// A row of the chat's settings on the Mac, labelled as its other rows are.
    var inForm = false

    var body: some View {
        let levels = app.models.first { $0.id == model }?.efforts ?? []
        let variants = Effort.variants(of: model, in: app.models)
        if !levels.isEmpty {
            let current = Effort.chosen(for: model).flatMap { levels.contains($0) ? $0 : nil }
            row(current) {
                Picker(selection: Binding(get: { current ?? "" }, set: { Effort.set($0.isEmpty ? nil : $0, for: model) })) {
                    Label("Default", systemImage: Effort.symbol(nil)).tag("")
                    ForEach(levels.reversed(), id: \.self) { Label(Effort.title($0), systemImage: Effort.symbol($0)).tag($0) }
                } label: { Label("Thinking", systemImage: Effort.symbol(current)) }
            }
        } else if !variants.isEmpty {
            let current = variants.first { $0.id == model }?.level
            row(current) {
                Picker(selection: $model) {
                    ForEach(variants.reversed(), id: \.id) { Label(Effort.title($0.level), systemImage: Effort.symbol($0.level)).tag($0.id) }
                } label: { Label("Thinking", systemImage: Effort.symbol(current)) }
            }
        }
    }

    /// The picker as a submenu, or in the chat's settings as a row with the chosen level on a soft field.
    @ViewBuilder private func row(_ level: String?, @ViewBuilder picker: () -> some View) -> some View {
        #if os(macOS)
        if inForm {
            LabeledContent {
                ChatSettingsMenu(value: level.map(Effort.title) ?? "Default") { picker().pickerStyle(.inline).labelsHidden() }
                    .accessibilityLabel("Thinking")
            } label: {
                ChatSettingsLabel("Thinking", systemImage: Effort.symbol(level))
            }
        } else {
            picker().pickerStyle(.menu)
        }
        #else
        picker().pickerStyle(.menu)
        #endif
    }
}

/// The thinking level beside the model name, like the reference app's "Medium". Hidden for models without levels.
struct EffortPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Binding var model: String
    @State private var tick = 0

    private var levels: [String] { app.models.first { $0.id == model }?.efforts ?? [] }
    private var variants: [(level: String, id: String)] { Effort.variants(of: model, in: app.models) }

    private var current: String? {
        _ = tick
        if !levels.isEmpty { return Effort.chosen(for: model).flatMap { levels.contains($0) ? $0 : nil } }
        return variants.first { $0.id == model }?.level
    }

    var body: some View {
        if !levels.isEmpty || !variants.isEmpty {
            SystemMenu(edge: .above, width: 200, debugName: "effort") {
                Section("Thinking") { rows }
            } panel: {
                PanelSection("Thinking") { rows }
            } label: {
                Text(current.map(Effort.title) ?? "Default").lineLimit(1).foregroundStyle(Palette.secondaryText)
            }
            .buttonStyle(HoverButtonStyle())
            .font(look.labelFont)
            .fixedSize()
            .hoverHighlight(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .tip("Choose thinking level")
        }
    }

    @ViewBuilder private var rows: some View {
        Group {
                Group {
                    if !levels.isEmpty {
                        row("Default", symbol: Effort.symbol(nil), on: current == nil) { Effort.set(nil, for: model); tick += 1 }
                        ForEach(levels.reversed(), id: \.self) { level in
                            row(Effort.title(level), symbol: Effort.symbol(level), on: current == level) { Effort.set(level, for: model); tick += 1 }
                        }
                    } else {
                        ForEach(variants.reversed(), id: \.id) { variant in
                            row(Effort.title(variant.level), symbol: Effort.symbol(variant.level), on: variant.id == model) { model = variant.id }
                        }
                    }
                }
        }
    }

    @ViewBuilder private func row(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        MenuCheck(title: title, systemImage: symbol, on: on, action: action)
        #else
        panelRow(title, on: on, action: action)
        #endif
    }

    private func panelRow(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 16)
                if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.primaryStyle) }
            }
        }
    }
}
