//
//  ChatScrollView.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// A conversation that starts at its newest message and stays there as replies stream in, with no
/// scrolling code: the scroll view is anchored to its bottom, both at first and when its content grows.
/// (Turning the scroll view and its content half a turn does the same on iPhone, but on the Mac it
/// reverses the scroll wheel.) The chat bar floats over it.
struct ChatScrollView<Content: View, Bar: View>: View {
    @Environment(Look.self) private var look
    /// Changes when a message is added, such as on Send: the view moves to the bottom to show it.
    var messageCount: Int
    @ViewBuilder var content: Content
    @ViewBuilder var bar: Bar
    @State var barHeight: CGFloat = 0
    @State var position = ScrollPosition(edge: .bottom)
    private static var bottomID: String { "ChatScrollView.bottom" }

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { proxy in
                ScrollViewReader { reader in
                    ScrollView {
                        VStack {
                            LazyVStack(alignment: .leading, spacing: look.density.messageSpacing) {
                                content
                            }
                            .frame(maxWidth: look.columnWidth)
                            .padding(.horizontal, 40)
                        }
                        .padding(.top, 24)
                        .padding(.bottom, barHeight + 24)
                        .frame(width: proxy.size.width)
                        // The very end of the content, below the chat bar's room, to scroll to on Send.
                        .background(alignment: .bottom) {
                            Color.clear.frame(height: 1).id(Self.bottomID)
                        }
                    }
                    // The scroll bar stops above the chat bar, so its position stays visible.
                    .contentMargins(.bottom, barHeight, for: .scrollIndicators)
                    .scrollPosition($position)
                    .defaultScrollAnchor(.bottom)
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                    // A lazy stack anchored to its bottom can leave its rows unlaid-out (blank until the
                    // next scroll) when rows are added; really scrolling to the bottom lays them out.
                    // `position.scrollTo(edge: .bottom)` isn't enough: while the position still reads
                    // "bottom" (no scrolling since the chat opened or since the last Send) setting it again
                    // changes nothing, so nothing scrolls. The reader always scrolls, after the new rows
                    // are in the stack.
                    .onChange(of: messageCount) {
                        Task { @MainActor in
                            reader.scrollTo(Self.bottomID, anchor: .bottom)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    #if DEBUG
                    // Screenshot hook: LINDA_SCROLL_TOP moves an opened chat to its first message.
                    .task {
                        guard ProcessInfo.processInfo.environment["LINDA_SCROLL_TOP"] != nil else { return }
                        try? await Task.sleep(for: .seconds(3))
                        position.scrollTo(edge: .top)
                    }
                    #endif
                }
            }

            bar
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
    }
}
