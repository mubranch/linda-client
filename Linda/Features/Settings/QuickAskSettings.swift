#if os(macOS)
import SwiftUI

/// Settings › Quick Ask: the model the floating bar asks and the folder its chats go in, so the bar itself
/// has nothing to pick.
struct QuickAskSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(QuickAsk.modelKey) private var model = ""
    @AppStorage(QuickAsk.folderKey) private var folder = ""

    var body: some View {
        SettingsPage {
            SettingsGroup("Quick Ask") {
                SettingRow("Model", detail: "Asked by \(QuickAsk.shortcut). The default uses Settings › General's model for new chats.") {
                    Picker("Model", selection: $model) {
                        Text("Default (\(app.models.first { $0.id == app.selectedModelId }?.name ?? "model for new chats"))").tag("")
                        // A pick the server no longer lists stays visible rather than showing a blank picker.
                        if !model.isEmpty, !app.models.contains(where: { $0.id == model }) {
                            Text("\(model) (not available)").tag(model)
                        }
                        ForEach(app.models) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow("Folder", detail: "Where its chats go. None puts each question in a new chat outside any folder.") {
                    Picker("Folder", selection: $folder) {
                        Text("None").tag("")
                        if !folder.isEmpty, !app.folders.contains(where: { $0.id == folder }) {
                            Text("Deleted folder").tag(folder)
                        }
                        ForEach(app.folders) { Text(path(of: $0)).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    /// "Work › Reports" for a subfolder.
    private func path(of folder: ChatFolder) -> String {
        var names = [folder.name]
        var parent = folder.parentId
        var seen: Set<String> = [folder.id]
        while let id = parent, seen.insert(id).inserted, let up = app.folders.first(where: { $0.id == id }) {
            names.insert(up.name, at: 0)
            parent = up.parentId
        }
        return names.joined(separator: " › ")
    }
}
#endif
