import SwiftUI

// One look for every sheet, as Settings has it: a single header row (the title, then Cancel and the
// primary action, or a close button), a divider, and the content on the canvas as flat sections of rows
// split by dividers — no cards inside the sheet. On iPhone the same sheet is a navigation stack with its
// title and actions in the toolbar and the sections in a grouped Form.

/// The sheets' measurements: every part reads these and carries no numbers of its own.
enum SheetMetrics {
    static let inset: CGFloat = 18          // left and right edge, header and content (Settings' value)
    static let headerHeight: CGFloat = 50
    static let rowMinHeight: CGFloat = 44   // every row, whatever control it holds
    static let rowPadding: CGFloat = 10     // above and below a row's content
    static let labelGap: CGFloat = 16       // label to control
    static let sectionGap: CGFloat = 26     // between sections
    static let headingGap: CGFloat = 4      // section heading to its first row
    static let contentTop: CGFloat = 8      // divider to first row
    static let contentBottom: CGFloat = 18
    static let controlHeight: CGFloat = 30  // both header buttons (PrimaryPillStyle's value)
}

/// A sheet's width: three sizes rather than one per sheet.
enum SheetWidth {
    /// One to three rows: Change Password, Edit Memory.
    case small
    /// Forms: Automation, Input Variables, plugin settings.
    case form
    /// Code: Install Plugin, Plugin Source.
    case code
    /// The full-screen viewer, measured from the window.
    case custom(CGFloat)

    var points: CGFloat {
        switch self {
        case .small: 440
        case .form: 520
        case .code: 680
        case .custom(let width): width
        }
    }
}

/// The sheet's primary action: Save, Create, Install…
struct SheetAction {
    var title: String
    var isEnabled = true
    var isBusy = false
    var role: ButtonRole? = nil
    var action: () -> Void
}

struct SheetContainer<Content: View, Accessory: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String?
    var width: SheetWidth
    var height: CGFloat?
    /// iPhone: a short sheet (four rows or fewer) opens at half height.
    var compact: Bool
    var primary: SheetAction?
    /// Cancel (with a primary action) or close; dismisses the sheet when nil.
    var onCancel: (() -> Void)?
    var error: String?
    /// The marker prefix: `<id>.cancel`, `<id>.save`, `<id>.close`.
    var id: String?
    /// Whether the content scrolls (off for a view that scrolls or sizes itself, such as a web view).
    var scrolls: Bool
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: String, subtitle: String? = nil, width: SheetWidth = .form, height: CGFloat? = nil, compact: Bool = false,
         primary: SheetAction? = nil, onCancel: (() -> Void)? = nil, error: String? = nil, id: String? = nil, scrolls: Bool = true,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.width = width
        self.height = height
        self.compact = compact
        self.primary = primary
        self.onCancel = onCancel
        self.error = error
        self.id = id
        self.scrolls = scrolls
        self.accessory = accessory()
        self.content = content()
    }

    private func cancel() { if let onCancel { onCancel() } else { dismiss() } }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            header
            Divider()
            // The error stays under the header, where it doesn't scroll away or push the fields down.
            if let error {
                errorLine(error)
                    .padding(.horizontal, SheetMetrics.inset).padding(.vertical, SheetMetrics.rowPadding)
                Divider()
            }
            if scrolls {
                ScrollView {
                    VStack(alignment: .leading, spacing: SheetMetrics.sectionGap) { content }
                        .padding(.horizontal, SheetMetrics.inset)
                        .padding(.top, SheetMetrics.contentTop).padding(.bottom, SheetMetrics.contentBottom)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: width.points)
        .frame(height: height)
        .fixedSize(horizontal: false, vertical: height == nil && scrolls)
        .background(Palette.canvas)
        .uiTestContainer(id ?? "sheet")
        #else
        NavigationStack {
            Group {
                if scrolls {
                    Form { content }
                        .formStyle(.grouped)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if let error {
                                errorLine(error)
                                    .padding(.horizontal, SheetMetrics.inset).padding(.vertical, SheetMetrics.rowPadding)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Palette.canvas)
                            }
                        }
                } else {
                    content
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let primary {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel).marked(id, "cancel") }
                    ToolbarItem(placement: .confirmationAction) {
                        if primary.isBusy { ProgressView() } else {
                            Button(primary.title, role: primary.role, action: primary.action)
                                .disabled(!primary.isEnabled).marked(id, "save")
                        }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: cancel).marked(id, "close") }
                }
                ToolbarItemGroup(placement: .topBarTrailing) { accessory }
            }
        }
        .presentationDetents(compact ? [.medium, .large] : [.large])
        .uiTestContainer(id ?? "sheet")
        #endif
    }

    private func errorLine(_ error: String) -> some View {
        SheetNote(text: error, kind: .error).uiTestID("\(id ?? "sheet").error")
    }

    #if os(macOS)
    private var header: some View {
        SheetHeader(title: title, subtitle: subtitle, primary: primary, id: id, cancel: cancel) { accessory }
    }
    #endif
}

#if os(macOS)
/// The sheet's one header row: its title (and a quieter subtitle), then any extra controls, then Cancel and the
/// primary action as a dark pill, or a close button when there's nothing to confirm.
struct SheetHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    var primary: SheetAction?
    var id: String?
    let cancel: () -> Void
    @ViewBuilder var accessory: Accessory

    init(title: String, subtitle: String? = nil, primary: SheetAction? = nil, id: String? = nil, cancel: @escaping () -> Void,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.primary = primary
        self.id = id
        self.cancel = cancel
        self.accessory = accessory()
    }

    @Environment(Look.self) private var look

    var body: some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(Look.font(Look.baseUISize + 1, weight: 500)).foregroundStyle(Palette.text)
                    .layoutPriority(1)
                if let subtitle {
                    Text(subtitle).font(look.uiFont).foregroundStyle(Palette.secondaryText)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            accessory
            if let primary {
                if primary.isBusy { ProgressView().controlSize(.small) }
                Button("Cancel", action: cancel)
                    .buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                    .marked(id, "cancel")
                Button(primary.title, role: primary.role, action: primary.action)
                    .buttonStyle(PrimaryPillStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!primary.isEnabled || primary.isBusy)
                    .marked(id, "save")
            } else {
                Button(action: cancel) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close").tip("Close", shortcut: "esc")
                    .marked(id, "close")
            }
        }
        .padding(.horizontal, SheetMetrics.inset).frame(height: SheetMetrics.headerHeight)
    }
}
#endif

/// A section of a sheet: rows split by dividers, under an optional quiet heading (the sidebar's section style,
/// so a sheet has one title). On iPhone, a Form section.
struct SheetSection<Content: View>: View {
    @Environment(Look.self) private var look
    let title: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).font(look.sectionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.bottom, SheetMetrics.headingGap)
            }
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    row
                }
            }
        }
        #else
        if let title { Section(title) { content } } else { Section { content } }
        #endif
    }
}

/// One row of a sheet: its label (and a detail under it) on the left, a native control on the right, and
/// optionally something on its own line under the label, such as a setting's value. Every row is at least
/// 44 points, its control centered on the label.
struct SheetField<Control: View, Below: View>: View {
    @Environment(Look.self) private var look
    let label: String
    var detail: String?
    @ViewBuilder var control: Control
    @ViewBuilder var below: Below

    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control, @ViewBuilder below: () -> Below) {
        self.label = label
        self.detail = detail
        self.control = control()
        self.below = below()
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: SheetMetrics.labelGap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(look.uiFont).foregroundStyle(Palette.text)
                    if let detail {
                        Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                control
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .labelsHidden()
            }
            below
        }
        .padding(.vertical, SheetMetrics.rowPadding)
        .frame(minHeight: SheetMetrics.rowMinHeight)
        #else
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                control.multilineTextAlignment(.trailing).labelsHidden()
            } label: {
                Text(label)
                if let detail { Text(detail) }
            }
            below
        }
        #endif
    }
}

extension SheetField where Below == EmptyView {
    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(label, detail: detail, control: control, below: { EmptyView() })
    }
}

/// A number with a stepper on a row, written once: `format` says the number in words ("day", "3 days").
struct SheetStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    let format: (Int) -> String

    init(_ label: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, format: @escaping (Int) -> String) {
        self.label = label
        _value = value
        self.range = range
        self.step = step
        self.format = format
    }

    var body: some View {
        SheetField(label) {
            HStack(spacing: 8) {
                Text(format(value)).monospacedDigit()
                Stepper(label, value: $value, in: range, step: step)
            }
        }
    }
}

/// A row for long text: a small gray label, then the text flat on the sheet, growing with what's written.
struct SheetTextArea: View {
    @Environment(Look.self) private var look
    let label: String
    @Binding var text: String
    var placeholder = ""
    var lines: ClosedRange<Int> = 3...10
    var monospaced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            #if os(macOS)
            Text(label).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            #endif
            TextField(label, text: $text, prompt: Text(placeholder), axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(lines)
                .font(monospaced ? look.codeFont : look.uiFont)
                .foregroundStyle(Palette.text)
        }
        .padding(.vertical, SheetMetrics.rowPadding)
    }
}

/// Source code shown flat on a sheet: the app's code font, selectable, scrolling sideways for long lines.
struct SheetCode: View {
    @Environment(Look.self) private var look
    let text: String
    var body: some View {
        ScrollView(.horizontal) {
            Text(text)
                .font(look.codeFont)
                .foregroundStyle(Palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.vertical, SheetMetrics.rowPadding)
        }
    }
}

/// One line that isn't a field: an explanation, a warning, an error, an empty state. Only a warning's or an
/// error's symbol is colored; the text stays the sheet's.
struct SheetNote: View {
    enum Kind { case info, warning, error }

    @Environment(Look.self) private var look
    let text: String
    var kind: Kind = .info

    private var symbol: (name: String, tint: Color)? {
        switch kind {
        case .info: nil
        case .warning: ("exclamationmark.triangle", .orange)
        case .error: ("xmark.octagon", .red)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol { Image(systemName: symbol.name).foregroundStyle(symbol.tint) }
            Text(text).font(look.uiFont).foregroundStyle(kind == .info ? Palette.secondaryText : Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    @ViewBuilder fileprivate func marked(_ prefix: String?, _ name: String) -> some View {
        if let prefix { uiTestID("\(prefix).\(name)") } else { self }
    }
}
