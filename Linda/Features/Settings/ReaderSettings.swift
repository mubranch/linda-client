//
//  ReaderSettings.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI

/// Settings › Reader: the same theme, font and zoom as the reader's Aa popover, with the theme
/// for light mode and the one for dark mode side by side.
struct ReaderSettings: View {
    @Environment(Look.self) private var look
    @AppStorage("reader.theme.light") private var lightTheme = ReaderTheme.white
    @AppStorage("reader.theme.dark") private var darkTheme = ReaderTheme.gray
    @AppStorage("reader.font") private var font = ReaderFont.sanFrancisco
    @AppStorage(ReaderZoom.key) private var zoom = 1.0

    var body: some View {
        SettingsPage {
            SettingsGroup("Preview") {
                HStack(spacing: 12) {
                    preview(lightTheme)
                    preview(darkTheme)
                }
                .padding(.vertical, 14)
            }
            SettingsGroup("Theme") {
                SettingRow("Light mode", detail: "The page when the app is light.") {
                    ThemeSwatches(selection: $lightTheme)
                }
                SettingRow("Dark mode", detail: "The page when the app is dark.") {
                    ThemeSwatches(selection: $darkTheme)
                }
            }
            SettingsGroup("Text") {
                SettingRow("Font", detail: "Safari Reader's typefaces.") {
                    Picker("Font", selection: $font) {
                        ForEach(ReaderFont.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Zoom", detail: "Text size; ⌘+ and ⌘− in the reader too.") {
                    ZoomControl(zoom: $zoom)
                }
            }
        }
    }

    /// A small page in the theme, set in the chosen font.
    private func preview(_ theme: ReaderTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why reader views work")
                .font(font.font(17, weight: 700))
            Text("A narrow column, generous spacing and no distractions make long answers easier to read.")
                .font(font.font((13 * zoom).rounded()))
                .lineSpacing(3)
        }
        .foregroundStyle(theme.isDark ? Color.white.opacity(0.88) : Color.black.opacity(0.85))
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(theme.page, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline))
    }
}
