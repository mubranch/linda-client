import AVFoundation
import Foundation

/// Records the microphone to an .m4a file for Open WebUI's speech-to-text.
@Observable
final class AudioRecorder: NSObject {
    private(set) var isRecording = false
    /// 0…1, for the level meter.
    private(set) var level: Double = 0
    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?

    /// Fires when the speaker has been quiet for a while after talking (voice mode).
    var onSilence: (() -> Void)?
    var stopsOnSilence = false
    private var heardSpeech = false
    private var quietSince: Date?

    func start() async throws {
        guard await Self.requestPermission() else {
            throw APIError(status: 0, message: "Linda needs microphone access. Turn it on in Settings.")
        }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        #endif
        let url = FileManager.default.temporaryDirectory.appending(path: "linda-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.record()
        self.recorder = recorder
        isRecording = true
        heardSpeech = false
        quietSince = nil
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                self?.updateMeter()
            }
        }
    }

    private func updateMeter() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0) // -160…0 dB
        level = max(0, min(1, (Double(power) + 50) / 50))
        guard stopsOnSilence else { return }
        if level > 0.35 {
            heardSpeech = true
            quietSince = nil
        } else if heardSpeech {
            if quietSince == nil { quietSince = .now }
            if let quietSince, Date.now.timeIntervalSince(quietSince) > 1.4 { onSilence?() }
        }
    }

    /// Stops recording and returns the file, or nil if nothing was recorded.
    func stop() -> URL? {
        meterTask?.cancel()
        meterTask = nil
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        isRecording = false
        level = 0
        return recorder.url
    }

    static func requestPermission() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #endif
    }
}

/// Plays Open WebUI text-to-speech audio (your Kokoro voice).
@Observable
final class SpeechPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var speakingId: String?
    private var player: AVAudioPlayer?
    private var finished: CheckedContinuation<Void, Never>?

    var isSpeaking: Bool { speakingId != nil }

    /// Speaks text and returns when playback ends or is stopped.
    func speak(_ text: String, id: String, api: APIClient, voice: String?) async throws {
        stop()
        speakingId = id
        let spoken = Self.plainText(text)
        guard !spoken.isEmpty else { speakingId = nil; return }
        do {
            let data = try await api.speech(spoken, voice: voice)
            guard speakingId == id else { return }
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            self.player = player
            player.play()
            await withCheckedContinuation { finished = $0 }
        } catch {
            speakingId = nil
            throw error
        }
    }

    func stop() {
        player?.stop()
        player = nil
        speakingId = nil
        finished?.resume()
        finished = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.speakingId = nil
            self.finished?.resume()
            self.finished = nil
        }
    }

    /// Drops Markdown and code so replies read naturally.
    static func plainText(_ markdown: String) -> String {
        var text = markdown
        while let start = text.range(of: "```"),
              let end = text.range(of: "```", range: start.upperBound..<text.endIndex) {
            text.replaceSubrange(start.lowerBound..<end.upperBound, with: " ")
        }
        for token in ["**", "__", "`", "#", ">", "*"] { text = text.replacingOccurrences(of: token, with: "") }
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
