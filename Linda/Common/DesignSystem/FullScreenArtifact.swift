//
//  FullScreenArtifact.swift
//  Linda
//
//  Created by Mustafa on 12/16/26.
//

import SwiftUI

// Opening something a reply shows (a diagram, math, an embed, an image, a file, code) full screen:
// a small expand button in the corner (on hover on the Mac, always on iOS) presents the same content
// in a sheet the size of the window (a full-screen cover on iOS) with a title and a Close button.
// The sheet's content is built only when it opens, so the inline view keeps its own web view.

extension View {
    /// An expand button in the top-trailing corner that opens `content` full screen under `title`.
    /// `isAvailable` false leaves the view as it is (for example while a snippet is still streaming).
    func fullScreenArtifact<Sheet: View>(_ title: String, isAvailable: Bool = true,
                                         @ViewBuilder content: @escaping () -> Sheet) -> some View {
        modifier(FullScreenArtifactControl(title: title, isAvailable: isAvailable, sheet: content))
    }

    /// Presents `content` full screen under `title` while `isPresented`: a window-sized sheet on the Mac,
    /// a full-screen cover on iOS. For views that place their own button, such as a code block's header.
    func fullScreenArtifactSheet<Sheet: View>(isPresented: Binding<Bool>, title: String,
                                              @ViewBuilder content: @escaping () -> Sheet) -> some View {
        modifier(FullScreenArtifactPresenter(isPresented: isPresented, title: title, sheet: content))
    }
}

/// The expand button: `arrow.up.left.and.arrow.down.right` in the app's quiet icon style.
struct OpenFullScreenButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
        }
        .buttonStyle(IconButtonStyle())
        // Over content (a diagram, an image), so it reads on anything.
        .background {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Palette.canvas.opacity(0.88))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.hairline))
        }
        .tip("Open in full screen")
        .accessibilityLabel("Open Full Screen")
        .uiTestID("fullScreen.open")
    }
}

/// With LINDA_HOVER set (UI tests), buttons that show on hover show all the time.
let showsHoverButtonsAlways = ProcessInfo.processInfo.environment["LINDA_HOVER"] != nil

enum FullScreenArtifact {
    static let minimumSize = CGSize(width: 720, height: 520)
    /// Used when there's no window to measure.
    static let fallbackWindow = CGSize(width: 1200, height: 860)

    /// The sheet's size for a window of `window` points: nearly the whole window, never below the minimum.
    static func sheetSize(window: CGSize?) -> CGSize {
        let size = window ?? fallbackWindow
        return CGSize(width: max(minimumSize.width, size.width - 48),
                      height: max(minimumSize.height, size.height - 24))
    }

    #if os(macOS)
    /// Measured from the app's largest ordinary window, as Reader does, so the sheet fills it.
    static func currentSheetSize() -> CGSize {
        let window = NSApp.windows
            .filter { $0.isVisible && $0.sheetParent == nil && !($0 is NSPanel) && $0.styleMask.contains(.titled) }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        return sheetSize(window: window?.contentLayoutRect.size)
    }
    #endif
}

private struct FullScreenArtifactControl<Sheet: View>: ViewModifier {
    let title: String
    let isAvailable: Bool
    let sheet: () -> Sheet
    @State private var hovering = showsHoverButtonsAlways
    @State private var presented = false

    func body(content: Content) -> some View {
        if isAvailable {
            content
                .overlay(alignment: .topTrailing) {
                    if showsButton {
                        OpenFullScreenButton { presented = true }
                            .padding(6)
                            .transition(.opacity)
                    }
                }
                .onHover { hovering = $0 || showsHoverButtonsAlways }
                .animation(.easeOut(duration: 0.12), value: hovering)
                // The button only shows on hover on the Mac; VoiceOver reaches it as an action.
                .accessibilityAction(named: "Open Full Screen") { presented = true }
                .fullScreenArtifactSheet(isPresented: $presented, title: title, content: sheet)
        } else {
            content
        }
    }

    private var showsButton: Bool {
        #if os(macOS)
        hovering
        #else
        true
        #endif
    }
}

private struct FullScreenArtifactPresenter<Sheet: View>: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let sheet: () -> Sheet

    func body(content: Content) -> some View {
        #if os(macOS)
        content.sheet(isPresented: $isPresented) { FullScreenArtifactSheet(title: title, content: sheet) }
        #else
        content.fullScreenCover(isPresented: $isPresented) { FullScreenArtifactSheet(title: title, content: sheet) }
        #endif
    }
}

/// The full-screen page: a title bar with Close (Escape) over the content, which fills the rest.
struct FullScreenArtifactSheet<Content: View>: View {
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder let content: () -> Content

    #if os(macOS)
    /// Measured once when the sheet opens, so it doesn't resize under the reader.
    @State private var size = FullScreenArtifact.currentSheetSize()
    #endif

    var body: some View {
        #if os(macOS)
        SheetContainer(title, width: .custom(size.width), height: size.height, id: "fullScreen", scrolls: false) {
            body(content())
        }
        .onExitCommand { dismiss() }
        #else
        SheetContainer(title, id: "fullScreen", scrolls: false) { body(content()) }
        #endif
    }

    private func body(_ content: Content) -> some View {
        content
            .environment(\.replyLive, false)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .uiTestContainer("fullScreen.sheet")
    }
}
