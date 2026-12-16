import SwiftUI

/// A switch that fills with the app's accent color when on. The macOS system switch ignores
/// `.tint` and stays system blue, so the Mac draws its own; iOS uses the system switch, tinted.
struct AccentSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        AccentSwitch(configuration: configuration)
    }
}

extension ToggleStyle where Self == AccentSwitchStyle {
    static var accentSwitch: AccentSwitchStyle { AccentSwitchStyle() }
}

private struct AccentSwitch: View {
    @Environment(Look.self) private var look
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labelsVisibility
    let configuration: ToggleStyleConfiguration

    var body: some View {
        #if os(macOS)
        let small = controlSize == .small || controlSize == .mini
        let size = small ? CGSize(width: 28, height: 16) : CGSize(width: 36, height: 20)
        let inset: CGFloat = 2
        let knob = size.height - inset * 2
        HStack(spacing: 8) {
            if labelsVisibility != .hidden { configuration.label }
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? look.accent : Color.primary.opacity(0.15))
                    .overlay(Capsule().strokeBorder(.black.opacity(configuration.isOn ? 0 : 0.06), lineWidth: 0.5))
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
                    .frame(width: knob, height: knob)
                    .padding(inset)
            }
            .frame(width: size.width, height: size.height)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
            .onTapGesture {
                withAnimation(.snappy(duration: 0.18)) { configuration.isOn.toggle() }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
            .accessibilityAction { configuration.isOn.toggle() }
        }
        #else
        Toggle(isOn: configuration.$isOn) { configuration.label }
            .toggleStyle(.switch)
            .tint(look.accent)
        #endif
    }
}
