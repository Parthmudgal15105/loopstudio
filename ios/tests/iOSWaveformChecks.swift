import Foundation

@main struct iOSWaveformChecks {
    static func main() {
        let silence = WaveformPeaks.reduce(Array(repeating: Float.zero, count: 1000), buckets: 20)
        precondition(silence.count == 20 && silence.allSatisfy { $0 == 0 })
        let sine = (0..<1000).map { Float(sin(Double($0) * .pi * 2 / 10)) }
        let peaks = WaveformPeaks.reduce(sine, buckets: 20)
        precondition(peaks.count == 20 && peaks.allSatisfy { $0 > 0.9 && $0 <= 1 })
        precondition(WaveformPeaks.reduce([], buckets: 7).count == 7)
        print("PASS iOS waveform peaks: buckets, sine and silence")
    }
}
