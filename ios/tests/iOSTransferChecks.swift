import Foundation
import AVFoundation

@main struct IOSTransferChecks {
    static func main() throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        let fm = FileManager.default
        func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws { if try !value() { fatalError(message) } }
        func fresh(_ name: String) throws -> URL { let url = base.appendingPathComponent(name, isDirectory: true); try fm.createDirectory(at: url, withIntermediateDirectories: true); return url }
        func tone(_ url: URL, seconds: Double, channels: AVAudioChannelCount) throws {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: channels)!
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
            let frames = AVAudioFrameCount(seconds * 48000)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for channel in 0..<Int(channels) { for index in 0..<Int(frames) { buffer.floatChannelData![channel][index] = Float(0.25 * sin(2 * Double.pi * 440 * Double(index) / 48000)) } }
            try file.write(from: buffer)
        }
        func frames(_ url: URL) throws -> AVAudioFramePosition { try AVAudioFile(forReading: url).length }
        func snapshot(_ root: URL) throws -> [String: Data] {
            Dictionary(uniqueKeysWithValues: try fm.contentsOfDirectory(atPath: root.path).sorted().map { ($0, try Data(contentsOf: root.appendingPathComponent($0))) })
        }

        // A two-layer sketch: a 1 s voice take and a 0.5 s MIDI layer, both called by colliding/unsafe names.
        let root = try fresh("library")
        let store = LibraryStore(root: root)
        var idea = store.newIdea()
        _ = store.renameIdea(idea.id, name: "Song/Idea: one")
        try tone(root.appendingPathComponent("voice.wav"), seconds: 1, channels: 1)
        try tone(root.appendingPathComponent("keys.wav"), seconds: 0.5, channels: 2)
        try check(store.addRecordedLayer(file: "voice.wav", source: "Voice", to: idea.id), "voice layer")
        let take = MIDITake(events: [.init(seconds: 0.1, status: 0x90, data1: 60, data2: 90), .init(seconds: 0.3, status: 0x80, data1: 60, data2: 0)], duration: 0.5, bpm: 90, meter: "4/4", program: 0, soundID: "upright")
        try check(store.addMIDILayer(file: "keys.wav", name: "Voice", take: take, to: idea.id), "MIDI layer")
        idea = store.ideas[0]
        try check(SketchTransfer.length(of: idea, root: root) == 1, "export length is the longest layer")

        // Export: equal-length WAV stems, the .mid beside the MIDI layer's WAV, Read me and credits; staging holds only the package.
        let staging = try fresh("staging")
        let when = Date(timeIntervalSince1970: 1_793_500_000)
        let folder = try SketchTransfer.stage(idea, root: root, looping: false, credits: SketchTransfer.credits(museScoreLicense: "MIT test notice"), base: staging, date: when)
        try check(folder.lastPathComponent == SketchTransfer.folderName("Song/Idea: one", at: when) && folder.lastPathComponent.hasPrefix("Song-Idea- one 20"), "safe, timestamped folder name: \(folder.lastPathComponent)")
        try check(SketchTransfer.folderName("Song", at: when) != SketchTransfer.folderName("Song", at: when.addingTimeInterval(1)), "exports a second apart get different folders")
        let names = Set(try fm.contentsOfDirectory(atPath: folder.path))
        try check(names == ["01 Voice.wav", "02 Voice.wav", "02 Voice.mid", "Read me.txt", "Sound Credits.md"], "export contents: \(names)")
        try check(try frames(folder.appendingPathComponent("01 Voice.wav")) == 48000 && (try frames(folder.appendingPathComponent("02 Voice.wav"))) == 48000, "stems padded to equal length")
        try check((try Data(contentsOf: folder.appendingPathComponent("02 Voice.mid"))).starts(with: Data("MThd".utf8)), "Standard MIDI File")
        try check((try String(contentsOf: folder.appendingPathComponent("Sound Credits.md"), encoding: .utf8)).contains("MIT test notice"), "credits include the MuseScore notice")
        try check(try fm.contentsOfDirectory(atPath: SketchTransfer.stagingRoot(staging).path) == [folder.lastPathComponent], "staging holds only the package")
        // A new export replaces whatever an interrupted one left behind.
        try Data("stale".utf8).write(to: SketchTransfer.stagingRoot(staging).appendingPathComponent("stale.tmp"))
        _ = try SketchTransfer.stage(idea, root: root, looping: false, credits: "", base: staging)
        try check(!fm.fileExists(atPath: SketchTransfer.stagingRoot(staging).appendingPathComponent("stale.tmp").path), "stale staging cleared")
        let looped = try SketchTransfer.stage(idea, root: root, looping: true, credits: "", base: staging)
        try check(try frames(looped.appendingPathComponent("02 Voice.wav")) == 48000, "looped stem fills the length")
        SketchTransfer.discardStaging(base: staging)
        try check(!fm.fileExists(atPath: SketchTransfer.stagingRoot(staging).path), "staging discarded")

        // Write failure (read-only destination): an error, nothing left behind, the sketch untouched.
        let before = try snapshot(root)
        let locked = try fresh("locked")
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        do { _ = try SketchTransfer.stage(idea, root: root, looping: false, credits: "", base: locked); fatalError("export into a read-only folder succeeded") } catch {}
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
        try check(try fm.contentsOfDirectory(atPath: locked.path).isEmpty, "failed export leaves nothing")
        try check(try snapshot(root) == before, "failed export leaves the library unchanged")

        // Missing audio and an empty sketch are reported, not exported.
        var broken = idea; broken.layers[0].file = "gone.wav"
        do { _ = try SketchTransfer.stage(broken, root: root, looping: false, credits: "", base: staging); fatalError("missing audio exported") } catch { try check(error.localizedDescription.contains("missing"), "missing audio message") }
        do { _ = try SketchTransfer.stage(store.newIdea(), root: root, looping: false, credits: "", base: staging); fatalError("empty sketch exported") } catch {}
        try check(!fm.fileExists(atPath: SketchTransfer.stagingRoot(staging).path), "failed exports leave no staging")

        // Round trip: import the exported stem back as a layer; the original in "Files" is unchanged and the layer reopens and plays the same audio.
        let files = try fresh("files")
        let exported = try SketchTransfer.stage(idea, root: root, looping: false, credits: "", base: files)
        let stem = exported.appendingPathComponent("01 Voice.wav")
        let original = try Data(contentsOf: stem)
        let imported = try SketchTransfer.importAudio(from: stem, into: root)
        try check(imported.name == "01 Voice" && imported.file.hasSuffix(".wav") && imported.file != "01 Voice.wav", "imported name and unique file")
        try check(store.addImportedLayer(file: imported.file, name: imported.name, to: idea.id), "imported layer saved")
        try check(try Data(contentsOf: stem) == original, "original file untouched")
        let reopened = LibraryStore(root: root).ideas.first { $0.id == idea.id }!
        try check(reopened.layers.count == 3 && reopened.layers[2].name == "01 Voice" && reopened.layers[2].midi == nil, "imported layer persists")
        try check(try frames(root.appendingPathComponent(reopened.layers[2].file)) == 48000, "imported audio plays the exported length")
        // Importing the same file twice gives two independent copies.
        let again = try SketchTransfer.importAudio(from: stem, into: root)
        try check(again.file != imported.file, "duplicate import gets its own file")
        try fm.removeItem(at: root.appendingPathComponent(again.file))

        // Corrupt and missing files are refused without leaving copies or touching the library.
        let settled = try snapshot(root)
        let junk = files.appendingPathComponent("broken.wav")
        try Data(repeating: 7, count: 4096).write(to: junk)
        do { _ = try SketchTransfer.importAudio(from: junk, into: root); fatalError("corrupt audio imported") } catch { try check(error.localizedDescription.contains("broken.wav"), "corrupt file named") }
        do { _ = try SketchTransfer.importAudio(from: files.appendingPathComponent("absent.wav"), into: root); fatalError("missing file imported") } catch {}
        try check(try snapshot(root) == settled, "refused imports leave the library unchanged")

        // If the library cannot be saved, the sketch keeps its previous layers.
        let unsaved = try fresh("unsaved")
        let unsavedStore = LibraryStore(root: unsaved)
        let target = unsavedStore.newIdea()
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: unsaved.path)
        let saved = unsavedStore.addImportedLayer(file: "x.wav", name: "x", to: target.id)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unsaved.path)
        try check(!saved && unsavedStore.ideas[0].layers.isEmpty, "failed save rolls back the layer")
        print("PASS iOS Files transfer: equal-length WAV stems with .mid, Read me and credits; safe and duplicate names; stale and failed exports cleaned up; missing audio and empty sketches refused; export → import round trip persists and plays; corrupt and missing imports refused; failed saves roll back.")
    }
}
