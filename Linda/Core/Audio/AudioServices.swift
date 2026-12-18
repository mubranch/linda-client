import AVFoundation
import Foundation

#if os(iOS)
/// Counts Linda's users of the shared audio session, so it's deactivated (letting other apps' audio resume)
/// only when the last recorder or player is done with it.
enum AudioSessionUse {
    private static var users = 0

    static func acquire(options: AVAudioSession.CategoryOptions) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        try session.setActive(true)
        users += 1
    }

    static func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#endif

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
    private var holdsSession = false

    func start() async throws {
        guard await Self.requestPermission() else {
            throw APIError(status: 0, message: "Linda needs microphone access. Turn it on in Settings.")
        }
        // A second start replaces the first recording instead of leaking it and its meter task.
        if let previous = stop() { try? FileManager.default.removeItem(at: previous) }
        #if os(iOS)
        try AudioSessionUse.acquire(options: [.defaultToSpeaker, .allowBluetoothHFP])
        holdsSession = true
        #endif
        do {
            try startRecorder()
        } catch {
            releaseSession()
            throw error
        }
    }

    private func startRecorder() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "linda-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            try? FileManager.default.removeItem(at: url)
            throw APIError(status: 0, message: "Linda couldn't start recording.")
        }
        self.recorder = recorder
        isRecording = true
        heardSpeech = false
        quietSince = nil
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self else { return }
                self.updateMeter()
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
        releaseSession()
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        isRecording = false
        level = 0
        return recorder.url
    }

    private func releaseSession() {
        #if os(iOS)
        if holdsSession { AudioSessionUse.release() }
        #endif
        holdsSession = false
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
    private var holdsSession = false

    var isSpeaking: Bool { speakingId != nil }

    /// Speaks text and returns when playback ends or is stopped.
    func speak(_ text: String, id: String, api: APIClient, voice: String?, rate: Double = 1) async throws {
        stop()
        speakingId = id
        let spoken = Self.plainText(text)
        guard !spoken.isEmpty else { speakingId = nil; return }
        do {
            let data = try await api.speech(spoken, voice: voice)
            guard speakingId == id else { return }
            try Task.checkCancellation()
            #if os(iOS)
            try AudioSessionUse.acquire(options: [.defaultToSpeaker])
            holdsSession = true
            #endif
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            if rate != 1 {
                player.enableRate = true
                player.rate = Float(min(max(rate, 0.5), 2))
            }
            self.player = player
            guard player.play() else { throw APIError(status: 0, message: "Linda couldn't play the speech.") }
            let playing = ObjectIdentifier(player)
            #if os(iOS)
            // A call or another app's audio pauses the player without telling its delegate: stop instead of waiting forever.
            let observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.finish(playing) }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            #endif
            await withTaskCancellationHandler {
                await withCheckedContinuation { finished = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.finish(playing) }
            }
        } catch {
            if speakingId == id { stop() }
            throw error
        }
    }

    func stop() {
        player?.stop()
        player = nil
        speakingId = nil
        finished?.resume()
        finished = nil
        #if os(iOS)
        if holdsSession { AudioSessionUse.release() }
        #endif
        holdsSession = false
    }

    /// Ends playback if `playing` is still the current player (a late event from an earlier one is ignored).
    private func finish(_ playing: ObjectIdentifier) {
        guard let player, ObjectIdentifier(player) == playing else { return }
        stop()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playing = ObjectIdentifier(player)
        Task { @MainActor in self.finish(playing) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let playing = ObjectIdentifier(player)
        Task { @MainActor in self.finish(playing) }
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
