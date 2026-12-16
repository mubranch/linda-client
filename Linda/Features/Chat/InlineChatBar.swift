//
//  InlineChatBar.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// The chat bar under a conversation: one row that grows as the text wraps.
struct InlineChatBar: View {
    @Bindable var state: ComposerState
    let chat: ChatController
    var placeholder = "Reply"
    var onVoice: () -> Void = {}

    var body: some View {
        ChatBar(style: .inline, state: state, chat: chat, placeholder: placeholder, onVoice: onVoice)
    }
}
