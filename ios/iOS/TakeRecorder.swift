import Foundation
import AVFoundation

protocol AudioInputSource: AnyObject {
    var format: AVAudioFormat { get }
    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws
    func stop()
    /// Seconds from `start` returning until the take's first sample (engine headroom plus any count-in).
    var leadSeconds: Double { get }
    /// Whether the input is playing live to the output ("Hear yourself while recording").
    var monitoring: Bool { get }
}
extension AudioInputSource { var leadSeconds: Double { 0 }; var monitoring: Bool { false } }

/// Owns one take. Calls to start/stop and input delivery are serialized by the lock.
final class TakeRecorder {
    private let store: LibraryStore
    private let sketchID: UUID
    private let source: String
    private let input: AudioInputSource
    private let lock = NSRecursiveLock()
    private var writer: AVAudioFile?
    private(set) var fileURL: URL?
    private(set) var frames: Int64 = 0
    private(set) var isRecording = false
    var onMessage: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    private var lastLevelSent: TimeInterval = 0

    init(store: LibraryStore, sketchID: UUID, source: String, input: AudioInputSource) {
        self.store = store; self.sketchID = sketchID; self.source = source; self.input = input
    }

    func start() throws {
        lock.lock(); defer { lock.unlock() }
        guard !isRecording, fileURL == nil, (source == "Voice" || source == "Guitar"), store.ideas.contains(where: { $0.id == sketchID }) else {
            throw NSError(domain: "Bounce", code: 10, userInfo: [NSLocalizedDescriptionKey: "This sketch cannot start a recording."])
        }
        let format = input.format
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw NSError(domain: "Bounce", code: 11, userInfo: [NSLocalizedDescriptionKey: "This input format is not supported."])
        }
        var url: URL
        repeat { url = store.root.appendingPathComponent(UUID().uuidString + ".wav") }
        while FileManager.default.fileExists(atPath: url.path)
        let journal = TakeJournal(file: url.lastPathComponent, project: sketchID, source: source, name: source, started: Date())
        try store.writeJournal(journal)
        do {
            // Same on-disk format and float writer conversion as Mac CaptureRecorder.
            writer = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false],
                commonFormat: .pcmFormatFloat32, interleaved: false)
            fileURL = url
            try input.start { [weak self] buffer in self?.append(buffer) }
            isRecording = true
        } catch {
            input.stop(); writer = nil; fileURL = nil
            if frames == 0 {
                try? FileManager.default.removeItem(at: url)
                try? FileManager.default.removeItem(at: store.journalURL(journal.file))
            }
            throw error
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let writer, let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        guard buffer.format.sampleRate == input.format.sampleRate, buffer.format.channelCount > 0 else { return }
        // Like the Mac's default inputChannel=0, capture the first channel; do not average stereo.
        guard let mono = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: buffer.frameLength),
              let destination = mono.floatChannelData else { return }
        mono.frameLength = buffer.frameLength
        destination[0].update(from: channels[0], count: Int(buffer.frameLength))
        let now = Date.timeIntervalSinceReferenceDate
        if now - lastLevelSent >= 1.0 / 15.0 {
            lastLevelSent = now
            var square: Float = 0
            var peak: Float = 0
            let count = Int(buffer.frameLength)
            for index in 0..<count {
                let sample = channels[0][index]
                square += sample * sample
                peak = max(peak, abs(sample))
            }
            let rms = sqrt(square / Float(count))
            onLevel?(min(1, max(rms * 4, peak * 0.7)))
        }
        do { try writer.write(from: mono); frames += Int64(buffer.frameLength) }
        catch {
            // This runs on the input tap's thread: stopping here would remove the tap from inside its own callback, so stop from the main queue instead.
            self.writer = nil
            let reason = error.localizedDescription
            DispatchQueue.main.async { [weak self] in _ = self?.stop(reason: reason) }
        }
    }

    @discardableResult func stop(reason: String? = nil) -> String? {
        // Detach the writer under the lock, then stop the input with the lock released: removing the tap waits for an in-flight append, which needs this lock.
        lock.lock()
        guard let url = fileURL else { lock.unlock(); return nil }
        isRecording = false; writer = nil; fileURL = nil
        let frames = self.frames
        lock.unlock()
        input.stop()
        let journal = store.journalURL(url.lastPathComponent)
        if frames == 0 {
            try? FileManager.default.removeItem(at: journal)
            let message = "The take was empty. Try recording again."
            onMessage?(message); return message
        }
        guard store.addRecordedLayer(file: url.lastPathComponent, source: source, to: sketchID) else {
            let message = "Audio was saved, but the library could not save this layer. It will be recovered next time LoopStudio opens."
            onMessage?(message); return message
        }
        try? FileManager.default.removeItem(at: journal)
        if let reason { let message = "Recording stopped: \(reason). Your audio was saved."; onMessage?(message); return message }
        return nil
    }
}
