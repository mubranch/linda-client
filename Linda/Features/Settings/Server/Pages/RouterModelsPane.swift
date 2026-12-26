import SwiftUI

/// Router models (Admin › Settings › Models › Router models): a model in the list that answers with one of
/// several other models, chosen by its routes. A route sends a request to its model always, when the
/// message matches a pattern, or when a scoring engine finds that the request fits a condition written in
/// plain words. The server tries patterns first, then conditions, then the routes without either, and
/// stores them in that order. The list is one setting, saved whole.
///
/// The server refuses a route with a key it doesn't know, and keeps unknown keys of a model's `meta` and
/// `config`; everything Linda doesn't show goes back as it came.
nonisolated enum RouterModels {
    nonisolated static let key = "ROUTER_MODELS"
    nonisolated static let endpoint = ServerConfigEndpoint("/api/v1/configs/router_models")
    nonisolated static let decisions: ConfigPath = ["config", "decisions"]

    nonisolated enum Match: String, Hashable, Sendable, CaseIterable {
        case always, condition, pattern
    }

    nonisolated static func list(in group: JSONValue?) -> [JSONValue] { group?[key]?.array ?? [] }

    /// A router model before anything is typed, with an ID none of the others has.
    nonisolated static func new(taking ids: [String]) -> JSONValue {
        var id = "router", number = 1
        while ids.contains(id) {
            number += 1
            id = "router-\(number)"
        }
        return .object(["id": .string(id), "name": .string(""),
                        "meta": .object(["routes": .array([route(model: "")]), "strategy": .string("first")]),
                        "config": .object([:])])
    }

    nonisolated static func route(model id: String) -> JSONValue { .object(["model_id": .string(id)]) }

    nonisolated static func routes(of model: JSONValue) -> [JSONValue] { model["meta"]?["routes"]?.array ?? [] }

    nonisolated static func model(_ model: JSONValue, settingRoutes routes: [JSONValue]) -> JSONValue {
        model.setting(["meta", "routes"], to: .array(routes))
    }

    /// How a route is chosen. A pattern or condition being typed (still empty) counts.
    nonisolated static func match(of route: JSONValue) -> Match {
        if case .string? = route["pattern"] { return .pattern }
        if case .string? = route["condition"] { return .condition }
        return .always
    }

    /// The route's pattern or condition.
    nonisolated static func text(of route: JSONValue) -> String {
        switch match(of: route) {
        case .pattern: route["pattern"]?.string ?? ""
        case .condition: route["condition"]?.string ?? ""
        case .always: ""
        }
    }

    /// The route chosen another way: its text moves along, and a route has a pattern or a condition, never both.
    nonisolated static func route(_ route: JSONValue, match: Match, text: String) -> JSONValue {
        var object = route.object ?? [:]
        object["pattern"] = nil
        object["condition"] = nil
        switch match {
        case .pattern: object["pattern"] = .string(text)
        case .condition: object["condition"] = .string(text)
        case .always: break
        }
        return .object(object)
    }

    nonisolated static func route(_ route: JSONValue, model id: String) -> JSONValue {
        var object = route.object ?? [:]
        object["model_id"] = .string(id)
        return .object(object)
    }

    /// Conditions are judged by a scoring engine, so a model with one needs the engine's settings.
    nonisolated static func needsDecisions(_ model: JSONValue) -> Bool {
        routes(of: model).contains { !(($0["condition"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    }

    /// The model as it is put in the list: ID and name trimmed, a route's empty pattern or condition taken
    /// out, and the scoring engine named when a condition needs one (the server fills in the rest).
    nonisolated static func cleaned(_ model: JSONValue) -> JSONValue {
        var object = model.object ?? [:]
        object["id"] = .string((model["id"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        object["name"] = .string((model["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        var out = JSONValue.object(object)
        let cleanedRoutes = routes(of: out).map { entry -> JSONValue in
            var route = entry.object ?? [:]
            for key in ["pattern", "condition"] {
                let text = (route[key]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                route[key] = text.isEmpty ? nil : .string(text)
            }
            return .object(route)
        }
        out = self.model(out, settingRoutes: cleanedRoutes)
        if needsDecisions(out), out.value(at: decisions)?.object == nil {
            out = out.setting(decisions, to: .object(["engine": .string("decisions")]))
        }
        return out
    }

    /// What keeps a model from being put in the list, as the server would refuse it; nil when it reads.
    nonisolated static func problem(_ edited: JSONValue, otherIDs: [String]) -> String? {
        let model = cleaned(edited)
        let id = model["id"]?.string ?? ""
        if id.isEmpty { return "Give the router model an ID." }
        if otherIDs.contains(id) { return "Another router model already has this ID." }
        if (model["name"]?.string ?? "").isEmpty { return "Give the router model a name." }
        let list = routes(of: model)
        if list.isEmpty { return "Add at least one route." }
        if list.contains(where: { ($0["model_id"]?.string ?? "").isEmpty }) { return "Choose a model for every route." }
        guard needsDecisions(model) else { return nil }
        let engine = model.value(at: decisions)
        if engine?["engine"]?.string == "structured_outputs", (engine?["model_id"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            return "Choose the model that judges the conditions."
        }
        if let threshold = engine?["threshold"], !threshold.isNull {
            guard let value = threshold.double, (0...1).contains(value) else { return "The threshold is a number from 0 to 1." }
        }
        return nil
    }

    /// The gray line under a router model's name.
    nonisolated static func summary(of model: JSONValue) -> String {
        let count = routes(of: model).count
        var parts = [model["id"]?.string ?? "", "\(count) \(count == 1 ? "route" : "routes")"]
        if model["meta"]?["strategy"]?.string == "random" { parts.append("Picks at random") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    nonisolated static func list(_ list: [JSONValue], putting model: JSONValue, at index: Int?) -> [JSONValue] {
        var list = list
        if let index, list.indices.contains(index) { list[index] = model } else { list.append(model) }
        return list
    }

    nonisolated static func list(_ list: [JSONValue], removing index: Int) -> [JSONValue] {
        var list = list
        if list.indices.contains(index) { list.remove(at: index) }
        return list
    }
}

/// Admin › Settings › Router models.
struct ServerRouterModelsPane: View {
    @Environment(AppModel.self) private var app
    @State private var store = ServerConfigStore(endpoint: RouterModels.endpoint)

    private struct Editing: Identifiable {
        let id = UUID()
        /// nil: a new router model.
        var index: Int?
        var model: JSONValue
    }

    @State private var editing: Editing?
    @State private var removing: Int?

    private var models: [JSONValue] { RouterModels.list(in: store.draft) }

    var body: some View {
        SettingsPage {
            ServerConfigStatus(store: store)
            if store.phase == .ready {
                SettingsGroup("Router models") {
                    ForEach(Array(models.enumerated()), id: \.offset) { index, model in
                        let name = model["name"]?.string ?? ""
                        SettingRow(name.isEmpty ? (model["id"]?.string ?? "Unnamed") : name, detail: RouterModels.summary(of: model)) {
                            HStack(spacing: 8) {
                                Button("Edit…") { editing = Editing(index: index, model: model) }
                                    .uiTestID("settings.routerModels.edit.\(index)")
                                Button("Remove…", role: .destructive) { removing = index }
                                    .uiTestID("settings.routerModels.remove.\(index)")
                            }
                            .buttonStyle(SettingButtonStyle())
                        }
                    }
                    SettingRow("New router model", detail: "A model that hands each request to one of several models, chosen by rules you set.") {
                        Button("Add…") {
                            editing = Editing(index: nil, model: RouterModels.new(taking: models.compactMap { $0["id"]?.string }))
                        }
                        .buttonStyle(SettingButtonStyle())
                        .uiTestID("settings.routerModels.add")
                    }
                }
                ServerConfigSaveBar(store: store)
            }
        }
        .task { if let api = app.api { await store.load(api: api) } }
        .sheet(item: $editing) { item in
            let others = models.enumerated().filter { $0.offset != item.index }.compactMap { $0.element["id"]?.string }
            RouterModelEditor(model: item.model, isNew: item.index == nil, otherIDs: others) { edited in
                store.set([RouterModels.key], .array(RouterModels.list(models, putting: edited, at: item.index)))
            }
        }
        .confirmationDialog("Remove \(removingName)?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let index = removing { store.set([RouterModels.key], .array(RouterModels.list(models, removing: index))) }
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: {
            Text("Once you save, it leaves the model list, and who may use it is forgotten.")
        }
    }

    private var removingName: String {
        guard let index = removing, models.indices.contains(index) else { return "this router model" }
        let name = models[index]["name"]?.string ?? ""
        return name.isEmpty ? (models[index]["id"]?.string ?? "this router model") : name
    }
}

/// One router model being edited. Done puts it in the list; the pane's Save sends the list to the server.
private struct RouterModelEditor: View {
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    let otherIDs: [String]
    let done: (JSONValue) -> Void

    @State private var model: JSONValue
    @State private var threshold: String

    init(model: JSONValue, isNew: Bool, otherIDs: [String], done: @escaping (JSONValue) -> Void) {
        self.isNew = isNew
        self.otherIDs = otherIDs
        self.done = done
        _model = State(initialValue: model)
        _threshold = State(initialValue: ConfigFieldText.text(model.value(at: RouterModels.decisions + ["threshold"])))
    }

    private var routes: [JSONValue] { RouterModels.routes(of: model) }
    private var problem: String? {
        if !threshold.trimmingCharacters(in: .whitespaces).isEmpty, RouterModels.needsDecisions(model) {
            guard let value = ConfigFieldText.decimal(threshold, empty: .null)?.double, (0...1).contains(value) else {
                return "The threshold is a number from 0 to 1."
            }
        }
        return RouterModels.problem(model, otherIDs: otherIDs)
    }

    var body: some View {
        SheetContainer(isNew ? "New Router Model" : "Edit Router Model", width: .form,
                       primary: SheetAction(title: "Done", isEnabled: problem == nil) {
                           done(RouterModels.cleaned(model))
                           dismiss()
                       },
                       id: "routerModel.edit") {
            SheetSection {
                SheetField("Name") {
                    TextField("Name", text: text(["name"]), prompt: Text("Shown in the model list"))
                }
                SheetField("ID", detail: isNew ? "What chats and other apps call it. It can't be one a model already has." : "An ID stays as it was made.") {
                    if isNew {
                        TextField("ID", text: text(["id"]), prompt: Text("router")).serverEntry()
                    } else {
                        Text(model["id"]?.string ?? "").foregroundStyle(Palette.secondaryText).textSelection(.enabled)
                    }
                }
                SheetField("When several models fit", detail: "Among the routes that fit a request.") {
                    Picker("When several models fit", selection: text(["meta", "strategy"], empty: "first")) {
                        ServerChoices(list: [("first", "Use the first"), ("random", "Pick one at random")],
                                      current: model["meta"]?["strategy"]?.string ?? "first")
                    }
                    .fixedSize()
                }
                if let problem { SheetNote(text: problem, kind: .warning) }
            }
            ForEach(Array(routes.enumerated()), id: \.offset) { index, route in
                RouterRouteSection(number: index + 1, route: route, canRemove: routes.count > 1,
                                   change: { setRoute(index, $0) }, remove: { removeRoute(index) })
            }
            SheetSection {
                SheetField("New route", detail: "The server tries patterns first, then conditions, then the routes that always apply.") {
                    Button("Add Route") { setRoutes(routes + [RouterModels.route(model: "")]) }
                        .buttonStyle(SettingButtonStyle())
                }
            }
            if RouterModels.needsDecisions(model) {
                engineSection
            } else if model.value(at: RouterModels.decisions)?.object != nil {
                // The server drops a model's judging settings once none of its routes has a condition.
                SheetSection {
                    SheetNote(text: "No route has a condition now, so saving forgets how conditions were judged, the API key included.", kind: .warning)
                }
            }
        }
    }

    private var engine: String { model.value(at: RouterModels.decisions + ["engine"])?.string ?? "decisions" }

    private var engineSection: some View {
        SheetSection("Judging conditions") {
            SheetField("Judged by", detail: "What rates how well a request fits each condition.") {
                Picker("Judged by", selection: text(RouterModels.decisions + ["engine"], empty: "decisions")) {
                    ServerChoices(list: [("decisions", "A Decisions API"), ("structured_outputs", "One of the server's models")],
                                  current: engine)
                }
                .fixedSize()
            }
            if engine == "structured_outputs" {
                SheetField("Model") {
                    ModelPicker(selection: text(RouterModels.decisions + ["model_id"]), inForm: true)
                }
            } else {
                SheetField("API URL") {
                    TextField("API URL", text: text(RouterModels.decisions + ["api_base_url"]), prompt: Text("https://api.openai.com/v1"))
                        .serverEntry(url: true)
                }
                SheetField("API key") {
                    SecureField("API key", text: text(RouterModels.decisions + ["api_key"]), prompt: Text("None")).privacySensitive()
                }
                SheetField("Model", detail: "The model's name at that API.") {
                    TextField("Model", text: text(RouterModels.decisions + ["model"]), prompt: Text("The server's default")).serverEntry()
                }
            }
            SheetField("Threshold", detail: "From 0 to 1: how well a request has to fit a condition for its route to be used.") {
                TextField("Threshold", text: $threshold, prompt: Text("0.5"))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .onChange(of: threshold) { _, new in
                        if new.trimmingCharacters(in: .whitespaces).isEmpty {
                            // An emptied field gives the number up, so the server's own 0.5 applies; a null
                            // there is refused, so the key itself goes.
                            if var decisions = model.value(at: RouterModels.decisions)?.object, decisions["threshold"] != nil {
                                decisions["threshold"] = nil
                                model = model.setting(RouterModels.decisions, to: .object(decisions))
                            }
                        } else if let value = ConfigFieldText.decimal(new, empty: .null), !value.isNull {
                            model = model.setting(RouterModels.decisions + ["threshold"], to: value)
                        }
                    }
            }
            SheetTextArea(label: "Instructions for judging", text: text(RouterModels.decisions + ["prompt"]),
                          placeholder: "The server's own instructions", lines: 2...8)
        }
    }

    /// A text of the model. `empty` is what shows where the server holds nothing.
    private func text(_ path: ConfigPath, empty: String = "") -> Binding<String> {
        Binding(get: { model.value(at: path)?.string ?? empty },
                set: { model = model.setting(path, to: .string($0)) })
    }

    private func setRoutes(_ routes: [JSONValue]) {
        model = RouterModels.model(model, settingRoutes: routes)
    }

    private func setRoute(_ index: Int, _ route: JSONValue) {
        var list = routes
        guard list.indices.contains(index) else { return }
        list[index] = route
        setRoutes(list)
    }

    private func removeRoute(_ index: Int) {
        var list = routes
        guard list.indices.contains(index), list.count > 1 else { return }
        list.remove(at: index)
        setRoutes(list)
    }
}

/// One route: the model it sends to, and when.
private struct RouterRouteSection: View {
    let number: Int
    let route: JSONValue
    let canRemove: Bool
    let change: (JSONValue) -> Void
    let remove: () -> Void

    private var match: RouterModels.Match { RouterModels.match(of: route) }

    var body: some View {
        SheetSection("Route \(number)") {
            SheetField("Model") {
                ModelPicker(selection: Binding(get: { route["model_id"]?.string ?? "" },
                                               set: { change(RouterModels.route(route, model: $0)) }), inForm: true)
            }
            SheetField("Use it") {
                Picker("Use it", selection: Binding(get: { match }, set: { change(RouterModels.route(route, match: $0, text: RouterModels.text(of: route))) })) {
                    Text("Always").tag(RouterModels.Match.always)
                    Text("When the message matches a pattern").tag(RouterModels.Match.pattern)
                    Text("When the request fits a condition").tag(RouterModels.Match.condition)
                }
                .fixedSize()
            }
            switch match {
            case .pattern:
                SheetField("Pattern", detail: "A regular expression looked for in the message.") {
                    TextField("Pattern", text: matchText, prompt: Text("^/code\\b")).serverEntry()
                }
            case .condition:
                SheetTextArea(label: "Condition", text: matchText,
                              placeholder: "In plain words, such as: the request is about writing or fixing code", lines: 1...5)
            case .always:
                EmptyView()
            }
            if canRemove {
                SheetField("Take this route out") {
                    Button("Remove Route", role: .destructive) { remove() }.buttonStyle(SettingButtonStyle())
                }
            }
        }
    }

    private var matchText: Binding<String> {
        Binding(get: { RouterModels.text(of: route) },
                set: { change(RouterModels.route(route, match: match, text: $0)) })
    }
}
