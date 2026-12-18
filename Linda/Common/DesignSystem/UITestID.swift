import SwiftUI

extension View {
    /// Names a control or row for UI tests: its accessibility identifier (what XCUITest finds), and in a
    /// Debug build driven by `-LindaAutomation` (see `Automation`) a marker the automation hook can find
    /// and click. Release builds get the identifier only.
    func uiTestID(_ id: String) -> some View {
        #if DEBUG && os(macOS)
        accessibilityIdentifier(id)
            .background { if Automation.isOn { AutomationMarker(id: id) } }
        #else
        accessibilityIdentifier(id)
        #endif
    }

    /// `uiTestID` for a group (a message, a sidebar section): one accessibility element that contains its
    /// children, so their own identifiers stay theirs. The automation hook's `within` finds the children
    /// by this id even where they hang outside the group's frame.
    func uiTestContainer(_ id: String) -> some View {
        accessibilityElement(children: .contain)
            .uiTestID(id)
            .environment(\.uiTestScope, id)
    }
}

extension EnvironmentValues {
    /// The `uiTestContainer` a view is in.
    @Entry var uiTestScope: String?
}
