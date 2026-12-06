import Foundation
import AVFoundation

@main struct SharedChecks {
    static func main() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures")
        let original = try Data(contentsOf: fixture.appendingPathComponent("idea-library.json"))
        let ideas = try JSONDecoder().decode([Idea].self, from: original)
        let encoded = try JSONEncoder().encode(ideas)
        func canonical(_ data: Data) throws -> Data {
            try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data), options: [.sortedKeys, .fragmentsAllowed])
        }
        let canonicalEncoded = try canonical(encoded)
        let canonicalOriginal = try canonical(original)
        precondition(canonicalEncoded == canonicalOriginal, "Idea JSON changed")
        let oldLayer = Data("{\"id\":\"00000000-0000-0000-0000-000000000001\",\"name\":\"Voice\",\"file\":\"voice.wav\",\"muted\":false,\"volume\":1}".utf8)
        var layer = try JSONDecoder().decode(Layer.self, from: oldLayer)
        precondition(!layer.looping, "Old Layer must decode with loop off")
        let oldShape = try canonical(JSONEncoder().encode(layer)) == canonical(oldLayer)
        precondition(oldShape, "Loop-off encoding must keep the old shape")
        layer.looping = true
        let loopJSON = try JSONEncoder().encode(layer)
        let loopObject = try JSONSerialization.jsonObject(with: loopJSON) as? [String: Any]
        precondition(loopObject?["looping"] as? Bool == true)
        let roundTripLoop = try JSONDecoder().decode(Layer.self, from: loopJSON)
        precondition(roundTripLoop.looping, "Layer loop flag must round-trip")
        let legacy = try JSONDecoder().decode(Idea.self, from: Data(contentsOf: fixture.appendingPathComponent("legacy-idea.json")))
        precondition(legacy.kind == "Idea" && legacy.stage == "Sketch" && legacy.notes.isEmpty && legacy.fixes.isEmpty && legacy.layers.isEmpty && legacy.bpm == 90 && legacy.meter == "4/4" && legacy.bars == 2)
        precondition(abs(legacy.created.timeIntervalSinceNow) < 10)
        var parser = MIDIStreamParser()
        let parsed = parser.feed([0x90, 60, 100, 64, 90, 0xf8, 67, 80])
        precondition(parsed.count == 3 && parsed[1].0 == 0x90 && parsed[1].1 == 64 && parsed[2].1 == 67)
        let take = try XCTake(ideas)
        let output = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!).appendingPathComponent("take.mid")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try take.write(to: output)
        let writtenMIDI = try Data(contentsOf: output)
        let fixtureMIDI = try Data(contentsOf: fixture.appendingPathComponent("midi-take.mid"))
        precondition(writtenMIDI == fixtureMIDI, "MIDI bytes changed")
        let removed = try JSONDecoder().decode(RemovedLayer.self, from: Data(contentsOf: fixture.appendingPathComponent("removed-layer.json")))
        precondition(removed.projectID == ideas[0].id && removed.index == 0 && removed.layer.id == ideas[0].layers[0].id)
        let golden = try String(contentsOf: fixture.appendingPathComponent("music-math-golden.txt"), encoding: .utf8).split(separator: "\n")
        let scratch = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        for line in golden {
            let fields = line.split(separator: " ").map(String.init)
            if fields[0] == "T" {
                let components = line.dropFirst(2).split(separator: "]", maxSplits: 1)
                let taps = components[0].dropFirst().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                let expected = Double(components[1].trimmingCharacters(in: .whitespaces))!
                if taps.count >= 3 { precondition(MusicMath.tapMedian(taps: taps) == expected, "Tap median changed: \(line)") }
                else if taps.count < 2 { precondition(expected == -1) }
            }
            if fields[0] == "M" {
                let bpm = Double(fields[1])!, meter = fields[2], remaining = Double(fields[3])!, countIn = fields[4] == "true"
                let beat = MusicMath.beatSeconds(bpm: bpm), parts = MusicMath.meterParts(meter: meter)
                precondition(beat == Double(fields[5])! && MusicMath.barSeconds(beatSeconds: beat, meterParts: parts) == Double(fields[6])! && MusicMath.countInBeats(countIn: countIn, remaining: remaining, beatSeconds: beat, meterParts: parts) == Int(fields[7])!, "Music math changed: \(line)")
            }
        }
        for (name, declared, expectedFile) in [("take-valid.wav", UInt64(17640), "take-valid.wav"), ("take-truncated.wav", UInt64(0), "recovered-take.wav")] {
            let source = scratch.appendingPathComponent(name)
            try FileManager.default.copyItem(at: fixture.appendingPathComponent(name), to: source)
            let layout = try TakeRepair.layout(source)
            precondition(layout.sizeField == 4092 && layout.audio == 4096 && layout.declared == declared && layout.available == 17640 && layout.frameBytes == 4, "WAV layout changed")
            let result = try TakeRepair.recover(source, as: "recovered-take")
            precondition(result.file.lastPathComponent == expectedFile && result.frames == 4410 && result.rate == 44100, "WAV recovery changed")
            if name == "take-truncated.wav" {
                let same = try TakeRepair.same(source, layout.audio, result.file, frames: 4410, frameBytes: 4)
                precondition(same, "WAV contents changed")
                let again = try TakeRepair.recover(source, as: "recovered-take")
                precondition(again.file == result.file, "WAV recovery is not idempotent")
            }
        }
        print("PASS: shared Idea/Layer/RemovedLayer JSON round-trips to the golden fixture, legacy ideas decode with defaults, MIDI parsing holds, MIDITake.write matches the golden .mid byte-for-byte, and music math and WAV recovery match pre-extraction fixtures.")
    }
    static func XCTake(_ ideas: [Idea]) throws -> MIDITake {
        guard let take = ideas.first?.layers.first?.midi else { throw NSError(domain: "SharedChecks", code: 1) }
        return take
    }
}
