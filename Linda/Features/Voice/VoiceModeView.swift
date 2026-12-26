import SwiftUI

/// Hands-free conversation: listen → transcribe (server STT) → reply → speak (server TTS) → listen again.
struct VoiceModeView: View {
    @Environment(Look.self) private var look
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let chat: ChatController
    let model: String
    let codeInterpreter: Bool

    enum Stage: Equatable { case listening, transcribing, thinking, speaking, paused, failed(String) }

    @State private var stage: Stage = .paused
    @State private var recorder = AudioRecorder()
    @State private var player = SpeechPlayer()
    @State private var heard = ""
    @State private var loop: Task<Void, Never>?
    /// Bumped whenever a loop starts or is stopped; a loop whose number is old has been superseded.
    @State private var generation = 0

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Text(app.modelName(model)).textRole(.small).foregroundStyle(Palette.secondaryStyle)
                Spacer()
                Button("Done") { finish() }.keyboardShortcut(.cancelAction)
            }
            Spacer()
            ZStack {
                Circle()
                    .fill(Palette.primary.opacity(0.15))
                    .frame(width: 220, height: 220)
                    .scaleEffect(1 + (stage == .listening ? recorder.level * 0.35 : 0))
                    .animation(.easeOut(duration: 0.12), value: recorder.level)
                Circle()
                    .fill(Palette.primary)
                    .frame(width: 120, height: 120)
                    .overlay {
                        Image(systemName: icon).font(.system(size: 40, weight: .medium)).foregroundStyle(.white)
                            .symbolEffect(.pulse, isActive: stage == .thinking || stage == .transcribing)
                    }
            }
            .accessibilityHidden(true)
            Text(statusText).font(look.uiFont).multilineTextAlignment(.center)
            if !heard.isEmpty {
                Text(heard).textRole(.small).foregroundStyle(Palette.secondaryStyle).multilineTextAlignment(.center).lineLimit(4)
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    if stage == .paused { begin() } else { pause() }
                } label: {
                    Label(stage == .paused ? "Resume" : "Pause", systemImage: stage == .paused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered)
                if stage == .speaking {
                    Button("Interrupt", systemImage: "hand.raised") { player.stop() }
                        .buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(minWidth: 380, minHeight: 520)
        .onAppear { begin() }
        .onDisappear { teardown() }
    }

    private var icon: String {
        switch stage {
        case .listening: "waveform"
        case .transcribing, .thinking: "ellipsis"
        case .speaking: "speaker.wave.2.fill"
        case .paused: "pause"
        case .failed: "exclamationmark"
        }
    }

    private var statusText: String {
        switch stage {
        case .listening: "Listening…"
        case .transcribing: "Got it…"
        case .thinking: "Thinking…"
        case .speaking: "Speaking"
        case .paused: "Paused"
        case .failed(let message): message
        }
    }

    private func begin() {
        loop?.cancel()
        generation += 1
        let id = generation
        loop = Task { await run(id) }
    }

    private func pause() {
        teardown()
        stage = .paused
    }

    private func teardown() {
        loop?.cancel()
        loop = nil
        generation += 1
        discardRecording()
        player.stop()
    }

    private func finish() {
        teardown()
        dismiss()
    }

    private func discardRecording() {
        if let url = recorder.stop() { try? FileManager.default.removeItem(at: url) }
    }

    /// Whether loop `id` is still the live one. A paused or replaced loop never touches the shared state again,
    /// so a quick Resume's new loop keeps its recording and a cancelled request isn't shown as a failure.
    private func isCurrent(_ id: Int) -> Bool {
        id == generation && !Task.isCancelled
    }

    private func run(_ id: Int) async {
        guard let api = app.api else { return }
        while isCurrent(id) {
            do {
                // Listen until the speaker pauses.
                stage = .listening
                heard = ""
                recorder.stopsOnSilence = true
                let silence = AsyncStream<Void> { continuation in
                    recorder.onSilence = { continuation.yield() }
                }
                try await recorder.start()
                guard isCurrent(id) else {
                    // Paused or closed while the microphone was starting: don't leave it recording.
                    if loop == nil { discardRecording() }
                    return
                }
                for await _ in silence { break }
                guard isCurrent(id) else { return }
                guard let url = recorder.stop() else {
                    stage = .failed("Linda stopped listening. Tap Pause, then Resume to try again.")
                    return
                }

                stage = .transcribing
                let text: String
                do {
                    defer { try? FileManager.default.removeItem(at: url) }
                    text = try await api.transcribe(url, language: app.userSettings.speechLanguage.isEmpty ? nil : app.userSettings.speechLanguage)
                }
                guard isCurrent(id) else { return }
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                heard = text

                stage = .thinking
                let reply: ChatMessage
                switch try await chat.voiceTurn(text, model: model, codeInterpreter: codeInterpreter, isCurrent: { isCurrent(id) }) {
                case .reply(let answer): reply = answer
                case .cancelled: return
                case .failed(let message):
                    stage = .failed(message)
                    return
                }

                stage = .speaking
                try await player.speak(reply.text, id: reply.id, api: api, voice: app.voice, rate: app.userSettings.playbackRate)
            } catch {
                // Once paused or replaced, any error (a cancelled request included) is the old loop's and is dropped.
                guard isCurrent(id), !(error is CancellationError) else { return }
                discardRecording()
                stage = .failed(error.localizedDescription)
                return
            }
        }
    }
}
