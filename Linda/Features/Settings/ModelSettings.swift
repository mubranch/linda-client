import SwiftUI

/// Per-model settings kept in Linda: for now, the context window the chat bar's ring measures against.
struct ModelSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var filter = ""

    private var shown: [AIModel] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return app.models.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    var body: some View {
        SettingsPage {
            SettingsGroup("Context window") {
                Text("How many tokens each model can hold. The ring under the chat bar fills against this. Leave a field empty to use what the server reports, or the token-usage plugin's figure.")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.vertical, 10)
                TextField("Filter models", text: $filter).textFieldStyle(SoftTextFieldStyle())
                    .padding(.bottom, 6)
                ForEach(shown) { model in
                    SettingRow(model.name, detail: detail(model)) {
                        ContextField(modelId: model.id, placeholder: model.contextWindow.map(Self.short) ?? "Auto")
                    }
                }
            }
        }
    }

    private func detail(_ model: AIModel) -> String {
        if let reported = model.contextWindow { return "Server reports \(Self.short(reported)) tokens" }
        return "The server doesn't report a size"
    }

    static func short(_ n: Int) -> String {
        if n >= 1_000_000, n % 1_000_000 == 0 { return "\(n / 1_000_000)M" }
        if n >= 1_000, n % 1_000 == 0 { return "\(n / 1_000)k" }
        if n >= 1_024, n % 1_024 == 0 { return "\(n / 1_024)Ki" }
        return "\(n)"
    }

    /// Reads "128k", "1M", "131072" or "128Ki" (1,024s).
    static func parse(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "_", with: "")
        guard !t.isEmpty else { return nil }
        let units: [(String, Double)] = [("ki", 1_024), ("mi", 1_048_576), ("k", 1_000), ("m", 1_000_000)]
        for (suffix, factor) in units where t.hasSuffix(suffix) {
            guard let d = Double(t.dropLast(suffix.count)) else { return nil }
            return Int(d * factor)
        }
        return Int(t)
    }
}

/// One model's window, saved when the field loses focus or on Return.
private struct ContextField: View {
    @Environment(AppModel.self) private var app
    let modelId: String
    let placeholder: String
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(SoftTextFieldStyle())
            .multilineTextAlignment(.trailing)
            .frame(width: 110)
            .focused($focused)
            .onAppear { text = app.contextWindows[modelId].map(ModelSettings.short) ?? "" }
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        if let value = ModelSettings.parse(text), value > 0 {
            app.contextWindows[modelId] = value
            text = ModelSettings.short(value)
        } else {
            app.contextWindows[modelId] = nil
            text = ""
        }
    }
}
