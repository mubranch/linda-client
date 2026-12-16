import SwiftUI

/// Thinking levels. Only the levels a model accepts are offered.
enum Effort {
    static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

    static func sorted(_ levels: [String]) -> [String] {
        levels.sorted { (order.firstIndex(of: $0) ?? 99) < (order.firstIndex(of: $1) ?? 99) }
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
            PanelMenu(edge: .above, width: 200, debugName: "effort") {
                PanelSection("Thinking") {
                    if !levels.isEmpty {
                        row("Default", on: current == nil) { Effort.set(nil, for: model); tick += 1 }
                        ForEach(levels.reversed(), id: \.self) { level in
                            row(Effort.title(level), on: current == level) { Effort.set(level, for: model); tick += 1 }
                        }
                    } else {
                        ForEach(variants.reversed(), id: \.id) { variant in
                            row(Effort.title(variant.level), on: variant.id == model) { model = variant.id }
                        }
                    }
                }
            } label: {
                Text(current.map(Effort.title) ?? "Default").lineLimit(1).foregroundStyle(Palette.secondaryText)
            }
            .buttonStyle(HoverButtonStyle())
            .font(look.labelFont)
            .fixedSize()
            .hoverHighlight(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .tip("Thinking level")
        }
    }

    private func row(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 16)
                if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(.tint) }
            }
        }
    }
}
