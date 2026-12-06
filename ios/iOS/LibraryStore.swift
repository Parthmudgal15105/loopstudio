import Foundation
import AVFoundation

final class LibraryStore {
    let root: URL
    private(set) var ideas: [Idea] = []
    private(set) var removedLayers: [RemovedLayer] = []
    private(set) var libraryFile = "library.json"
    private(set) var messages: [String] = []

    init(root: URL? = nil) {
        if let root { self.root = root }
        else {
            #if DEBUG
            if UITestMode.enabled { self.root = UITestMode.root }
            else if let override = ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"], !override.isEmpty {
                self.root = URL(fileURLWithPath: override, isDirectory: true)
            } else {
                self.root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("LoopStudio", isDirectory: true)
            }
            #else
            if let override = ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"], !override.isEmpty {
                self.root = URL(fileURLWithPath: override, isDirectory: true)
            } else {
                self.root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("LoopStudio", isDirectory: true)
            }
            #endif
        }
        do { try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        catch { messages.append("Could not load library: \(error.localizedDescription)"); return }
        protect(self.root)
        loadLibrary()
        recoverInterruptedTakes()
    }

    private func protect(_ url: URL) {
        #if os(iOS)
        // Report 14: protect new user data until first unlock; files must be set individually.
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        protect(url)
    }

    private func loadLibrary() {
        let stamp = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let url = root.appendingPathComponent("library.json")
        if FileManager.default.fileExists(atPath: url.path) {
            do { ideas = try JSONDecoder().decode([Idea].self, from: Data(contentsOf: url)) }
            catch {
                let copy = "library-unreadable-\(stamp).json"
                libraryFile = "library-session-\(stamp).json"
                let copied = (try? FileManager.default.copyItem(at: url, to: root.appendingPathComponent(copy))) != nil
                protect(root.appendingPathComponent(copy))
                messages.append("LoopStudio could not read your library (library.json): \(error.localizedDescription)\n\nThat file has not been changed\(copied ? ", and a copy was saved as \(copy)" : ""). Changes you make now are saved separately in \(libraryFile), so your original library is never replaced. To recover, quit LoopStudio and restore library.json from a backup.")
            }
        }
        let removedURL = root.appendingPathComponent("removed-layers.json")
        if FileManager.default.fileExists(atPath: removedURL.path) {
            if let data = try? Data(contentsOf: removedURL), let removed = try? JSONDecoder().decode([RemovedLayer].self, from: data) { removedLayers = removed }
            else {
                let copy = root.appendingPathComponent("removed-layers-unreadable-\(stamp).json")
                try? FileManager.default.copyItem(at: removedURL, to: copy)
                protect(copy)
            }
        }
    }

    func journalURL(_ file: String) -> URL {
        var folder = root.appendingPathComponent("Takes in progress", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        protect(folder)
        #if os(iOS)
        // Report 14: this slice excludes the journal directory from backup as requested; originals and library metadata remain eligible.
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #endif
        return folder.appendingPathComponent(file + ".json")
    }

    func writeJournal(_ take: TakeJournal) throws {
        try write(JSONEncoder().encode(take), to: journalURL(take.file))
    }

    func recoverInterruptedTakes() {
        let folder = root.appendingPathComponent("Takes in progress", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names.sorted() where name.hasSuffix(".json") {
            let journal = folder.appendingPathComponent(name)
            guard let take = try? JSONDecoder().decode(TakeJournal.self, from: Data(contentsOf: journal)) else {
                messages.append("An interrupted recording journal could not be read: \(name). It was kept for recovery.")
                continue
            }
            guard URL(fileURLWithPath: take.file).lastPathComponent == take.file,
                  !take.file.contains(".."), name == take.file + ".json" else {
                messages.append("An interrupted recording journal has an unsafe file name: \(name). It was kept unchanged.")
                continue
            }
            let stem = URL(fileURLWithPath: take.file).deletingPathExtension().lastPathComponent
            let layerName = take.name + " (recovered)"
            if (ideas.flatMap(\.layers) + removedLayers.map(\.layer)).contains(where: { $0.file == take.file || $0.file.hasPrefix(stem + "-recovered") }) {
                try? FileManager.default.removeItem(at: journal)
                continue
            }
            do {
                let original = root.appendingPathComponent(take.file)
                guard FileManager.default.fileExists(atPath: original.path) else { throw NSError(domain: "Bounce", code: 7, userInfo: [NSLocalizedDescriptionKey: "its audio file is missing"]) }
                let recovered = try TakeRepair.recover(original, as: stem + "-recovered")
                guard recovered.frames > 0 else { throw NSError(domain: "Bounce", code: 8, userInfo: [NSLocalizedDescriptionKey: "no audio had been written yet (it may have stopped during the count-in)"]) }
                protect(recovered.file)
                var list = ideas
                var index = list.firstIndex { $0.id == take.project } ?? -1
                if index < 0 { list.insert(Idea(title: "Recovered recording", file: ""), at: 0); index = 0 }
                list[index].layers.append(Layer(name: layerName, file: recovered.file.lastPathComponent, source: take.source))
                if list[index].file.isEmpty { list[index].file = recovered.file.lastPathComponent }
                // As on the Mac, only a failed library save keeps the journal, so the take is retried at the next launch.
                do { try write(JSONEncoder().encode(list), to: root.appendingPathComponent(libraryFile)); ideas = list }
                catch { messages.append("LoopStudio found a recording interrupted when it last quit unexpectedly but could not add it to the library (\(error.localizedDescription)). It will try again the next time LoopStudio opens."); continue }
                let seconds = Int(Double(recovered.frames) / recovered.rate)
                messages.append("LoopStudio quit unexpectedly while recording. It recovered \(seconds / 60):\(String(format: "%02d", seconds % 60)) of that take and added it to “\(list[index].title)” as “\(layerName)”. Listen to it before relying on it: the last moment may be missing. The original file, \(take.file), is kept in the library folder.")
            } catch {
                messages.append("LoopStudio quit unexpectedly while recording, and that take could not be recovered: \(error.localizedDescription). Any audio file it left, \(take.file), is kept unchanged in the library folder.")
            }
            // An unrecoverable take is reported once, as on the Mac; its audio file stays in place.
            try? FileManager.default.removeItem(at: journal)
        }
    }

    /// Returns messages not yet shown and clears them, so each is presented once.
    func takeMessages() -> [String] { defer { messages.removeAll() }; return messages }

    @discardableResult func save() -> Bool {
        do {
            try write(JSONEncoder().encode(ideas), to: root.appendingPathComponent(libraryFile))
            try write(JSONEncoder().encode(removedLayers), to: root.appendingPathComponent("removed-layers.json"))
            return true
        } catch { messages.append("Could not save: \(error.localizedDescription)"); return false }
    }

    @discardableResult func newIdea() -> Idea {
        let idea = Idea(title: "Untitled sketch", file: "")
        ideas.insert(idea, at: 0)
        save()
        return idea
    }

    @discardableResult func renameIdea(_ id: UUID, name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = ideas.firstIndex(where: { $0.id == id }) else { return false }
        ideas[index].title = trimmed
        return save()
    }

    @discardableResult func setTempo(_ id: UUID, bpm: Double, meter: String) -> Bool {
        guard let index = ideas.firstIndex(where: { $0.id == id }) else { return false }
        ideas[index].bpm = max(40, min(240, bpm.rounded()))
        ideas[index].meter = meter
        return save()
    }

    @discardableResult func addRecordedLayer(file: String, source: String, to projectID: UUID) -> Bool {
        guard let index = ideas.firstIndex(where: { $0.id == projectID }) else { return false }
        let count = ideas[index].layers.filter { $0.source == source || $0.name == source }.count + 1
        ideas[index].layers.append(Layer(name: count == 1 ? source : "\(source) \(count)", file: file, source: source))
        if ideas[index].file.isEmpty { ideas[index].file = file }
        return save()
    }

    @discardableResult func addMIDILayer(file: String, name: String, take: MIDITake, to projectID: UUID) -> Bool {
        guard let index = ideas.firstIndex(where: { $0.id == projectID }) else { return false }
        ideas[index].layers.append(Layer(name: name, file: file, source: "Piano MIDI", midi: take))
        if ideas[index].file.isEmpty { ideas[index].file = file }
        return save()
    }

    /// Adds audio copied in from Files. If the library cannot be saved the sketch is left exactly as it was.
    @discardableResult func addImportedLayer(file: String, name: String, to projectID: UUID) -> Bool {
        guard let index = ideas.firstIndex(where: { $0.id == projectID }) else { return false }
        let before = ideas[index]
        ideas[index].layers.append(Layer(name: name, file: file))
        if ideas[index].file.isEmpty { ideas[index].file = file }
        if save() { return true }
        ideas[index] = before
        return false
    }

    func deleteSketch(_ id: UUID) {
        guard let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        let idea = ideas[index]
        do {
            let folder = root.appendingPathComponent("Deleted sketches", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            protect(folder)
            try write(JSONEncoder().encode(idea), to: folder.appendingPathComponent(id.uuidString + ".json"))
        } catch { messages.append("Could not delete sketch: \(error.localizedDescription)"); return }
        ideas.remove(at: index)
        removedLayers.removeAll { $0.projectID == id }
        save()
    }

    @discardableResult func updateLayer(_ id: UUID, in projectID: UUID, _ change: (inout Layer) -> Void) -> Bool {
        guard let project = ideas.firstIndex(where: { $0.id == projectID }),
              let index = ideas[project].layers.firstIndex(where: { $0.id == id }) else { return false }
        change(&ideas[project].layers[index])
        return save()
    }

    func removeLayer(_ id: UUID, from projectID: UUID) {
        guard let project = ideas.firstIndex(where: { $0.id == projectID }), let index = ideas[project].layers.firstIndex(where: { $0.id == id }) else { return }
        removedLayers.append(RemovedLayer(projectID: projectID, index: index, layer: ideas[project].layers[index]))
        ideas[project].layers.remove(at: index)
        ideas[project].file = ideas[project].layers.first?.file ?? ""
        save()
    }

    func undoRemoveLayer() {
        guard let removed = removedLayers.last, let index = ideas.firstIndex(where: { $0.id == removed.projectID }) else { return }
        removedLayers.removeLast()
        ideas[index].layers.insert(removed.layer, at: min(removed.index, ideas[index].layers.count))
        ideas[index].file = ideas[index].layers.first?.file ?? ""
        save()
    }
}
