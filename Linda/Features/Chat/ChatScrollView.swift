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
struct ChatScrollView<Content: View, Tail: View, Bar: View>: View {
    @Environment(Look.self) private var look
    /// Changes when the chat asks to show its newest message, such as on Send: the view moves to the
    /// bottom. Not on a version switch or a deletion, which change the count but keep the reader's place.
    var scrollToEndToken: Int
    /// Earlier messages, laid out lazily.
    @ViewBuilder var content: Content
    /// The latest messages: the ones that grow while a reply streams and that a new turn is added beside.
    /// They are laid out eagerly. A lazy stack anchored to its bottom loses track of its rows when the
    /// row at the bottom grows by screens at a time or a turn is added under a long reply: it shows
    /// nothing at all, scrolling doesn't bring the rows back, and only reopening the chat does (seen on
    /// iPhone with a 40-line reply, and when a queued message went out after one).
    @ViewBuilder var tail: Tail
    @ViewBuilder var bar: Bar
    @State var barHeight: CGFloat = 0
    @State var position = ScrollPosition(edge: .bottom)
    private static var bottomID: String { "ChatScrollView.bottom" }
    private static var endRoom: CGFloat { 64 }

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { proxy in
                ScrollViewReader { reader in
                    ScrollView {
                        VStack {
                            VStack(alignment: .leading, spacing: look.density.messageSpacing) {
                                LazyVStack(alignment: .leading, spacing: look.density.messageSpacing) {
                                    content
                                }
                                tail
                            }
                            .frame(maxWidth: look.columnWidth)
                            .padding(.horizontal, Look.columnMargin(proxy.size.width))
                        }
                        .padding(.top, 24)
                        // Room between the chat's last thing (text, its buttons, sources, follow-ups) and the
                        // chat bar when scrolled to the end, as the bar grows and while a reply streams (he
                        // asked for there always to be a bit of room above the chat bar).
                        .padding(.bottom, barHeight + Self.endRoom)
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
                    .onChange(of: scrollToEndToken) {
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

/// A chat's messages in the chat column, with a chat bar floating over them: the main chat and a
/// sub-agent's thread in the side panel are the same view, so they read and behave alike.
struct ChatTranscript<Bar: View>: View {
    @Environment(Look.self) private var look
    let chat: ChatController
    let composer: ComposerState
    let speech: SpeechPlayer
    var scrollToEndToken: Int
    @ViewBuilder var bar: Bar

    var body: some View {
        // Rows get what they'd read from the tree as values, so a streamed delta only re-runs the
        // row whose message changed.
        let path = chat.path
        let latestId = path.last?.id
        let split = ChatScrollLayout.eagerSplit(path.count)
        ChatScrollView(scrollToEndToken: scrollToEndToken) {
            ForEach(path[..<split]) { message in
                row(message, latestId: latestId)
            }
        } tail: {
            ForEach(path[split...]) { message in
                row(message, latestId: latestId)
            }
        } bar: {
            bar
        }
    }

    /// The messages take the chat's accent (Settings › Appearance); the rest of the app stays in the system's.
    private func row(_ message: ChatMessage, latestId: String?) -> some View {
        messageRow(message, latestId: latestId)
    }

    @ViewBuilder private func messageRow(_ message: ChatMessage, latestId: String?) -> some View {
        // A question asked of several models: its replies side by side.
        if !message.isUser, let columns = chat.replyColumns(around: message), columns.count > 1 {
            MultiReplyView(reply: message, columns: columns, chat: chat, composer: composer, speech: speech,
                           isLatest: message.id == latestId)
                .id("replies." + (message.parentId ?? message.id))
        } else {
            MessageRow(message: message, chat: chat, composer: composer, speech: speech,
                       isLatest: message.id == latestId, branch: chat.branchPosition(of: message))
                .id(message.id)
        }
    }
}

enum ChatScrollLayout {
    /// Where a transcript of `count` messages splits into lazily laid-out earlier rows and the eager
    /// tail: the last two turns, so the reply above a new question is still in the tail when it's added.
    static func eagerSplit(_ count: Int) -> Int { max(0, count - 4) }
}

extension ChatScrollView {
    /// A transcript that moves to the bottom whenever its message count changes (a read-only thread).
    init(messageCount: Int, @ViewBuilder content: () -> Content, @ViewBuilder tail: () -> Tail,
         @ViewBuilder bar: () -> Bar) {
        self.init(scrollToEndToken: messageCount, content: content, tail: tail, bar: bar)
    }
}
