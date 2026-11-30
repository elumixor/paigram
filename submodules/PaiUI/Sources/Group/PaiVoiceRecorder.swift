import AVFoundation
import Foundation

/// A voice message from the composer's mic: recorded as AAC in a temporary file, handed back as bytes when he sends,
/// thrown away when he cancels. Its transcript (`POST /transcribe`) goes out as his words.
@available(iOS 16.0, *)
@MainActor
final class PaiVoiceRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var level: Float = 0
    private var recorder: AVAudioRecorder?
    private var meter: Timer?

    static let mediaType = "audio/mp4"

    private var file: URL { FileManager.default.temporaryDirectory.appendingPathComponent("pai-voice.m4a") }

    /// Starts recording once the mic is allowed; false when it is not.
    func start() async -> Bool {
        let allowed = await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard allowed else { return false }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { return false }
            self.recorder = recorder
            isRecording = true
            startedAt = Date()
            meter = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let recorder = self?.recorder else { return }
                    recorder.updateMeters()
                    self?.level = max(0, (recorder.averagePower(forChannel: 0) + 50) / 50)
                }
            }
            return true
        } catch {
            return false
        }
    }

    /// Stops and hands back what was said; nil when nothing was.
    func finish() -> Data? {
        stop()
        defer { try? FileManager.default.removeItem(at: file) }
        return try? Data(contentsOf: file)
    }

    func cancel() {
        stop()
        try? FileManager.default.removeItem(at: file)
    }

    private func stop() {
        meter?.invalidate()
        meter = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        startedAt = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
