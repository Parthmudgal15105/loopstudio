import Foundation
import AVFoundation

final class FakeInput: AudioInputSource {
    let format = AVAudioFormat(standardFormatWithSampleRate: 32000, channels: 2)!
    var handler: ((AVAudioPCMBuffer) -> Void)?
    var onStart: (() -> Void)?
    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws { self.handler = handler; onStart?() }
    func stop() { handler = nil }
    func feed(_ frames: Int) {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<2 { for frame in 0..<frames { buffer.floatChannelData![channel][frame] = channel == 0 ? 0.25 : -0.5 } }
        handler?(buffer)
    }
}

/// Like AVAudioEngine's removeTap: stop() lets one more buffer arrive on another thread and waits for its delivery to finish.
final class TapLikeInput: AudioInputSource {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    var handler: ((AVAudioPCMBuffer) -> Void)?
    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws { self.handler = handler }
    func feed(_ frames: Int) {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        handler?(buffer)
    }
    func stop() {
        guard let handler else { return }
        self.handler = nil
        let delivered = DispatchSemaphore(value: 0)
        Thread {
            let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: 16)!
            buffer.frameLength = 16
            handler(buffer)
            delivered.signal()
        }.start()
        precondition(delivered.wait(timeout: .now() + 2) == .success, "deadlock: stop held the recorder lock while the input waited for a buffer")
    }
}

@main struct Checks {
    static func main() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        let store = LibraryStore(root: root)
        let sketch = store.newIdea()
        let input = FakeInput()
        let recorder = TakeRecorder(store: store, sketchID: sketch.id, source: "Voice", input: input)
        input.onStart = { precondition(FileManager.default.fileExists(atPath: store.journalURL(recorder.fileURL!.lastPathComponent).path)) }
        try recorder.start(); input.feed(1234)
        let url = recorder.fileURL!
        precondition(recorder.stop() == nil)
        let wav = try AVAudioFile(forReading: url)
        precondition(wav.length == 1234 && wav.fileFormat.channelCount == 1 && wav.fileFormat.sampleRate == 32000)
        let layout = try TakeRepair.layout(url)
        precondition(layout.frameBytes == 3 && layout.declared == 1234 * 3)
        precondition(store.ideas.first!.layers.count == 1)
        precondition(!FileManager.default.fileExists(atPath: store.journalURL(url.lastPathComponent).path))
        let original = try Data(contentsOf: url)
        let second = FakeInput(); let interrupted = TakeRecorder(store: store, sketchID: sketch.id, source: "Voice", input: second)
        try interrupted.start(); second.feed(32)
        let message = interrupted.stop(reason: "the audio input changed")!
        precondition(message.contains("audio was saved") && store.ideas.first!.layers.count == 2)
        let empty = TakeRecorder(store: store, sketchID: sketch.id, source: "Voice", input: FakeInput())
        var reports = 0; empty.onMessage = { _ in reports += 1 }
        try empty.start(); precondition(empty.stop() != nil); precondition(empty.stop() == nil)
        precondition(reports == 1 && store.ideas.first!.layers.count == 2)
        let after = try Data(contentsOf: url)
        precondition(after == original)
        // Removing a real input tap waits for any buffer being delivered. Stop must not hold the recorder's lock while it does.
        let tapLike = TapLikeInput()
        let stopping = TakeRecorder(store: store, sketchID: sketch.id, source: "Voice", input: tapLike)
        try stopping.start(); tapLike.feed(64)
        precondition(stopping.stop() == nil && store.ideas.first!.layers.count == 3, "stop with a buffer in flight")
        let library = root.appendingPathComponent("library.json")
        try FileManager.default.removeItem(at: library)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
        let failedInput = FakeInput()
        let failed = TakeRecorder(store: store, sketchID: sketch.id, source: "Guitar", input: failedInput)
        try failed.start(); failedInput.feed(16)
        let failedURL = failed.fileURL!
        precondition(failed.stop() != nil)
        precondition(FileManager.default.fileExists(atPath: store.journalURL(failedURL.lastPathComponent).path))
        precondition(FileManager.default.fileExists(atPath: failedURL.path))
        // Count-in in bars, as on the Mac: 1, 2 or 4 bars of lead, beat number repeating 1…4 per bar.
        var plan = ClickPlan(bpm: 120, meter: "4/4", countInBars: 2, metronome: false)
        precondition(plan.active && abs(plan.leadSeconds - 4) < 1e-9)
        precondition(plan.countInBeats(remaining: 3.9) == 4 && plan.countInBeats(remaining: 2.1) == 1 && plan.countInBeats(remaining: 1.9) == 4 && plan.countInBeats(remaining: 0.4) == 1 && plan.countInBeats(remaining: 0) == 0)
        plan.meter = "6/8"; plan.countInBars = 1
        precondition(plan.countInBeats(remaining: 1.4) == 6 && plan.countInBeats(remaining: 0.2) == 1 && abs(plan.leadSeconds - 1.5) < 1e-9)
        plan.countInBars = 0
        precondition(plan.countInBeats(remaining: 1) == 0 && plan.leadSeconds == 0 && !plan.active)
        plan.metronome = true; precondition(plan.active)
        print("PASS iOS count-in: 0/1/2/4 bars, lead time and per-bar beat numbers match the Mac")
        print("PASS iOS capture: journal written before audio, mono 24-bit WAV with exact frames, layer saved then journal removed, interruption keeps audio, empty take reported once, a failed library save keeps the journal, and Stop never deadlocks with a buffer in flight.")
    }
}
