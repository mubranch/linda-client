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

    var body: some View {
        VStack(spacing: 28) {
            HStack {
                Text(app.modelName(model)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { finish() }.keyboardShortcut(.cancelAction)
            }
            Spacer()
            ZStack {
                Circle()
                    .fill(look.accent.opacity(0.15))
                    .frame(width: 220, height: 220)
                    .scaleEffect(1 + (stage == .listening ? recorder.level * 0.35 : 0))
                    .animation(.easeOut(duration: 0.12), value: recorder.level)
                Circle()
                    .fill(look.accent)
                    .frame(width: 120, height: 120)
                    .overlay {
                        Image(systemName: icon).font(.system(size: 40, weight: .medium)).foregroundStyle(.white)
                            .symbolEffect(.pulse, isActive: stage == .thinking || stage == .transcribing)
                    }
            }
            .accessibilityHidden(true)
            Text(statusText).font(look.display(24)).multilineTextAlignment(.center)
            if !heard.isEmpty {
                Text(heard).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(4)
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
        loop = Task { await run() }
    }

    private func pause() {
        loop?.cancel()
        _ = recorder.stop()
        player.stop()
        stage = .paused
    }

    private func teardown() {
        loop?.cancel()
        _ = recorder.stop()
        player.stop()
    }

    private func finish() {
        teardown()
        dismiss()
    }

    private func run() async {
        guard let api = app.api else { return }
        while !Task.isCancelled {
            do {
                // Listen until the speaker pauses.
                stage = .listening
                heard = ""
                recorder.stopsOnSilence = true
                let silence = AsyncStream<Void> { continuation in
                    recorder.onSilence = { continuation.yield() }
                }
                try await recorder.start()
                for await _ in silence { break }
                guard !Task.isCancelled, let url = recorder.stop() else { return }

                stage = .transcribing
                let text = try await api.transcribe(url)
                try? FileManager.default.removeItem(at: url)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                heard = text

                stage = .thinking
                await chat.send(text, attachments: [], model: model, codeInterpreter: codeInterpreter)
                while chat.isStreaming && !Task.isCancelled { try await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled, let reply = chat.path.last, !reply.isUser else { continue }

                stage = .speaking
                try await player.speak(reply.text, id: reply.id, api: api, voice: app.voice)
            } catch is CancellationError {
                return
            } catch {
                _ = recorder.stop()
                stage = .failed(error.localizedDescription)
                return
            }
        }
    }
}
