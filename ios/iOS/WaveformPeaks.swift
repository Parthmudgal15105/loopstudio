import Foundation

enum WaveformPeaks {
    static func reduce(_ samples: [Float], buckets: Int = 200) -> [Float] {
        guard buckets > 0 else { return [] }
        guard !samples.isEmpty else { return Array(repeating: 0, count: buckets) }
        return (0..<buckets).map { bucket in
            let lower = bucket * samples.count / buckets
            let upper = min(samples.count, max(lower + 1, (bucket + 1) * samples.count / buckets))
            return samples[lower..<upper].reduce(Float.zero) { max($0, abs($1)) }
        }
    }
}
