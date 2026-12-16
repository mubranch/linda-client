//
//  LargeChatBar.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// The chat bar on a new chat: the text on top, its buttons in a row beneath.
struct LargeChatBar: View {
    @Bindable var state: ComposerState
    let chat: ChatController
    var onVoice: () -> Void = {}

    var body: some View {
        ChatBar(style: .large, state: state, chat: chat, onVoice: onVoice)
    }
}
