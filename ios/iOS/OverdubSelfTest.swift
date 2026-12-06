#if DEBUG
import Foundation
import AVFoundation
import UIKit

/// Debug-only device check for gate G03: overdubs a known click layer through the real OverdubInput and TakeRecorder,
/// then writes where each click landed in the new take. Launch with -overdubSelfTest; it works in tmp/overdub-selftest and never touches the library.
enum OverdubSelfTest {
    @MainActor static func run(calibrationRoot: URL) async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("overdub-selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var report: [String: Any] = ["started": ISO8601DateFormatter().string(from: Date())]
        // A sleeping screen suspends the app mid-take, so keep it awake for the run.
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: root.appendingPathComponent("result.json"), options: .atomic)
            }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try StudioSession.configure()
            // The route as the idle status line reads it, to compare with the active route calibration saved.
            report["idleRoute"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(CalibrationRunner.signature(session)))) ?? "?"
            try session.setActive(true)
            report["activeRoute"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(CalibrationRunner.signature(session)))) ?? "?"
            let route = CalibrationRunner.signature(session)
            try session.setActive(false)
            guard let calibration = CalibrationStore(root: calibrationRoot).lookup(route) else { report["outcome"] = "no calibration for this route"; return }
            report["offsetMs"] = calibration.offsetMs

            // Twenty of calibration's clicks, 0.5 s apart, as a 24-bit layer like a recorded take.
            let rate = 48000.0, click = CalibrationAnalyzer.reference(sampleRate: rate)
            let seconds = (0..<20).map { 0.5 + 0.5 * Double($0) }
            let total = Int(rate * 11)
            do {
                let out = try AVAudioFile(forWriting: root.appendingPathComponent("clicks.wav"), settings: [AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false],
                    commonFormat: .pcmFormatFloat32, interleaved: false)
                let buffer = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: AVAudioFrameCount(total))!
                buffer.frameLength = AVAudioFrameCount(total)
                let channel = buffer.floatChannelData![0]
                for i in 0..<total { channel[i] = 0 }
                for second in seconds { let start = Int(second * rate); for j in click.indices { channel[start + j] = click[j] } }
                try out.write(from: buffer)
            }

            let store = LibraryStore(root: root)
            let idea = store.newIdea()
            guard store.addRecordedLayer(file: "clicks.wav", source: "Voice", to: idea.id) else { report["outcome"] = "could not add the click layer"; return }
            let input = try OverdubInput(layers: store.ideas[0].layers, root: root, offsetMs: calibration.offsetMs)
            let recorder = TakeRecorder(store: store, sketchID: idea.id, source: "Voice", input: input)
            try recorder.start()
            guard let takeURL = recorder.fileURL else { report["outcome"] = "recording did not start"; return }
            try await Task.sleep(for: .seconds(11.5))
            if let message = recorder.stop() { report["stopMessage"] = message }

            let take = try AVAudioFile(forReading: takeURL)
            let takeRate = take.processingFormat.sampleRate
            let buffer = AVAudioPCMBuffer(pcmFormat: take.processingFormat, frameCapacity: AVAudioFrameCount(take.length))!
            try take.read(into: buffer)
            let captured = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let result = CalibrationAnalyzer.analyze(reference: CalibrationAnalyzer.reference(sampleRate: takeRate),
                scheduledPositions: seconds.map { Int($0 * takeRate) }, captured: captured, sampleRate: takeRate)
            // Lag here is the residual: where a click lands in the new take relative to the same position in the layer.
            let clear = result.clicks.filter { $0.snrDb >= 10 && $0.lagMs.isFinite }.map(\.lagMs).sorted()
            report["clicks"] = result.clicks.map { ["lagMs": $0.lagMs.isFinite ? $0.lagMs : -9999, "snrDb": $0.snrDb.isFinite ? $0.snrDb : -999] }
            report["clearClicks"] = clear.count
            report["takeSeconds"] = Double(captured.count) / takeRate
            if !clear.isEmpty { report["residualMs"] = (clear[(clear.count - 1) / 2] + clear[clear.count / 2]) / 2 }
            report["outcome"] = "ok"
        } catch { report["outcome"] = "failed: \(error.localizedDescription)" }
    }
}
#endif
