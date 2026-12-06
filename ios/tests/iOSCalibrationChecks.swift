import Foundation

@main struct CalibrationChecks {
    static func main() throws {
        let rate = 48000.0, click = CalibrationAnalyzer.reference(sampleRate: rate)
        let positions = (0..<20).map { $0 * 24000 + 12000 }
        func capture(_ delays: [Int], amplitude: Float) -> [Float] {
            var samples = (0..<510000).map { Float(($0 * 71 % 101) - 50) * 0.000001 }
            for i in 0..<20 {
                for j in click.indices { samples[positions[i] + delays[i] + j] += click[j] * amplitude }
            }
            return samples
        }
        let clean = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions,
            captured: capture(Array(repeating: 464, count: 20), amplitude: 1), sampleRate: rate)
        guard case let .accepted(offset, count, _) = clean.verdict, abs(offset - 9.667) < 0.05, count == 20 else { fatalError("clean capture") }
        let quiet = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions,
            captured: capture(Array(repeating: 464, count: 20), amplitude: 0), sampleRate: rate)
        guard case let .rejected(reason) = quiet.verdict, reason.contains("too quiet") else { fatalError("quiet capture") }
        let jitter = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions,
            captured: capture((0..<20).map { $0.isMultiple(of: 2) ? 464 : 640 }, amplitude: 1), sampleRate: rate)
        guard case let .rejected(reason) = jitter.verdict, reason.contains("inconsistent") else { fatalError("jitter capture") }
        // As measured on an iPhone 15: two stray clicks (one at 106 ms) must not fail an otherwise consistent run, but five must.
        let stray = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions,
            captured: capture((0..<20).map { $0 == 12 ? 5088 : $0 == 13 ? 2000 : 464 }, amplitude: 1), sampleRate: rate)
        guard case let .accepted(strayOffset, strayCount, _) = stray.verdict, abs(strayOffset - 9.667) < 0.05, strayCount == 18 else { fatalError("stray clicks") }
        let scattered = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions,
            captured: capture((0..<20).map { $0 < 5 ? 2000 + $0 * 400 : 464 }, amplitude: 1), sampleRate: rate)
        guard case let .rejected(reason) = scattered.verdict, reason.contains("inconsistent") else { fatalError("scattered clicks") }
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let route = RouteSignature(inputs: [.init(type: "mic", uid: "in")], outputs: [.init(type: "speaker", uid: "out")], sampleRate: rate, ioBufferDuration: 0.023)
        let store = CalibrationStore(root: root)
        let saved = Calibration(offsetMs: offset, measuredAt: Date(), clicksAccepted: count, spreadMs: 0)
        try store.save(saved, for: route)
        guard let read = CalibrationStore(root: root).lookup(route), read.offsetMs == offset,
              store.lookup(RouteSignature(inputs: route.inputs, outputs: route.outputs, sampleRate: 44100, ioBufferDuration: route.ioBufferDuration)) == nil,
              store.lookup(RouteSignature(inputs: route.inputs, outputs: [.init(type: "speaker", uid: "other")], sampleRate: rate, ioBufferDuration: route.ioBufferDuration)) == nil else { fatalError("route lookup") }
        // A calibration made in another session mode (or saved before the mode was recorded) must not be reused, and an old file must still accept new saves.
        let defaultMode = RouteSignature(inputs: route.inputs, outputs: route.outputs, sampleRate: rate, ioBufferDuration: route.ioBufferDuration, mode: "AVAudioSessionModeDefault")
        guard store.lookup(defaultMode) == nil else { fatalError("mode must be part of the route") }
        try store.save(saved, for: defaultMode)
        guard store.lookup(defaultMode) != nil, store.lookup(route) != nil else { fatalError("old and new entries coexist") }
        let resized = RouteSignature(inputs: route.inputs, outputs: route.outputs, sampleRate: rate, ioBufferDuration: 0.0213, mode: defaultMode.mode)
        guard store.lookup(resized) != nil else { fatalError("an IO buffer change alone must not invalidate calibration") }
        print("PASS iOS calibration checks")
    }
}
