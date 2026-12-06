import Foundation

@main struct iOSStoreChecks {
    static func main() throws {
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!, isDirectory: true)
        let fm = FileManager.default
        func fresh(_ name: String) throws -> URL {
            let url = base.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws { if try !value() { fatalError(message) } }
        let first = try fresh("first")
        let store = LibraryStore(root: first)
        try check(store.ideas.isEmpty, "first launch")
        let idea = store.newIdea()
        let encoded = try Data(contentsOf: first.appendingPathComponent("library.json"))
        try check((try JSONSerialization.jsonObject(with: encoded) as? NSArray) == (try JSONSerialization.jsonObject(with: JSONEncoder().encode([idea])) as? NSArray), "Mac encoding shape and values")
        let reopened = LibraryStore(root: first)
        try check(reopened.ideas.count == 1 && reopened.ideas[0].id == idea.id, "round trip")
        for (name, data) in [("shape", Data("{}".utf8)), ("truncated", Data("[{".utf8)), ("empty", Data())] {
            let root = try fresh(name)
            let original = root.appendingPathComponent("library.json")
            try data.write(to: original)
            let damaged = LibraryStore(root: root)
            try check(damaged.libraryFile.hasPrefix("library-session-"), "session name")
            try check(damaged.messages.count == 1, "corrupt message")
            try check((try Data(contentsOf: original)) == data, "original preserved")
            let copy = try fm.contentsOfDirectory(atPath: root.path).first { $0.hasPrefix("library-unreadable-") }!
            try check((try Data(contentsOf: root.appendingPathComponent(copy))) == data, "recovery copy")
            _ = damaged.newIdea(); _ = damaged.newIdea()
            try check((try Data(contentsOf: original)) == data, "further saves preserve original")
            try check(fm.fileExists(atPath: root.appendingPathComponent(damaged.libraryFile).path), "session file")
        }
        let fixture = URL(fileURLWithPath: "tests/fixtures", isDirectory: true)
        for (name, wav) in [("valid", "take-valid.wav"), ("truncated", "take-truncated.wav"), ("orphan", "take-truncated.wav")] {
            let root = try fresh("recovery-" + name)
            let initial = LibraryStore(root: root)
            let project = name == "orphan" ? UUID() : initial.newIdea().id
            let source = root.appendingPathComponent("take.wav")
            try fm.copyItem(at: fixture.appendingPathComponent(wav), to: source)
            let before = try Data(contentsOf: source)
            let journal = TakeJournal(file: "take.wav", project: project, source: "Guitar", name: "Take", started: Date())
            try initial.writeJournal(journal)
            let recovered = LibraryStore(root: root)
            try check(recovered.ideas.count == 1 && recovered.ideas[0].layers.count == 1, "recovered layer")
            try check(recovered.ideas[0].title == (name == "orphan" ? "Recovered recording" : "Untitled sketch"), "orphan")
            try check((try Data(contentsOf: source)) == before, "source retained")
            try check(!fm.fileExists(atPath: recovered.journalURL("take.wav").path), "journal cleared after save")
            let again = LibraryStore(root: root)
            try check(again.ideas[0].layers.count == 1, "idempotent")
            if name == "truncated" {
                let layerFile = recovered.ideas[0].layers[0].file
                try check(layerFile.hasPrefix("take-recovered"), "repaired copy")
                let copy = try Data(contentsOf: root.appendingPathComponent(layerFile))
                try initial.writeJournal(journal)
                let duplicate = LibraryStore(root: root)
                try check(duplicate.ideas[0].layers.count == 1, "journal replay")
                try check((try Data(contentsOf: root.appendingPathComponent(layerFile))) == copy, "existing copy unchanged")
            }
            let deletedID = recovered.ideas[0].id
            let keptLayer = recovered.ideas[0].layers[0].file
            recovered.deleteSketch(deletedID)
            try check(fm.fileExists(atPath: source.path), "delete keeps source")
            try check(fm.fileExists(atPath: root.appendingPathComponent(keptLayer).path), "delete keeps layer file")
            try check(fm.fileExists(atPath: root.appendingPathComponent("Deleted sketches/\(deletedID.uuidString).json").path), "delete archive")
        }
        let lost = try fresh("recovery-missing-audio")
        let lostStore = LibraryStore(root: lost)
        let lostProject = lostStore.newIdea().id
        try lostStore.writeJournal(TakeJournal(file: "gone.wav", project: lostProject, source: "Voice", name: "Take", started: Date()))
        let reported = LibraryStore(root: lost)
        try check(reported.messages.count == 1 && reported.messages[0].contains("could not be recovered"), "unrecoverable take reported")
        try check(reported.ideas[0].layers.isEmpty, "unrecoverable take adds no layer")
        try check(!fm.fileExists(atPath: reported.journalURL("gone.wav").path), "unrecoverable journal cleared")
        try check(LibraryStore(root: lost).messages.isEmpty, "unrecoverable take reported once")
        let midiRoot = try fresh("midi")
        let midiStore = LibraryStore(root: midiRoot)
        let midiIdea = midiStore.newIdea()
        let take = MIDITake(events: [.init(seconds: 0.25, status: 0x90, data1: 60, data2: 80), .init(seconds: 0.75, status: 0x80, data1: 60, data2: 0)], duration: 2, bpm: 90, meter: "4/4", program: 4, soundID: "electric")
        try check(midiStore.addMIDILayer(file: "keys.wav", name: "Electric Piano", take: take, to: midiIdea.id), "MIDI layer saved")
        let midiLayer = LibraryStore(root: midiRoot).ideas[0].layers[0]
        try check(midiLayer.midi == take && midiLayer.source == "Piano MIDI" && midiLayer.file == "keys.wav", "MIDI layer reopened with its performance and source")
        try check(!midiLayer.looping, "old/default layers loop off")
        try check(midiStore.updateLayer(midiLayer.id, in: midiIdea.id) { $0.looping = true }, "loop setting saved")
        try check(LibraryStore(root: midiRoot).ideas[0].layers[0].looping, "loop setting reopened")
        midiStore.removeLayer(midiLayer.id, from: midiIdea.id); midiStore.undoRemoveLayer()
        try check(midiStore.ideas[0].layers[0].looping, "undo preserves loop setting")
        let mid = midiRoot.appendingPathComponent("keys.mid")
        try midiLayer.midi!.write(to: mid)
        try check((try Data(contentsOf: mid)).starts(with: Data("MThd".utf8)), "reopened MIDI layer exports a Standard MIDI File")
        print("PASS iOS storage and recovery: MIDI layers persist and export, first launch, Mac-compatible library encoding, unreadable libraries preserved with session files, interrupted takes recovered once from repaired copies, unrecoverable takes reported once, and deletes keep files.")
    }
}
