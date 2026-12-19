//
//  ModelPicker.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// The one model picker: Recent, then a submenu per provider. Single choice in the composer and forms,
/// or several with checkmarks (`multiple:`) where a list of models is allowed.
struct ModelPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Binding var selection: String
    var multiple: Binding<[String]>? = nil
    /// Shown in a multi-select picker when nothing is chosen.
    var emptyLabel = "Choose model"
    @AppStorage("models.recent") private var recentRaw = ""

    /// In the composer: models asked beside `selection`, ticked with each row's checkbox, as the web app's
    /// model selector adds models; their replies show side by side.
    var also: Binding<[String]>? = nil

    init(selection: Binding<String>, inForm: Bool = false) {
        _selection = selection
        self.inForm = inForm
    }

    /// The composer's picker: one model, or several with the checkboxes.
    init(selection: Binding<String>, also: Binding<[String]>) {
        _selection = selection
        self.also = also
    }

    /// The composer's label: the model, and how many more answer beside it ("Model A + 1").
    static func label(_ name: String, extra: Int) -> String {
        extra > 0 ? "\(name) + \(extra)" : name
    }

    /// Multi-select, in forms.
    init(multiple: Binding<[String]>, emptyLabel: String) {
        _selection = .constant("")
        self.multiple = multiple
        self.emptyLabel = emptyLabel
        self.inForm = true
    }

    private var formLabel: String {
        if let ids = multiple?.wrappedValue {
            let chosen = app.models.filter { ids.contains($0.id) }
            return chosen.isEmpty ? emptyLabel : chosen.count == 1 ? chosen[0].shortName : "\(chosen.count) models"
        }
        return selection.isEmpty ? "Choose model" : app.modelName(selection)
    }

    private var recent: [AIModel] {
        let ids = [selection] + recentRaw.split(separator: ",").map(String.init).filter { $0 != selection }
        return ids.prefix(4).compactMap { id in app.models.first { $0.id == id } }
    }

    private var providers: [(name: String, models: [AIModel])] {
        var order: [String] = []
        var groups: [String: [AIModel]] = [:]
        for model in app.models {
            if groups[model.provider] == nil { order.append(model.provider) }
            groups[model.provider, default: []].append(model)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// In forms: a soft gray dropdown that opens below, without the "default" row.
    var inForm = false

    var body: some View {
        if inForm {
            menu(edge: .below) {
                HStack(spacing: 6) {
                    Text(formLabel).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                }
            }
            .buttonStyle(SoftFieldButtonStyle())
            .fixedSize()
        } else {
            menu(edge: .above) {
                Text(selection.isEmpty ? "Choose model"
                     : Self.label(app.modelName(selection), extra: also?.wrappedValue.filter { $0 != selection }.count ?? 0))
                    .lineLimit(1)
                    .help(([selection] + (also?.wrappedValue ?? [])).map { app.modelName($0) }.joined(separator: ", "))
            }
            .uiTestID("model.picker")
            .buttonStyle(HoverButtonStyle(inset: 6))
            .foregroundStyle(Palette.primaryStyle)
            .font(look.labelFont)
            .fixedSize()
            .hoverHighlight(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        }
    }

    private func menu<L: View>(edge: PanelEdge, @ViewBuilder label: @escaping () -> L) -> some View {
        PanelMenu(edge: edge, width: 320, debugName: inForm ? nil : "model") {
            if multiple == nil, !recent.isEmpty {
                PanelSection("Recent") { ForEach(recent) { item($0, name: $0.name) } }
                MenuDivider()
            }
            ForEach(providers, id: \.name) { group in
                let picked = multiple.map { ids in group.models.filter { ids.wrappedValue.contains($0.id) }.count } ?? 0
                PanelSubmenu(group.name, systemImage: AIModel.providerIcons[group.name] ?? "cloud",
                             detail: picked > 0 ? "\(picked) of \(group.models.count)" : "\(group.models.count)") {
                    ForEach(group.models) { item($0, name: $0.shortName) }
                }
            }
            if let multiple, !multiple.wrappedValue.isEmpty {
                MenuDivider()
                Button("Clear", systemImage: "xmark") { multiple.wrappedValue = [] }
            }
            if !inForm {
                MenuDivider()
                Button("Use as default for new chats", systemImage: "star") { app.selectedModelId = selection }
                    .disabled(selection == app.selectedModelId)
            }
        } label: { label() }
    }

    @ViewBuilder private func item(_ model: AIModel, name: String) -> some View {
        if let multiple {
            let on = multiple.wrappedValue.contains(model.id)
            Button {
                if on { multiple.wrappedValue.removeAll { $0 == model.id } } else { multiple.wrappedValue.append(model.id) }
            } label: {
                HStack {
                    Text(name).lineLimit(1)
                    Spacer(minLength: 16)
                    if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(.tint) }
                }
            }
            .buttonStyle(PanelRowButtonStyle(keepsOpen: true))
        } else {
            single(model, name: name)
        }
    }

    private func single(_ model: AIModel, name: String) -> some View {
        Button {
            selection = model.id
            also?.wrappedValue = []
            let ids = [model.id] + recentRaw.split(separator: ",").map(String.init).filter { $0 != model.id }
            recentRaw = ids.prefix(6).joined(separator: ",")
        } label: {
            HStack(spacing: 8) {
                if let also { checkbox(model, also: also) }
                Text(name).lineLimit(1)
                Spacer(minLength: 16)
                if model.id == selection {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(.tint)
                }
            }
        }
        .uiTestID("model.item.\(model.id)")
    }

    /// Ticks a model to answer beside the others (the menu stays open); the row itself picks only it.
    private func checkbox(_ model: AIModel, also: Binding<[String]>) -> some View {
        let on = model.id == selection || also.wrappedValue.contains(model.id)
        return Image(systemName: on ? "checkmark.square.fill" : "square")
            .font(.system(size: 14))
            .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Palette.secondaryText))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .highPriorityGesture(TapGesture().onEnded {
                (selection, also.wrappedValue) = Self.toggled(model.id, selection: selection, also: also.wrappedValue)
            })
            .accessibilityLabel(on ? "Don't ask \(model.name)" : "Also ask \(model.name)")
            .accessibilityAddTraits(.isButton)
            .uiTestID("model.check.\(model.id)")
    }

    /// A checkbox's tick: adds the model beside the others, or takes it out; the last one stays, and taking
    /// out the first model makes the next one first.
    static func toggled(_ id: String, selection: String, also: [String]) -> (selection: String, also: [String]) {
        let others = also.filter { $0 != selection }
        if id == selection {
            guard let next = others.first else { return (selection, others) }
            return (next, Array(others.dropFirst()))
        }
        if others.contains(id) { return (selection, others.filter { $0 != id }) }
        return (selection, others + [id])
    }
}

