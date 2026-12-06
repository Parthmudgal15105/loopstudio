import Foundation
import Accelerate

struct RouteSignature: Codable, Hashable {
    struct Port: Codable, Hashable { let type: String; let uid: String }
    let inputs: [Port]
    let outputs: [Port]
    let sampleRate: Double
    let ioBufferDuration: Double
    /// Session mode (input processing differs by mode). Calibrations saved before this field decode as nil and match no current route.
    var mode: String? = nil

    // The IO buffer duration is kept for diagnosis but not compared: in default mode an iPhone 15 moved it from 21.3 ms once the engine
    // started, which failed every calibration as a "route change". Host-time scheduling makes the measured lag independent of it.
    static func == (a: RouteSignature, b: RouteSignature) -> Bool {
        a.inputs == b.inputs && a.outputs == b.outputs && a.sampleRate == b.sampleRate && a.mode == b.mode
    }
    func hash(into hasher: inout Hasher) { hasher.combine(inputs); hasher.combine(outputs); hasher.combine(sampleRate); hasher.combine(mode) }
}

struct Calibration: Codable {
    let offsetMs: Double
    let measuredAt: Date
    let clicksAccepted: Int
    let spreadMs: Double
}

enum CalibrationAnalyzer {
    struct Click { let lagMs: Double; let snrDb: Double; let peakQuality: Double }
    enum Verdict { case accepted(offsetMs: Double, clicksAccepted: Int, spreadMs: Double); case rejected(String) }
    struct Result { let clicks: [Click]; let verdict: Verdict }

    static func reference(sampleRate: Double) -> [Float] {
        let count = max(2, Int(sampleRate * 0.005))
        let denominator = Double(count - 1)
        return (0..<count).map { (i: Int) -> Float in
            let x = Double(i)
            let window: Double = 0.5 - 0.5 * cos(2.0 * Double.pi * x / denominator)
            let tone: Double = sin(2.0 * Double.pi * 2000.0 * x / sampleRate)
            return Float(0.8 * window * tone)
        }
    }

    private static func energy(_ samples: ArraySlice<Float>, rate: Double) -> Double {
        let c = 2 * cos(2 * .pi * 2000 / rate)
        var a = 0.0, b = 0.0
        for sample in samples { let next = Double(sample) + c * a - b; b = a; a = next }
        return max(0, a * a + b * b - c * a * b)
    }

    static func analyze(reference: [Float], scheduledPositions: [Int], captured: [Float], sampleRate: Double) -> Result {
        guard sampleRate > 0, !reference.isEmpty, captured.count >= reference.count, scheduledPositions.count == 20 else {
            return Result(clicks: [], verdict: .rejected("too quiet: incomplete calibration capture"))
        }
        let burst = max(2, Int(sampleRate * 0.005))
        let noise = stride(from: 0, through: captured.count - burst, by: burst).map { energy(captured[$0..<($0 + burst)], rate: sampleRate) }.sorted()
        let background = max(noise[noise.count / 2], 1e-20)
        let search = Int(sampleRate * 0.25)
        let exclusion = Int(sampleRate * 0.003)
        var clicks: [Click] = []
        for expected in scheduledPositions {
            let lo = max(0, expected - search), hi = min(captured.count - reference.count, expected + search)
            guard lo <= hi else { clicks.append(Click(lagMs: .nan, snrDb: -.infinity, peakQuality: 0)); continue }
            var best = -1.0, bestPosition = lo
            var scores: [(Int, Double)] = []
            captured.withUnsafeBufferPointer { rec in
                reference.withUnsafeBufferPointer { ref in
                    for position in lo...hi {
                        var dot: Float = 0
                        vDSP_dotpr(rec.baseAddress!.advanced(by: position), 1, ref.baseAddress!, 1, &dot, vDSP_Length(reference.count))
                        let score = abs(Double(dot)); scores.append((position, score))
                        if score > best { best = score; bestPosition = position }
                    }
                }
            }
            let second = scores.filter { abs($0.0 - bestPosition) > exclusion }.map(\.1).max() ?? 0
            let signal = bestPosition + burst <= captured.count ? energy(captured[bestPosition..<(bestPosition + burst)], rate: sampleRate) : 0
            clicks.append(Click(lagMs: Double(bestPosition - expected) * 1000 / sampleRate,
                                snrDb: 10 * log10(max(signal, 1e-20) / background),
                                peakQuality: best / max(second, 1e-6)))
        }
        let clear = clicks.filter { $0.snrDb >= 10 && $0.lagMs.isFinite }
        guard clear.count >= 16 else { return Result(clicks: clicks, verdict: .rejected("too quiet: fewer than 16 of 20 clicks reached 10 dB SNR")) }
        // A noise burst can pass the SNR bar at a wild lag (seen on device: one click at 106 ms among 18 at 9.2–9.9 ms),
        // so judge consistency on the clicks that agree with the median rather than letting one stray click fail the run.
        func middle(_ values: [Double]) -> Double { let v = values.sorted(); return (v[(v.count - 1) / 2] + v[v.count / 2]) / 2 }
        let center = middle(clear.map(\.lagMs))
        let accepted = clear.filter { abs($0.lagMs - center) <= 1 }
        guard accepted.count >= 16 else { return Result(clicks: clicks, verdict: .rejected("inconsistent: fewer than 16 of 20 clicks agree within 2 ms")) }
        let lags = accepted.map(\.lagMs).sorted()
        let spread = lags.last! - lags.first!
        let median = middle(lags)
        guard (0...250).contains(median) else { return Result(clicks: clicks, verdict: .rejected("implausible: median lag is outside 0–250 ms")) }
        return Result(clicks: clicks, verdict: .accepted(offsetMs: median, clicksAccepted: accepted.count, spreadMs: spread))
    }
}

final class CalibrationStore {
    private struct Entry: Codable { let route: RouteSignature; let calibration: Calibration }
    let root: URL
    private let url: URL
    init(root: URL) { self.root = root; url = root.appendingPathComponent("calibration.json") }
    func lookup(_ route: RouteSignature) -> Calibration? {
        guard let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return nil }
        return entries.first { $0.route == route }?.calibration
    }
    func removeAll() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    func save(_ calibration: Calibration, for route: RouteSignature) throws {
        var entries: [Entry] = []
        if FileManager.default.fileExists(atPath: url.path) {
            entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        }
        entries.removeAll { $0.route == route }
        entries.append(Entry(route: route, calibration: calibration))
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }
}
