import SwiftUI

// Panel menus: a rounded card with a soft shadow, rows with icons, small gray section
// labels, thin dividers, and switches or checkmarks on the right. On the Mac the card lives in its
// own borderless window, so it is never clipped by the sidebar, toolbar or composer.

// MARK: - Environment

private struct InPanelKey: EnvironmentKey { static let defaultValue = false }
private struct ClosePanelKey: EnvironmentKey { static let defaultValue: () -> Void = {} }

extension EnvironmentValues {
    /// True inside a panel menu, so shared menu content can pick panel rows over system menu items.
    var inPanel: Bool {
        get { self[InPanelKey.self] }
        set { self[InPanelKey.self] = newValue }
    }
    /// Closes the panel the view is in.
    var closePanel: () -> Void {
        get { self[ClosePanelKey.self] }
        set { self[ClosePanelKey.self] = newValue }
    }
}

// MARK: - Presenting

enum PanelEdge { case above, below }

extension View {
    /// Shows `panel` as a floating card next to this view while `isPresented` is true.
    func floatingPanel<P: View>(isPresented: Binding<Bool>, edge: PanelEdge = .below, width: CGFloat? = nil,
                                @ViewBuilder _ panel: @escaping () -> P) -> some View {
        modifier(FloatingPanelModifier(isPresented: isPresented, edge: edge, width: width, panel: panel))
    }
}

struct FloatingPanelModifier<Panel: View>: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Binding var isPresented: Bool
    var edge: PanelEdge
    var width: CGFloat?
    @ViewBuilder var panel: () -> Panel

    func body(content: Content) -> some View {
        #if os(macOS)
        content.background {
            PanelAnchor(isPresented: $isPresented, edge: edge, root: AnyView(root))
        }
        #else
        content.popover(isPresented: $isPresented) {
            ScrollView { panelBody.padding(6) }
                .frame(minWidth: width ?? 260)
                .presentationCompactAdaptation(.popover)
        }
        #endif
    }

    private var panelBody: some View {
        VStack(alignment: .leading, spacing: 0) { panel() }
            .buttonStyle(PanelRowButtonStyle())
            .toggleStyle(PanelToggleStyle())
            .labelStyle(PanelRowLabelStyle())
            .environment(\.inPanel, true)
            .environment(\.closePanel, { isPresented = false })
            .environment(app)
            .environment(look)
            .font(look.uiFont)
            .foregroundStyle(Palette.text)
    }

    #if os(macOS)
    private var root: some View {
        PanelChrome(width: width) { panelBody }
            .padding(PanelController.margin)
    }
    #endif
}

/// The card: white (or dark) rounded rectangle, hairline edge, soft shadow.
struct PanelChrome<Content: View>: View {
    var width: CGFloat?
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView { content().padding(6) }
            .scrollBounceBehavior(.basedOnSize)
            .frame(minWidth: width ?? 220, maxWidth: width ?? 340)
            .frame(maxHeight: 480)
            .fixedSize(horizontal: width == nil, vertical: true)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }
}

#if os(macOS)
import AppKit

/// Invisible view behind the trigger: knows where it is on screen and owns the panel window.
private struct PanelAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let edge: PanelEdge
    let root: AnyView

    func makeCoordinator() -> PanelController { PanelController() }
    func makeNSView(context: Context) -> NSView { PassThroughView() }

    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator
        controller.onClose = { isPresented = false }
        if isPresented {
            controller.show(root, from: view, edge: edge)
        } else {
            controller.close()
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: PanelController) { coordinator.close() }
}

/// Takes no clicks, so the trigger button above it still gets them.
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PanelController {
    static let margin: CGFloat = 22   // room around the card for its shadow

    var onClose: () -> Void = {}
    private var panel: NSPanel?
    private var hosting: ResizingHostingView?
    private weak var anchor: NSView?
    private var edge: PanelEdge = .below
    private var monitor: Any?
    private var resignObserver: Any?
    /// Set by `show`, cleared by `close`: a retry scheduled before a close must not open the panel.
    private var wantsShown = false

    func show(_ root: AnyView, from anchor: NSView, edge: PanelEdge) {
        wantsShown = true
        self.anchor = anchor
        self.edge = edge
        if let hosting {
            hosting.rootView = root
            position()
            return
        }
        guard let window = anchor.window else {
            // Not on screen yet (opened during launch): try again once it is.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak anchor] in
                if let self, let anchor, self.wantsShown, self.panel == nil { self.show(root, from: anchor, edge: edge) }
            }
            return
        }
        let hosting = ResizingHostingView(rootView: root)
        hosting.onResize = { [weak self] in self?.position() }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.appearance = window.effectiveAppearance
        panel.contentView = hosting
        self.hosting = hosting
        self.panel = panel
        position()
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        startMonitoring(window)
    }

    func close() {
        wantsShown = false
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        self.panel = nil
        hosting = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil
        resignObserver = nil
    }

    private func position() {
        guard let panel, let hosting, let anchor, let window = anchor.window else { return }
        let size = hosting.fittingSize
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let m = Self.margin
        var origin = CGPoint(x: rect.minX - m, y: 0)
        switch edge {
        case .below: origin.y = rect.minY - 6 - size.height + m
        case .above: origin.y = rect.maxY + 6 - m
        }
        if let screen = window.screen?.visibleFrame {
            // Keep it on screen: flip to the other side, then slide left if needed.
            if origin.y + m < screen.minY { origin.y = rect.maxY + 6 - m }
            if origin.y + size.height - m > screen.maxY { origin.y = rect.minY - 6 - size.height + m }
            if origin.x + size.width - m > screen.maxX { origin.x = rect.maxX - size.width + m }
            origin.x = max(origin.x, screen.minX - m)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    private func startMonitoring(_ window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.dismiss(); return nil }   // Esc
                return event
            }
            if event.window === panel { return event }
            // A click on the trigger closes the panel without reopening it.
            if let anchor = self.anchor, event.window === anchor.window,
               anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                self.dismiss()
                return nil
            }
            self.dismiss()
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func dismiss() {
        close()
        onClose()
    }
}

/// A hosting view that tells its panel when its content changes size (a submenu opening).
final class ResizingHostingView: NSHostingView<AnyView> {
    var onResize: () -> Void = {}
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in self?.onResize() }
    }
}
#endif

// MARK: - Menu

/// A button that opens a panel menu. Content is ordinary Buttons, Toggles,
/// `PanelSection`, `PanelSubmenu`, `PanelChoices` and `MenuDivider`.
struct PanelMenu<Content: View, Label: View>: View {
    var edge: PanelEdge = .below
    var width: CGFloat? = nil
    /// Screenshot hook: opens at launch when LINDA_MENU names this menu.
    var debugName: String? = nil
    /// Told when the panel opens and closes, so a trigger shown only on hover can stay while its panel is open.
    var onOpenChange: (Bool) -> Void = { _ in }
    @ViewBuilder var content: () -> Content
    @ViewBuilder var label: () -> Label
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: { label() }
            #if DEBUG
            .task {
                if let debugName, ProcessInfo.processInfo.environment["LINDA_MENU"] == debugName {
                    try? await Task.sleep(for: .seconds(3)); shown = true
                }
            }
            #endif
            .floatingPanel(isPresented: $shown, edge: edge, width: width, content)
            .onChange(of: shown) { _, open in onOpenChange(open) }
    }
}

/// A button that opens a menu: the system's own menu on the Mac (`native`), Linda's panel menu elsewhere (`panel`).
struct SystemMenu<Native: View, Panel: View, Label: View>: View {
    var edge: PanelEdge = .below
    var width: CGFloat? = nil
    var debugName: String? = nil
    @ViewBuilder var native: () -> Native
    @ViewBuilder var panel: () -> Panel
    @ViewBuilder var label: () -> Label

    var body: some View {
        #if os(macOS)
        Menu { native().labelStyle(.titleAndIcon) } label: { label() }
            .menuStyle(.button)
            .menuIndicator(.hidden)
        #else
        PanelMenu(edge: edge, width: width, debugName: debugName, content: panel, label: label)
        #endif
    }
}

/// A system menu item with a checkmark while `on`, a symbol and a gray second line.
struct MenuCheck: View {
    let title: String
    var systemImage: String? = nil
    var detail: String? = nil
    let on: Bool
    let action: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in action() })) {
            if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            if let detail { Text(detail) }
        }
    }
}

// MARK: - Rows

/// Panel rows: icon, title, hover fill; destructive rows are red. Tapping runs the action and closes.
struct PanelRowButtonStyle: PrimitiveButtonStyle {
    /// Leave the panel open after a tap, for rows that toggle (multi-select).
    var keepsOpen = false
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, keepsOpen: keepsOpen) }

    private struct Row: View {
        @Environment(\.closePanel) private var closePanel
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let keepsOpen: Bool
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 0) {
                configuration.label
                Spacer(minLength: 16)
            }
            .foregroundStyle(configuration.role == .destructive ? Color.red : Palette.text)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minHeight: 32)
            .background(hovering && isEnabled ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture {
                guard isEnabled else { return }
                configuration.trigger()
                if !keepsOpen { closePanel() }
            }
            .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

struct PanelRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .font(.system(size: 14, weight: .light))
                .frame(width: 20)
            configuration.title.lineLimit(1)
        }
    }
}

/// Toggles in a panel: title on the left, a switch on the right; the panel stays open.
struct PanelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label.labelStyle(PanelRowLabelStyle())
            Spacer(minLength: 16)
            Toggle("", isOn: configuration.$isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
    }
}

/// One panel row with an icon view, title, optional gray detail and a switch on the right.
struct PanelToggleRow<Icon: View>: View {
    @Environment(Look.self) private var look
    @Environment(\.closePanel) private var closePanel
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var enabled = true
    /// Opens the item's own settings (a plugin's valves); a gear shows beside the switch.
    var settings: (() -> Void)? = nil
    @ViewBuilder var icon: () -> Icon
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            icon().frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let settings {
                // The panel closes first, so the settings sheet has the window.
                Button { closePanel(); settings() } label: {
                    Image(systemName: "gearshape").font(.system(size: 12))
                }
                .buttonStyle(IconButtonStyle())
                .opacity(hovering ? 1 : 0.55)
                .tip("Change your settings for \(title)")
                .accessibilityLabel("Settings for \(title)")
            }
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(hovering && enabled ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { if enabled { isOn.toggle() } }
        .onHover { hovering = $0 }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

/// Small gray section label inside a panel.
struct PanelSectionLabel: View {
    @Environment(Look.self) private var look
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
    }
}

/// A thin inset divider between panel sections.
struct PanelDivider: View {
    var body: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 5) }
}

// MARK: - Content that works in panels and in system menus (context menus)

/// A divider: a thin inset line in panels, a menu separator elsewhere.
struct MenuDivider: View {
    @Environment(\.inPanel) private var inPanel
    var body: some View { if inPanel { PanelDivider() } else { Divider() } }
}

/// A titled group: a small gray label in panels, a menu section elsewhere.
struct PanelSection<Content: View>: View {
    @Environment(\.inPanel) private var inPanel
    let title: String
    @ViewBuilder var content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.content = content }
    var body: some View {
        if inPanel {
            if !title.isEmpty { PanelSectionLabel(title) }
            content()
        } else {
            Section(title) { content() }
        }
    }
}

/// A nested menu: a row with a chevron that opens its items inline in panels, a submenu elsewhere.
struct PanelSubmenu<Content: View>: View {
    @Environment(\.inPanel) private var inPanel
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String
    var detail: String? = nil
    /// The row's UI test id, for opening it from the tests.
    var testID: String? = nil
    @ViewBuilder var content: () -> Content
    @State private var open = false
    @State private var hovering = false

    init(_ title: String, systemImage: String, detail: String? = nil, testID: String? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.systemImage = systemImage; self.detail = detail; self.testID = testID; self.content = content
    }

    var body: some View {
        if inPanel {
            HStack(spacing: 0) {
                Label(title, systemImage: systemImage)
                Spacer(minLength: 16)
                if let detail { Text(detail).foregroundStyle(Palette.secondaryText).padding(.trailing, 6) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryText)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minHeight: 32)
            .background(hovering && isEnabled ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { if isEnabled { withAnimation(.easeOut(duration: 0.12)) { open.toggle() } } }
            .opacity(isEnabled ? 1 : 0.45)
            .uiTestID(testID ?? "submenu.\(title)")
            if open {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(.leading, 20)
            }
        } else {
            Menu(title, systemImage: systemImage) { content() }
        }
    }
}

/// Pick one of several values: rows with a checkmark in panels, an inline picker elsewhere.
struct PanelChoices<Value: Hashable>: View {
    @Environment(\.inPanel) private var inPanel
    let title: String
    @Binding var selection: Value
    let options: [(label: String, value: Value)]

    var body: some View {
        if inPanel {
            if !title.isEmpty { PanelSectionLabel(title) }
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button { selection = option.value } label: {
                    HStack {
                        Text(option.label)
                        Spacer(minLength: 16)
                        if option.value == selection {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.primaryStyle)
                        }
                    }
                }
            }
        } else {
            Picker(title, selection: $selection) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in Text(option.label).tag(option.value) }
            }
            .pickerStyle(.inline)
        }
    }
}

// MARK: - Picker

/// The soft gray rounded control used for dropdowns in forms.
struct SoftFieldButtonStyle: ButtonStyle {
    @Environment(Look.self) private var look
    func makeBody(configuration: Configuration) -> some View {
        SoftFieldBody(configuration: configuration)
    }
    private struct SoftFieldBody: View {
        @Environment(Look.self) private var look
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .font(look.uiFont)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 11).frame(height: 30)
                .background(hovering || configuration.isPressed ? PageMetrics.cardHover : PageMetrics.cardFill,
                            in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// A plain text field in a hairline rounded box: no focus glow, no system tint.
struct SoftTextFieldStyle: TextFieldStyle {
    @Environment(Look.self) private var look
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(look.uiFont)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.composerBorder))
            .focusEffectDisabled()
    }
}
