import SwiftUI

// A grid of themes to pick one from, in Settings › Slides (and Docs): each a card with a small preview drawn
// in the theme over its name, the picked one ringed in the accent color with a checkmark. Cards are Library's
// soft gray cards at a smaller size. The grid wraps to the width on the Mac and has fixed columns on iPhone.

/// What a theme's preview is shaped like.
enum ThemePreviewShape {
    /// A 16:9 slide.
    case slide
    /// A whole portrait page (8.5 × 11), in narrower cards.
    case page
    /// The top of a portrait page in a 4:3 window, in cards as wide as a slide's: the preview is laid out as
    /// a whole page at the card's width and cut off below.
    case pageTop

    /// Width over height of the window the preview shows through.
    var aspect: CGFloat {
        switch self {
        case .slide: 16 / 9
        case .page: 8.5 / 11
        case .pageTop: 4 / 3
        }
    }

    /// Width over height the preview itself is laid out at.
    var contentAspect: CGFloat { self == .slide ? 16 / 9 : 8.5 / 11 }

    /// The narrowest a card gets on the Mac before the grid drops a column.
    var minimumCardWidth: CGFloat { self == .page ? 112 : 140 }
    var maximumCardWidth: CGFloat { self == .page ? 170 : 220 }
    /// Columns on iPhone.
    var compactColumns: Int { self == .page ? 3 : 2 }
}

/// One theme in the grid: what picks it, its name, and a preview drawn to fill the width it's given at the
/// shape's `contentAspect`.
struct ThemeGridItem: Identifiable {
    let id: String
    let name: String
    let preview: AnyView

    init(id: String, name: String, @ViewBuilder preview: () -> some View) {
        self.id = id
        self.name = name
        self.preview = AnyView(preview())
    }
}

struct ThemeGrid: View {
    let items: [ThemeGridItem]
    /// The picked theme's id.
    let selection: String
    var shape: ThemePreviewShape = .slide
    /// What VoiceOver calls the picked one after its name ("Midnight, default theme").
    var selectedLabel = "default theme"
    /// Cards get the test id `<prefix>.<id>`.
    var testIDPrefix: String?
    let select: (String) -> Void

    static let spacing: CGFloat = 10

    @FocusState private var focus: String?
    @State private var width: CGFloat = 0

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Self.spacing) {
            ForEach(items) { item in
                Button { select(item.id) } label: {
                    ThemeCard(item: item, shape: shape, selected: item.id == selection, focused: focus == item.id)
                }
                .buttonStyle(ThemeCardButtonStyle(selected: item.id == selection))
                .focused($focus, equals: item.id)
                .focusEffectDisabled()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.id == selection ? "\(item.name), \(selectedLabel)" : item.name)
                .accessibilityAddTraits(item.id == selection ? [.isButton, .isSelected] : .isButton)
                .optionalTestID(testIDPrefix.map { "\($0).\(item.id)" })
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            moveFocus(press.key) ? .handled : .ignored
        }
        .animation(.easeOut(duration: 0.12), value: selection)
    }

    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: shape.minimumCardWidth, maximum: shape.maximumCardWidth), spacing: Self.spacing, alignment: .top)]
        #else
        Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: shape.compactColumns)
        #endif
    }

    /// How many cards are in a row at the grid's width, as the adaptive columns lay them out.
    static func columnCount(width: CGFloat, shape: ThemePreviewShape) -> Int {
        #if os(macOS)
        max(1, Int((width + spacing) / (shape.minimumCardWidth + spacing)))
        #else
        shape.compactColumns
        #endif
    }

    /// The arrow keys move the keyboard focus from card to card.
    private func moveFocus(_ key: KeyEquivalent) -> Bool {
        guard let focus, let index = items.firstIndex(where: { $0.id == focus }) else { return false }
        let perRow = Self.columnCount(width: width, shape: shape)
        let target: Int
        switch key {
        case .leftArrow: target = index - 1
        case .rightArrow: target = index + 1
        case .upArrow: target = index - perRow
        default: target = index + perRow
        }
        guard items.indices.contains(target) else { return false }
        self.focus = items[target].id
        return true
    }
}

/// A theme's card: its preview in a hairline frame over its name, with a checkmark when it's the picked one.
private struct ThemeCard: View {
    @Environment(Look.self) private var look
    let item: ThemeGridItem
    let shape: ThemePreviewShape
    let selected: Bool
    let focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(shape.aspect, contentMode: .fit)
                .overlay {
                    // The preview at the card's width and its own height, from the top: a page's top shows
                    // through a shorter window.
                    GeometryReader { geo in
                        item.preview
                            .frame(width: geo.size.width, height: geo.size.width / shape.contentAspect)
                            .allowsHitTesting(false)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline))
                .padding([.horizontal, .top], 6)
            HStack(spacing: 4) {
                Text(item.name)
                    .font(look.labelFont)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .opacity(selected ? 1 : 0)
                    .scaleEffect(selected ? 1 : 0.6)
            }
            .padding(.leading, 10).padding(.trailing, 8).padding(.top, 7).padding(.bottom, 8)
        }
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 3)
                    .padding(-3)
            }
        }
    }
}

/// Library's card (a soft gray fill that darkens under the pointer), with an accent ring on the picked one.
private struct ThemeCardButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { CardBody(configuration: configuration, selected: selected) }

    private struct CardBody: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hovering = false

        var body: some View {
            let card = RoundedRectangle(cornerRadius: 12, style: .continuous)
            configuration.label
                .background(hovering || configuration.isPressed ? PageMetrics.cardHover : PageMetrics.cardFill, in: card)
                .overlay(card.strokeBorder(Color.accentColor, lineWidth: 2).opacity(selected ? 1 : 0))
                .contentShape(card)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

private extension View {
    @ViewBuilder func optionalTestID(_ id: String?) -> some View {
        if let id { uiTestID(id) } else { self }
    }
}
