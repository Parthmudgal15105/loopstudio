import Foundation

struct OverdubAligner {
    let startHostSeconds: Double
    let sampleRate: Double
    private(set) var aligned = false

    mutating func leadingFramesToDrop(bufferHostSeconds: Double, frameCount: Int) -> Int {
        guard !aligned, frameCount > 0 else { return 0 }
        let frames = Int(((startHostSeconds - bufferHostSeconds) * sampleRate).rounded())
        let drop = min(frameCount, max(0, frames))
        if drop < frameCount { aligned = true }
        return drop
    }
}
