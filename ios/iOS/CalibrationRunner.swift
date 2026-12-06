import Foundation
import AVFoundation

final class CalibrationRunner {
    private final class Capture {
        let lock = NSLock()
        var chunks: [(UInt64, [Float])] = []
        func add(_ time: AVAudioTime, _ buffer: AVAudioPCMBuffer) {
            guard time.isHostTimeValid, let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            lock.lock(); chunks.append((time.hostTime, samples)); lock.unlock()
        }
        func snapshot() -> [(UInt64, [Float])] { lock.lock(); defer { lock.unlock() }; return chunks }
    }

    static func signature(_ session: AVAudioSession = .sharedInstance()) -> RouteSignature {
        #if DEBUG
        if UITestMode.enabled { return UITestMode.route }
        #endif
        let route = session.currentRoute
        // While the session is inactive an iPhone reports no input in the current route; use the input the session will record from.
        let inputs = route.inputs.isEmpty ? [session.preferredInput ?? session.availableInputs?.first].compactMap { $0 } : route.inputs
        return RouteSignature(inputs: inputs.map { .init(type: $0.portType.rawValue, uid: $0.uid) },
                              outputs: route.outputs.map { .init(type: $0.portType.rawValue, uid: $0.uid) },
                              sampleRate: session.sampleRate, ioBufferDuration: session.ioBufferDuration, mode: session.mode.rawValue)
    }

    static func isBluetooth(_ route: RouteSignature) -> Bool {
        route.outputs.contains { $0.type.localizedCaseInsensitiveContains("bluetooth") }
    }

    @MainActor static func run(store: CalibrationStore) async throws -> Calibration {
        // The last attempt's outcome and per-click measurements, so a failed calibration can be diagnosed from the device.
        var report: [String: Any] = ["started": ISO8601DateFormatter().string(from: Date())]
        defer {
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: store.root.appendingPathComponent("calibration-last-run.json"), options: .atomic)
            }
        }
        do { return try await measure(store: store, report: &report) }
        catch { report["outcome"] = "failed: \(error.localizedDescription)"; throw error }
    }

    @MainActor private static func measure(store: CalibrationStore, report: inout [String: Any]) async throws -> Calibration {
        let session = AVAudioSession.sharedInstance()
        try StudioSession.configure()
        try session.setActive(true)
        defer { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        let route = signature(session)
        report["route"] = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(route))) ?? "?"
        guard !isBluetooth(route) else { throw failure("Bluetooth adds unpredictable delay. Overdubs need wired or built-in audio.") }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), capture = Capture()
        engine.attach(player)
        let rate = session.sampleRate
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { throw failure("Audio format unavailable.") }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        let input = engine.inputNode, inputFormat = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, time in capture.add(time, buffer) }
        var interrupted = false
        let observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { _ in interrupted = true }
        defer { NotificationCenter.default.removeObserver(observer); input.removeTap(onBus: 0); player.stop(); engine.stop() }
        let click = CalibrationAnalyzer.reference(sampleRate: rate)
        let spacing = Int(rate * 0.5), total = spacing * 20
        var reference = [Float](repeating: 0, count: total)
        for index in 0..<20 { reference.replaceSubrange(index * spacing..<(index * spacing + click.count), with: click) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)), let channel = buffer.floatChannelData?[0] else { throw failure("Audio buffer unavailable.") }
        buffer.frameLength = AVAudioFrameCount(total)
        reference.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: total) }
        try engine.start()
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        let startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.25)
        player.play(at: AVAudioTime(hostTime: startHost))
        try await Task.sleep(for: .seconds(11.25))
        guard !interrupted, signature(session) == route else { throw failure("Audio route changed or calibration was interrupted. Retry.") }
        let chunks = capture.snapshot()
        report["chunks"] = chunks.count
        report["inputRate"] = inputFormat.sampleRate
        report["chunkFrames"] = Array(Set(chunks.map { $0.1.count })).sorted()
        guard let firstHost = chunks.first?.0, chunks.count > 1 else { throw failure("too quiet: no input was captured") }
        var recorded: [Float] = []
        for (index, chunk) in chunks.enumerated() {
            if index > 0 {
                let previous = chunks[index - 1]
                let elapsed = Double(chunk.0 - previous.0) / Double(AVAudioTime.hostTime(forSeconds: 1))
                if abs(elapsed - Double(previous.1.count) / inputFormat.sampleRate) > 0.001 { report["gapAtChunk"] = index; report["gapSeconds"] = elapsed - Double(previous.1.count) / inputFormat.sampleRate }
                guard abs(elapsed - Double(previous.1.count) / inputFormat.sampleRate) <= 0.001 else { throw failure("Capture gap detected. Retry calibration.") }
            }
            recorded.append(contentsOf: chunk.1)
        }
        let hostTicksPerSecond = Double(AVAudioTime.hostTime(forSeconds: 1))
        let startOffsetSeconds: Double = (Double(startHost) - Double(firstHost)) / hostTicksPerSecond
        let sampleRate: Double = inputFormat.sampleRate
        let positions: [Int] = (0..<20).map { (index: Int) -> Int in
            let seconds: Double = Double(index) * 0.5 + startOffsetSeconds
            return Int(seconds * sampleRate)
        }
        let result = CalibrationAnalyzer.analyze(reference: click, scheduledPositions: positions, captured: recorded, sampleRate: inputFormat.sampleRate)
        report["clicks"] = result.clicks.map { ["lagMs": $0.lagMs.isFinite ? $0.lagMs : -1, "snrDb": $0.snrDb.isFinite ? $0.snrDb : -999, "quality": $0.peakQuality] }
        report["positions"] = positions
        report["capturedFrames"] = recorded.count
        switch result.verdict {
        case let .rejected(reason): throw failure(reason)
        case let .accepted(offset, count, spread):
            let calibration = Calibration(offsetMs: offset, measuredAt: Date(), clicksAccepted: count, spreadMs: spread)
            guard signature(session) == route else { throw failure("Audio route changed. Retry calibration.") }
            try store.save(calibration, for: route)
            report["outcome"] = "accepted \(offset) ms"
            guard store.lookup(route) != nil else { throw failure("Calibration could not be verified after saving.") }
            return calibration
        }
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "LoopStudioCalibration", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
