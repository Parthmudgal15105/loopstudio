import Foundation

@main struct IOSOverdubChecks {
    static func main() {
        var middle = OverdubAligner(startHostSeconds: 1.005, sampleRate: 1000)
        let dropped = middle.leadingFramesToDrop(bufferHostSeconds: 1, frameCount: 10)
        precondition(dropped == 5 && 10 - dropped == 5)

        var before = OverdubAligner(startHostSeconds: 2, sampleRate: 1000)
        precondition(before.leadingFramesToDrop(bufferHostSeconds: 1, frameCount: 100) == 100)
        precondition(before.leadingFramesToDrop(bufferHostSeconds: 1.1, frameCount: 100) == 100)
        precondition(before.leadingFramesToDrop(bufferHostSeconds: 1.995, frameCount: 10) == 5)
        precondition(before.leadingFramesToDrop(bufferHostSeconds: 1, frameCount: 10) == 0)

        let rate = 48_000.0
        let offset = 0.009667
        let bufferFrames = 256
        let start = 3.0 * Double(bufferFrames) / rate + offset
        var exact = OverdubAligner(startHostSeconds: start, sampleRate: rate)
        var firstKept: Int?
        for buffer in 0..<8 {
            let drop = exact.leadingFramesToDrop(bufferHostSeconds: Double(buffer * bufferFrames) / rate, frameCount: bufferFrames)
            if drop < bufferFrames && firstKept == nil { firstKept = buffer * bufferFrames + drop }
        }
        let independentlyRoundedOffsetFrames = Int((offset * rate).rounded())
        precondition(firstKept == 3 * bufferFrames + independentlyRoundedOffsetFrames)
        print("PASS iOSOverdubChecks")
    }
}
