import Foundation
import AVFoundation

enum LayerMix {
    static func cycleDuration(_ layers: [Layer], durations: [UUID: Double]) -> Double {
        let once = layers.filter { !$0.looping }.compactMap { durations[$0.id] }.max()
        return once ?? layers.compactMap { durations[$0.id] }.max() ?? 0
    }

    static func cycleBuffer(_ source: AVAudioPCMBuffer, seconds: Double, repeating: Bool) -> AVAudioPCMBuffer? {
        let frames = (seconds * source.format.sampleRate).rounded()
        guard seconds.isFinite, frames > 0, frames <= Double(UInt32.max), source.frameLength > 0 else { return nil }
        if AVAudioFrameCount(frames) == source.frameLength { return source }
        guard let output = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        output.frameLength = output.frameCapacity
        let inputs = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let outputs = UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)
        let frameBytes = Int(source.format.streamDescription.pointee.mBytesPerFrame)
        for index in outputs.indices {
            guard let target = outputs[index].mData, let input = inputs[index].mData else { return nil }
            memset(target, 0, Int(outputs[index].mDataByteSize))
            var offset = 0
            repeat {
                let count = min(Int(source.frameLength), Int(output.frameLength) - offset)
                memcpy(target.advanced(by: offset * frameBytes), input, count * frameBytes)
                offset += count
            } while repeating && offset < Int(output.frameLength)
        }
        return output
    }

    static func gain(for layer: Layer, solo: UUID?) -> Float {
        guard !layer.muted, solo == nil || solo == layer.id else { return 0 }
        return layer.volume.isFinite ? min(1, max(0, layer.volume)) : 0
    }

    static func audible(_ layers: [Layer], solo: UUID?, root: URL) -> [Layer] {
        layers.filter { layer in
            let name = layer.file
            guard !name.isEmpty, name.lowercased().hasSuffix(".wav"),
                  URL(fileURLWithPath: name).lastPathComponent == name,
                  !name.contains(".."), !name.contains("/"), !name.contains("\\") else { return false }
            let url = root.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { return false }
            return (values.fileSize ?? 0) > 0
        }
    }
}
