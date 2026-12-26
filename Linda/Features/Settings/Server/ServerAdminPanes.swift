import SwiftUI

/// The server's own settings (Open WebUI's Admin Panel › Settings), for admins. Each pane edits one or more
/// settings groups of the server and saves them there.
extension SettingsPane {
    /// In the order of the settings sidebar.
    static let serverAdmin: [SettingsPane] = [.serverGeneral, .serverUsers, .serverGroups, .serverPermissions, .serverConnections, .serverSignIn, .serverModels, .webSearch, .serverDocuments, .serverCode, .serverInterface, .serverAudio, .serverImages, .serverMachines, .serverRuntimes, .serverRouterModels, .serverPipelines, .serverEvaluations, .serverDatabase]

    /// The server's panes get a heading in the sidebar, so an admin sees which settings are everyone's.
    static func header(of group: [SettingsPane]) -> String? {
        group.contains(where: serverAdmin.contains) ? "Server Administration" : nil
    }

    /// The plain-settings pages a pane is made of; empty for a pane with its own view.
    var configPages: [ConfigPage] {
        switch self {
        case .webSearch: [.webSearch]
        case .serverGeneral: [.serverAccounts, .serverFeatures]
        case .serverSignIn: [.oauth, .ldap, .ldapServer]
        case .serverModels: [.modelDefaults, .connectionsCache]
        case .serverDocuments: [.documents, .embedding]
        case .serverCode: [.codeExecution]
        case .serverInterface: [.toolPermissions, .systemModel]
        case .serverAudio: [.audio]
        case .serverImages: [.images]
        default: []
        }
    }
}

/// A server pane's view.
struct ServerAdminPane: View {
    let pane: SettingsPane

    var body: some View {
        if pane == .serverConnections { ServerConnectionsPane() }
        else if pane == .serverMachines { ServerMachinesPane() }
        else if pane == .serverRuntimes { ServerRuntimesPane() }
        else if pane == .serverRouterModels { ServerRouterModelsPane() }
        else if pane == .serverUsers { ServerUsersPane() }
        else if pane == .serverGroups { ServerGroupsPane() }
        else if pane == .serverPermissions { ServerDefaultPermissionsPane() }
        else if pane == .serverPipelines { ServerPipelinesPane() }
        else if pane == .serverEvaluations { ServerEvaluationsPane() }
        else if pane == .serverDatabase { ServerDatabasePane() }
        else if pane == .serverImages { SettingsPage { ServerConfigBody(page: .images) { ImageConnectionsGroup(store: $0) } } }
        else if pane == .serverInterface {
            SettingsPage {
                ServerConfigBody(page: .toolPermissions)
                ServerConfigBody(page: .systemModel)
                ServerBannersGroup()
                ServerSuggestionsGroup()
            }
        } else {
        SettingsPage {
            ForEach(Array(pane.configPages.enumerated()), id: \.offset) { _, page in ServerConfigBody(page: page) }
        }
        }
    }
}
