import Foundation
import AVFoundation

actor WaveformCache {
    static let shared = WaveformCache()
    private struct Entry: Codable { let size: Int64; let modified: TimeInterval; let peaks: [Float] }
    private var memory: [String: Entry] = [:]

    func peaks(file: String, root: URL) -> [Float] {
        let url = root.appendingPathComponent(file)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              let date = attributes[.modificationDate] as? Date else { return [] }
        let length = size.int64Value
        let modified = date.timeIntervalSince1970
        if let entry = memory[file], entry.size == length && entry.modified == modified { return entry.peaks }
        #if DEBUG
        let directory = UITestMode.enabled ? UITestMode.waveformRoot : FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Waveforms", isDirectory: true)
        #else
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Waveforms", isDirectory: true)
        #endif
        let cacheURL = directory.appendingPathComponent(file + ".json")
        if let data = try? Data(contentsOf: cacheURL), let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.size == length && entry.modified == modified {
            memory[file] = entry; return entry.peaks
        }
        guard let audio = try? AVAudioFile(forReading: url) else { return [] }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: audio.processingFormat.sampleRate, channels: audio.processingFormat.channelCount, interleaved: false)!
        var peaks = [Float](repeating: 0, count: 200)
        let total = max(1, Int(audio.length))
        var read = 0
        while read < total {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { break }
            do { try audio.read(into: buffer) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            for index in 0..<count {
                let bucket = min(199, (read + index) * 200 / total)
                peaks[bucket] = max(peaks[bucket], abs(channels[0][index]))
            }
            read += count
        }
        let entry = Entry(size: length, modified: modified, peaks: peaks)
        memory[file] = entry
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entry) { try? data.write(to: cacheURL, options: .atomic) }
        return peaks
    }
}
