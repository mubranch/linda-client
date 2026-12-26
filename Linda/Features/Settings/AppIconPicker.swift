import SwiftUI

/// Settings › Appearance › App Icon: the icons to pick from as small pictures with their names under them, in
/// the grid every choice of a look in Settings uses (ThemeGrid). Picking one shows it at once: on the Home Screen
/// of an iPhone or iPad, and in the Mac's Dock while Linda runs.
struct AppIconPicker: View {
    @Environment(Look.self) private var look
    @AppStorage(AppIcons.key) private var saved = AppIconChoice.original.id
    /// Why the last pick couldn't be shown.
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ThemeGrid(items: AppIconChoice.all.map { icon in
                          ThemeGridItem(id: icon.id, name: icon.name, hint: icon.detail) {
                              Image(icon.artAsset).resizable().interpolation(.high)
                          }
                      },
                      selection: AppIconChoice.choice(saved).id, shape: .icon, selectedLabel: "selected", testIDPrefix: "appearance.icon") { id in
                Task { problem = await AppIcons.select(AppIconChoice.choice(id)) }
            }
            #if os(macOS)
            Text("The Dock shows this icon while Linda is open.")
                .font(look.settingsFont).foregroundStyle(Palette.secondaryText)
            #endif
            if let problem {
                Text(problem).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}
