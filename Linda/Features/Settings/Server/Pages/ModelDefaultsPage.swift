import Foundation

/// Admin › Settings › Models: what every model starts from, and which models a new chat and a new person
/// start with. The server holds the default and pinned models as one text of ids with commas between them.
extension ConfigPage {
    static let modelDefaults: ConfigPage = {
        typealias F = ConfigField
        return ConfigPage(endpoint: ServerConfigEndpoint("/api/v1/configs/models"), sections: [
            ConfigSection("Models", [
                F("DEFAULT_MODELS", title: "Default models",
                  detail: "Model ids separated by commas. A new chat starts with them, unless a person or their group has chosen others.",
                  kind: .text(placeholder: "None")),
                F("DEFAULT_PINNED_MODELS", title: "Pinned models",
                  detail: "Model ids separated by commas. The server only hands this list to its apps, which pin these models to start with.",
                  kind: .text(placeholder: "None")),
                F("MODEL_ORDER_LIST", title: "Model order",
                  detail: "Model ids separated by commas, in the order the model list shows them. Models left out follow by name.",
                  kind: .list(placeholder: "Sorted by name"), empty: .array([])),
            ]),
            ConfigSection("Defaults for every model", [
                F("DEFAULT_MODEL_METADATA", title: "Default capabilities",
                  detail: "A JSON object of model details, such as capabilities, that a model has unless its own settings say otherwise.",
                  kind: .json, empty: .object([:])),
                F("DEFAULT_MODEL_PARAMS", title: "Default parameters",
                  detail: "A JSON object of parameters, such as temperature, that a chat uses unless the model or the chat sets its own.",
                  kind: .json, empty: .object([:])),
            ]),
        ])
    }()

    /// Admin › Settings › Connections: the one setting of that group that isn't a connection.
    static let connectionsCache: ConfigPage = {
        typealias F = ConfigField
        return ConfigPage(endpoint: ServerConfigEndpoint("/api/v1/configs/connections"), sections: [
            ConfigSection(nil, [
                F("ENABLE_BASE_MODELS_CACHE", title: "Remember the model list",
                  detail: "The server keeps the list of models from its connections instead of asking them each time. New models show up after the list is refreshed or a connection is saved.",
                  kind: .toggle),
            ]),
        ])
    }()
}
