import Foundation
import AVFoundation

@main struct iOSLayerChecks {
    static func main() throws {
        func check(_ value: Bool, _ message: String) { precondition(value, message) }
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("voice.wav"))
        try Data([2]).write(to: root.appendingPathComponent("midi.wav"))
        var first = Layer(name: "Voice", file: "voice.wav")
        var midi = Layer(name: "Notes", file: "midi.wav")
        let other = Layer(name: "Missing", file: "missing.wav")
        let unsafe = Layer(name: "Unsafe", file: "../voice.wav")
        check(LayerMix.audible([first, midi, other, unsafe], solo: nil, root: root).map(\.id) == [first.id, midi.id], "audible files")
        first.volume = 2; check(LayerMix.gain(for: first, solo: nil) == 1, "high clamp")
        first.volume = -1; check(LayerMix.gain(for: first, solo: nil) == 0, "low clamp")
        first.volume = 0.4; check(LayerMix.gain(for: first, solo: midi.id) == 0, "solo")
        first.muted = true; check(LayerMix.gain(for: first, solo: first.id) == 0, "mute")
        var loop = Layer(name: "Loop", file: "voice.wav"); loop.looping = true
        let once = Layer(name: "Once", file: "midi.wav")
        let lengths = [loop.id: 8.0, once.id: 3.0]
        check(LayerMix.cycleDuration([loop, once], durations: lengths) == 3, "longest non-looped defines cycle")
        var allLoop = once; allLoop.looping = true
        check(LayerMix.cycleDuration([loop, allLoop], durations: lengths) == 8, "all looped uses longest")
        check(LayerMix.cycleDuration([], durations: [:]) == 0, "empty cycle")
        for interleaved in [false, true] {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 4, channels: 2, interleaved: interleaved)!
            let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2)!
            source.frameLength = 2
            let buffers = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
            for buffer in buffers {
                let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
                for index in 0..<(Int(buffer.mDataByteSize) / 4) { samples[index] = Float(index + 1) }
            }
            for repeating in [false, true] {
                let output = LayerMix.cycleBuffer(source, seconds: 1.25, repeating: repeating)!
                check(output.frameLength == 5, "exact cycle length")
                let channels = interleaved ? 2 : 1
                let values = UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)
                for buffer in values {
                    let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
                    for frame in 0..<5 { for channel in 0..<channels {
                        let expected: Float = frame < 2 || repeating ? Float((frame % 2) * channels + channel + 1) : 0
                        check(samples[frame * channels + channel] == expected, "repeat/pad samples and partial final cycle")
                    } }
                }
            }
            check(LayerMix.cycleBuffer(source, seconds: 0.25, repeating: true)!.frameLength == 1, "long loop trimmed to sketch")
        }
        let store = LibraryStore(root: root)
        let idea = store.newIdea()
        check(store.addRecordedLayer(file: "voice.wav", source: "Voice", to: idea.id), "add")
        check(store.addRecordedLayer(file: "midi.wav", source: "MIDI", to: idea.id), "add midi")
        let take = MIDITake(events: [MIDIMessage(seconds: 0, status: 0x90, data1: 60, data2: 90)], duration: 1, bpm: 120, meter: "4/4", program: 5, soundID: "piano")
        let midiID = store.ideas[0].layers[1].id
        check(store.updateLayer(midiID, in: idea.id) { $0.midi = take }, "midi fixture")
        midi.midi = take
        check(LayerMix.audible([midi], solo: nil, root: root).count == 1, "MIDI WAV")
        let ids = store.ideas[0].layers.map(\.id)
        check(store.updateLayer(ids[0], in: idea.id) { $0.muted = true; $0.volume = 0.25; $0.name = "Renamed" }, "update")
        let saved = try JSONDecoder().decode([Idea].self, from: Data(contentsOf: root.appendingPathComponent("library.json")))
        check(saved[0].layers[1].midi == take, "MIDI preserved")
        check(saved[0].layers[0].muted && saved[0].layers[0].volume == 0.25 && saved[0].layers[0].name == "Renamed", "saved")
        store.removeLayer(ids[0], from: idea.id); store.undoRemoveLayer()
        check(store.ideas[0].layers.map(\.id) == ids, "undo order")
        print("PASS iOS layer mix, persistence, and undo")
    }
}
