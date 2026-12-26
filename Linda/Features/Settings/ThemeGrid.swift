import SwiftUI

// A grid of choices to pick one from, as System Settings shows Light, Dark and Auto: each a small rounded preview
// with its name centered under it in gray. The picked one has a ring in the accent color around its preview, a
// little away from it, and its name in bold. There is no card behind a choice, no checkmark and nothing drawn
// under the pointer. Settings › Appearance uses it for light or dark and for the app's icon. The grid wraps to the width on the Mac and has fixed columns on iPhone.

/// What a choice's preview is shaped like.
enum ThemePreviewShape {
    /// A small desktop, for light, dark and auto: a few choices in one centered row.
    case desktop
    /// An app icon: a square with an icon's rounded corners.
    case icon

    /// Width over height of the window the preview shows through.
    var aspect: CGFloat {
        switch self {
        case .desktop: 68 / 44
        case .icon: 1
        }
    }

    /// Width over height the preview itself is laid out at.
    var contentAspect: CGFloat {
        switch self {
        case .desktop: 68 / 44
        case .icon: 1
        }
    }

    /// The narrowest a choice gets on the Mac before the grid drops a column.
    var minimumCardWidth: CGFloat {
        switch self {
        case .desktop: ThemeGrid.desktopWidth
        case .icon: 88
        }
    }
    var maximumCardWidth: CGFloat {
        switch self {
        case .desktop: ThemeGrid.desktopWidth
        case .icon: 96
        }
    }
    /// Columns on iPhone.
    var compactColumns: Int { 3 }
    /// Columns on the Mac when the count doesn't follow the width: app icons sit three to a row at their full
    /// size, so six make two even rows where the width would take five and leave one over.
    var fixedMacColumns: Int? { self == .icon ? 3 : nil }

    /// The preview's corner radius at a width: an icon's corners grow with it, as the system rounds app icons;
    /// every other preview has the same small one.
    func cornerRadius(width: CGFloat) -> CGFloat {
        self == .icon ? width * 0.225 : ThemeCard.previewRadius
    }
}

/// One theme in the grid: what picks it, its name, and a preview drawn to fill the width it's given at the
/// shape's `contentAspect`.
struct ThemeGridItem: Identifiable {
    let id: String
    let name: String
    /// What it shows, said by VoiceOver after its name.
    let hint: String?
    let preview: AnyView

    init(id: String, name: String, hint: String? = nil, @ViewBuilder preview: () -> some View) {
        self.id = id
        self.name = name
        self.hint = hint
        self.preview = AnyView(preview())
    }
}

struct ThemeGrid: View {
    let items: [ThemeGridItem]
    /// The picked theme's id.
    let selection: String
    let shape: ThemePreviewShape
    /// What VoiceOver calls the picked one after its name ("Dark, selected").
    var selectedLabel = "selected"
    /// Cards get the test id `<prefix>.<id>`.
    var testIDPrefix: String?
    let select: (String) -> Void

    /// Between choices in a row.
    static let spacing: CGFloat = 14
    /// Between rows.
    static let rowSpacing: CGFloat = 16
    /// How wide a small desktop is, as System Settings draws them.
    static let desktopWidth: CGFloat = 68 + 2 * ThemeCard.ringInset

    @FocusState private var focus: String?
    @State private var width: CGFloat = 0

    var body: some View {
        LazyVGrid(columns: columns, alignment: centered ? .center : .leading, spacing: Self.rowSpacing) {
            ForEach(items) { item in
                Button { select(item.id) } label: {
                    ThemeCard(item: item, shape: shape, selected: item.id == selection, focused: focus == item.id)
                }
                .buttonStyle(.plain)
                .focused($focus, equals: item.id)
                .focusEffectDisabled()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.id == selection ? "\(item.name), \(selectedLabel)" : item.name)
                .accessibilityAddTraits(item.id == selection ? [.isButton, .isSelected] : .isButton)
                .accessibilityHint(item.hint ?? "")
                .optionalTestID(testIDPrefix.map { "\($0).\(item.id)" })
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            moveFocus(press.key) ? .handled : .ignored
        }
        .animation(.easeOut(duration: 0.12), value: selection)
    }

    /// A row of a set count sits in the middle of the pane: light, dark and auto, and the Mac's three app icons
    /// to a row under them.
    private var centered: Bool {
        #if os(macOS)
        shape == .desktop || shape.fixedMacColumns != nil
        #else
        shape == .desktop
        #endif
    }

    private var columns: [GridItem] {
        if shape == .desktop {
            return Array(repeating: GridItem(.fixed(Self.desktopWidth), spacing: 22, alignment: .top), count: items.count)
        }
        #if os(macOS)
        if let count = shape.fixedMacColumns {
            return Array(repeating: GridItem(.fixed(shape.maximumCardWidth), spacing: Self.spacing, alignment: .top), count: count)
        }
        return [GridItem(.adaptive(minimum: shape.minimumCardWidth, maximum: shape.maximumCardWidth), spacing: Self.spacing, alignment: .top)]
        #else
        return Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: shape.compactColumns)
        #endif
    }

    /// How many cards are in a row at the grid's width, as the adaptive columns lay them out.
    static func columnCount(width: CGFloat, shape: ThemePreviewShape) -> Int {
        #if os(macOS)
        shape.fixedMacColumns ?? max(1, Int((width + spacing) / (shape.minimumCardWidth + spacing)))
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

/// One choice: its preview in a hairline frame, a ring around that when it's the picked one, and its name
/// centered under it.
struct ThemeCard: View {
    @Environment(Look.self) private var look
    let item: ThemeGridItem
    let shape: ThemePreviewShape
    let selected: Bool
    let focused: Bool

    /// From the preview's edge to the outside of the ring: a gap, then the ring.
    static let ringInset: CGFloat = 5
    static let ringWidth: CGFloat = 3
    static let previewRadius: CGFloat = 6

    var body: some View {
        VStack(spacing: 5) {
            let preview = ThemeCardOutline(shape: shape)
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
                .clipShape(preview)
                .overlay(preview.strokeBorder(Palette.text.opacity(0.15), lineWidth: 0.5))
                .padding(Self.ringInset)
                .overlay {
                    // The picked one's ring; the keyboard's place is a fainter one.
                    ThemeCardOutline(shape: shape, ring: Self.ringInset)
                        .strokeBorder(look.accent.opacity(selected ? 1 : 0.45), lineWidth: Self.ringWidth)
                        .opacity(selected || focused ? 1 : 0)
                }
            Text(item.name)
                .font(selected ? Look.font(look.asideSize, weight: 700, family: look.uiFamily) : look.labelFont)
                .foregroundStyle(selected ? Palette.text : Palette.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }
}

/// A preview's rounded outline, or with `ring` the picked one's ring that far outside it, on the same center.
struct ThemeCardOutline: InsettableShape {
    let shape: ThemePreviewShape
    /// How far outside the preview's edge the rectangle it is drawn in lies.
    var ring: CGFloat = 0
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let radius = shape.cornerRadius(width: rect.width - 2 * ring) + ring - inset
        return RoundedRectangle(cornerRadius: max(0, radius), style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset))
    }

    func inset(by amount: CGFloat) -> ThemeCardOutline {
        ThemeCardOutline(shape: shape, ring: ring, inset: inset + amount)
    }
}

private extension View {
    @ViewBuilder func optionalTestID(_ id: String?) -> some View {
        if let id { uiTestID(id) } else { self }
    }
}
