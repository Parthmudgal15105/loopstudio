import Foundation
import AVFoundation

/// Files export (WAV stems, `.mid` for MIDI layers, Read me, sound credits) and audio import, kept apart from the UI so it can be tested on temporary folders.
enum SketchTransfer {
    struct Failure: LocalizedError { let errorDescription: String? }

    /// Exports are staged here and handed to Files; anything left from an interrupted export is removed on the next one.
    static func stagingRoot(_ base: URL = FileManager.default.temporaryDirectory) -> URL { base.appendingPathComponent("LoopStudio Export", isDirectory: true) }

    /// Length of the longest layer, which every stem is padded or looped to (as on the Mac).
    static func length(of idea: Idea, root: URL) -> Double {
        idea.layers.compactMap { layer in
            (try? AVAudioFile(forReading: root.appendingPathComponent(layer.file))).map { Double($0.length) / $0.processingFormat.sampleRate }
        }.max() ?? 0
    }

    /// Writes the export package into a fresh staging folder named after the sketch. On failure nothing is left behind.
    /// Folder name for an export: the sketch title plus the time, so exporting a sketch again never collides with an earlier copy in Files.
    static func folderName(_ title: String, at date: Date = Date()) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return StemWriter.safeName(title, fallback: "LoopStudio Sketch") + " " + format.string(from: date)
    }

    static func stage(_ idea: Idea, root: URL, looping: Bool, credits: String, base: URL = FileManager.default.temporaryDirectory, date: Date = Date()) throws -> URL {
        guard !idea.layers.isEmpty else { throw Failure(errorDescription: "This sketch has no layers to export.") }
        let missing = idea.layers.filter { !FileManager.default.fileExists(atPath: root.appendingPathComponent($0.file).path) }
        if let first = missing.first { throw Failure(errorDescription: "The audio for “\(first.name)” is missing, so the sketch cannot be exported.") }
        let seconds = length(of: idea, root: root)
        guard seconds > 0 else { throw Failure(errorDescription: "The layers in this sketch could not be read.") }
        let staging = stagingRoot(base)
        try? FileManager.default.removeItem(at: staging)
        let folder = staging.appendingPathComponent(folderName(idea.title, at: date), isDirectory: true)
        do {
            let creditsFile = staging.appendingPathComponent("Sound Credits.md")
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try credits.write(to: creditsFile, atomically: true, encoding: .utf8)
            try StemWriter.exportTo(folder, idea: idea, root: root, seconds: seconds, looping: looping, credits: { creditsFile })
            try FileManager.default.removeItem(at: creditsFile)
            return folder
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    static func discardStaging(base: URL = FileManager.default.temporaryDirectory) { try? FileManager.default.removeItem(at: stagingRoot(base)) }

    /// Copies an audio file chosen in Files into the library. The original is only read; the copy is checked before it is used.
    static func importAudio(from source: URL, into root: URL) throws -> (file: String, name: String) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "wav" : source.pathExtension.lowercased()
        let file = UUID().uuidString + "." + ext
        let destination = root.appendingPathComponent(file)
        var coordination: NSError?
        var copyError: Error?
        // Coordinated so files that live in iCloud Drive or another provider are downloaded before reading.
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordination) { readable in
            do { try FileManager.default.copyItem(at: readable, to: destination) } catch { copyError = error }
        }
        if let error = coordination ?? copyError {
            try? FileManager.default.removeItem(at: destination)
            throw Failure(errorDescription: "Could not import “\(source.lastPathComponent)”: \(error.localizedDescription)")
        }
        do {
            let audio = try AVAudioFile(forReading: destination)
            guard audio.length > 0 else { throw Failure(errorDescription: "it contains no audio") }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            let reason = (error as? Failure)?.errorDescription ?? "it is not a supported audio file"
            throw Failure(errorDescription: "Could not import “\(source.lastPathComponent)”: \(reason).")
        }
        let name = source.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return (file, name.isEmpty ? "Imported audio" : String(name.prefix(60)))
    }

    /// Credits for the two sound banks the iOS app bundles, with the MuseScore General MIT notice it requires.
    static func credits(museScoreLicense: String?) -> String {
        """
        # Sound credits

        - Warm Upright: Upright Piano KW by FreePats — CC0 1.0 (public domain dedication).
        - Electric Piano, Acoustic Guitar, Clean Guitar, Warm Bass, Strings, Soft Pad: MuseScore General — MIT License.

        ## MuseScore General license

        \(museScoreLicense ?? "See https://musescore.org for the MuseScore General license.")
        """
    }
}
