//
//  ReaderOptions.swift
//  Linda
//
//  Created by Mustafa on 12/15/26.
//

import SwiftUI

/// Reader's page colors, as in Safari: two light pages and two dark ones.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case white, sepia, gray, black
    var id: String { rawValue }

    var title: String { rawValue.capitalized }
    var isDark: Bool { self == .gray || self == .black }
    var colorScheme: ColorScheme { isDark ? .dark : .light }

    var page: Color {
        switch self {
        case .white: Color(white: 1)
        case .sepia: Color(red: 0.973, green: 0.945, blue: 0.890)
        case .gray: Color(white: 0.29)
        case .black: Color(white: 0.07)
        }
    }

    var backdrop: Color {
        switch self {
        case .white: Color(white: 0.91)
        case .sepia: Color(red: 0.90, green: 0.86, blue: 0.79)
        case .gray: Color(white: 0.18)
        case .black: Color(white: 0)
        }
    }

    /// The theme used in light or dark mode. Reader remembers one for each, so it follows the system.
}

/// Reader's typefaces: Safari Reader's list. San Francisco and New York are the system faces.
enum ReaderFont: String, CaseIterable, Identifiable {
    case sanFrancisco, newYork, athelas, charter, georgia, iowan, palatino, seravek, timesNewRoman
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sanFrancisco: "San Francisco"
        case .newYork: "New York"
        case .athelas: "Athelas"
        case .charter: "Charter"
        case .georgia: "Georgia"
        case .iowan: "Iowan"
        case .palatino: "Palatino"
        case .seravek: "Seravek"
        case .timesNewRoman: "Times New Roman"
        }
    }

    var design: Font.Design { self == .newYork ? .serif : .default }

    /// The installed family, for faces other than the system's.
    var family: String? {
        switch self {
        case .sanFrancisco, .newYork: nil
        case .iowan: "Iowan Old Style"
        default: title
        }
    }

    /// The style the app's Markdown takes for this face.
    var lookStyle: Look.FontStyle { self == .newYork ? .serif : .sans }

    func font(_ size: CGFloat, weight: CGFloat = Look.textWeight) -> Font {
        Look.font(size, weight: weight, design: design, family: family)
    }
}

/// Reader's text size, as a percentage of Safari's 19 pt body.
enum ReaderZoom {
    static let key = "reader.zoom"
    static let steps: [Double] = [0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2]
    static let baseSize: CGFloat = 19

    static func step(_ zoom: Double, by offset: Int) -> Double {
        let index = steps.firstIndex { $0 >= zoom - 0.001 } ?? 2
        return steps[min(max(index + offset, 0), steps.count - 1)]
    }
}

/// The theme swatches, font list and zoom: in the reader's Aa popover and in Settings.
struct ReaderOptionsView: View {
    @Environment(Look.self) private var look
    /// The app's light or dark mode, whose theme the swatches set (the reader's own page may differ).
    let scheme: ColorScheme
    @AppStorage("reader.theme.light") private var lightTheme = ReaderTheme.white
    @AppStorage("reader.theme.dark") private var darkTheme = ReaderTheme.gray
    @AppStorage("reader.font") private var font = ReaderFont.sanFrancisco
    @AppStorage(ReaderZoom.key) private var zoom = 1.0

    /// What the reader is set to in the current mode.
    private var theme: Binding<ReaderTheme> {
        scheme == .dark ? $darkTheme : $lightTheme
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Theme")
            ThemeSwatches(selection: theme)
                .padding(.bottom, 14)
            Divider().padding(.bottom, 10)
            heading("Font")
            ForEach(ReaderFont.allCases) { face in
                Button { font = face } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .opacity(font == face ? 1 : 0)
                            .frame(width: 14)
                        Text(face.title).font(face.font(16))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 8).frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowHoverButtonStyle())
                .accessibilityAddTraits(font == face ? .isSelected : [])
            }
            Divider().padding(.vertical, 10)
            HStack {
                Label("Zoom", systemImage: "plus.magnifyingglass")
                    .font(look.uiFont).foregroundStyle(Palette.text)
                Spacer()
                ZoomControl(zoom: $zoom)
            }
            .padding(.horizontal, 8)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, 8).padding(.bottom, 8)
    }
}

/// Four page-colored circles; the chosen one has a check.
struct ThemeSwatches: View {
    @Binding var selection: ReaderTheme

    var body: some View {
        HStack(spacing: 14) {
            ForEach(ReaderTheme.allCases) { theme in
                Button { selection = theme } label: {
                    SwatchCircle(theme: theme, selected: selection == theme)
                }
                .buttonStyle(.plain)
                .help(theme.title)
                .accessibilityLabel(theme.title)
                .accessibilityAddTraits(selection == theme ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
    }
}

private struct SwatchCircle: View {
    let theme: ReaderTheme
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        Circle()
            .fill(theme.page)
            .frame(width: 40, height: 40)
            .overlay(Circle().strokeBorder(Palette.primary.opacity(hovering ? 0.45 : 0.18), lineWidth: hovering ? 2 : 1))
            .overlay {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.isDark ? Color.white : Color.black)
                }
            }
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// "100%" with smaller and bigger buttons.
struct ZoomControl: View {
    @Environment(Look.self) private var look
    @Binding var zoom: Double

    var body: some View {
        HStack(spacing: 2) {
            Button { zoom = ReaderZoom.step(zoom, by: -1) } label: { Image(systemName: "minus") }
                .disabled(zoom <= ReaderZoom.steps.first!)
                .help("Smaller")
            Text(zoom, format: .percent.precision(.fractionLength(0)))
                .font(look.uiFont).monospacedDigit()
                .frame(minWidth: 48)
            Button { zoom = ReaderZoom.step(zoom, by: 1) } label: { Image(systemName: "plus") }
                .disabled(zoom >= ReaderZoom.steps.last!)
                .help("Bigger")
        }
        .buttonStyle(IconButtonStyle())
        .foregroundStyle(Palette.text)
    }
}
