import SwiftUI
import UniformTypeIdentifiers

/// The requests and wording of Admin › Evaluations, apart from the view. Open WebUI 0.14.1 has no
/// evaluation settings to save (no arena models, no config endpoint): what is left for an admin is
/// everyone's feedback as a whole.
nonisolated enum ServerEvaluations {
    static let idsPath = "/api/v1/evaluations/feedbacks/all/ids"
    static let exportPath = "/api/v1/evaluations/feedbacks/all/export"
    static let deletePath = "/api/v1/evaluations/feedbacks/all"

    /// How many ratings the server holds: `GET feedbacks/all/ids` answers one entry for each.
    static func count(_ answer: JSONValue) -> Int? { answer.array?.count }

    static func countText(_ count: Int?) -> String {
        switch count {
        case nil: "Ratings people gave to replies."
        case 0?: "Nobody has rated a reply yet."
        case 1?: "1 rating from the people on this server."
        case let n?: "\(n) ratings from the people on this server."
        }
    }

    /// `DELETE feedbacks/all` answers true when it deleted them.
    static func deleted(_ answer: JSONValue) -> Bool { answer.bool ?? false }

    static let deleteQuestion = "Delete all feedback?"

    static func deleteConsequence(count: Int?) -> String {
        let what = switch count {
        case nil, 0?: "Every rating and comment"
        case 1?: "The 1 rating"
        case let n?: "All \(n) ratings and their comments"
        }
        return "\(what) that people gave to replies will be deleted from the server, for all users. The leaderboard starts empty again. This can't be undone."
    }
}

/// Admin › Evaluations: export or delete everyone's feedback. The leaderboard is a report and isn't here.
struct ServerEvaluationsPane: View {
    @Environment(AppModel.self) private var app

    @State private var count: Int?
    @State private var error: String?
    @State private var done: String?
    @State private var exportingNow = false
    @State private var deleting = false
    @State private var exportFile: ServerExportFile?
    @State private var exporting = false
    @State private var confirmDelete = false

    private var busy: Bool { exportingNow || deleting }

    var body: some View {
        SettingsPage {
            ServerPaneMessages(error: $error, done: done)
            SettingsGroup("Feedback") {
                SettingRow("Export feedback", detail: ServerEvaluations.countText(count) + " Save them all as a JSON file.") {
                    ServerActionButton(title: "Export…", busy: exportingNow, disabled: busy || count == 0) { Task { await export() } }
                }
                SettingRow("Delete all feedback", detail: "Permanently delete every rating on the server.") {
                    ServerActionButton(title: "Delete All…", role: .destructive, busy: deleting, disabled: busy || count == 0) { confirmDelete = true }
                }
            }
        }
        .task { await load() }
        .fileExporter(isPresented: $exporting, document: exportFile, contentTypes: [.json],
                      defaultFilename: exportFile?.name ?? "feedback-export") { result in
            switch result {
            case .success: done = "Saved \(exportFile?.name ?? "the file")."
            case .failure(let failure): error = "Couldn't save the file: \(failure.localizedDescription)"
            }
            exportFile = nil
        } onCancellation: {
            exportFile = nil
        }
        .confirmationDialog(ServerEvaluations.deleteQuestion, isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete All Feedback", role: .destructive) { Task { await deleteAll() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ServerEvaluations.deleteConsequence(count: count))
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        do {
            let answer: JSONValue = try await api.get(ServerEvaluations.idsPath)
            count = ServerEvaluations.count(answer)
        } catch {
            self.error = ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func export() async {
        guard !busy, let api = app.api else { return }
        exportingNow = true
        error = nil
        done = nil
        defer { exportingNow = false }
        do {
            let data = try await api.adminSend(try api.adminRequest("GET", ServerEvaluations.exportPath, timeout: 600))
            exportFile = ServerExportFile(data: data, name: ServerDatabase.fileName("feedback-export", at: .now))
            exporting = true
        } catch {
            self.error = "Couldn't export the feedback. " + ServerConfigStore.message(for: error, saving: false)
        }
    }

    private func deleteAll() async {
        guard !busy, let api = app.api else { return }
        deleting = true
        error = nil
        done = nil
        defer { deleting = false }
        do {
            let answer = try await api.adminJSON(try api.adminRequest("DELETE", ServerEvaluations.deletePath, timeout: 120))
            if ServerEvaluations.deleted(answer) {
                done = "All feedback was deleted."
                count = 0
            } else {
                self.error = "The server didn't delete the feedback."
                await load()
            }
        } catch {
            self.error = "Couldn't delete the feedback. " + ServerConfigStore.message(for: error, saving: false)
        }
    }
}
