import Foundation

struct IOSInstrumentSound: Identifiable, Equatable {
    let id: String
    let name: String
    let bank: String
    let program: UInt8
    static let sounds: [Self] = [
        .init(id: "upright", name: "Warm Upright", bank: "UprightPianoKW", program: 0),
        .init(id: "electric", name: "Electric Piano", bank: "MuseScore_General", program: 4),
        .init(id: "nylon", name: "Acoustic Guitar", bank: "MuseScore_General", program: 24),
        .init(id: "clean", name: "Clean Guitar", bank: "MuseScore_General", program: 27),
        .init(id: "bass", name: "Warm Bass", bank: "MuseScore_General", program: 33),
        .init(id: "strings", name: "Strings", bank: "MuseScore_General", program: 48),
        .init(id: "pad", name: "Soft Pad", bank: "MuseScore_General", program: 89)
    ]
    static let upright = sounds[0]
}

enum InstrumentKeyboard {
    static let minimum = 21
    static let maximum = 108
    static func noteName(_ note: Int, spoken: Bool = false) -> String {
        let names = spoken ? ["C", "C sharp", "D", "D sharp", "E", "F", "F sharp", "G", "G sharp", "A", "A sharp", "B"] : ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[(note % 12 + 12) % 12])\(spoken ? " " : "")\(note / 12 - 1)"
    }
    static func clampedOctave(_ octave: Int, count: Int = 2) -> Int {
        min((maximum + 1) / 12 - count - 1, max(1, octave))
    }
    static func notes(baseOctave: Int, count: Int = 2) -> ClosedRange<Int> {
        let octave = clampedOctave(baseOctave, count: count)
        let first = (octave + 1) * 12
        return first...(first + count * 12 - 1)
    }
    static func rangeLabel(baseOctave: Int, count: Int = 2) -> String {
        let range = notes(baseOctave: baseOctave, count: count)
        return "\(noteName(range.lowerBound))–\(noteName(range.upperBound))"
    }
    static func fittedNotes(baseOctave: Int, whiteKeyCount: Int) -> ClosedRange<Int> {
        let first = notes(baseOctave: baseOctave).lowerBound
        var last = first
        var whites = 1
        while last < maximum {
            let next = last + 1
            if ![1,3,6,8,10].contains(next % 12) {
                if whites >= whiteKeyCount { break }
                whites += 1
            }
            last = next
        }
        return first...last
    }
    static func velocity(position: Double) -> UInt8 {
        UInt8((40 + 87 * min(1, max(0, position))).rounded())
    }
}

struct MIDITakeBuilder {
    let start: Double
    let program: UInt8
    let soundID: String
    var bpm: Double = 90
    var meter = "4/4"
    private(set) var events: [MIDIMessage] = []
    private var held: Set<Int> = []
    init(start: Double, program: UInt8, soundID: String) {
        self.start = start; self.program = program; self.soundID = soundID
    }
    mutating func record(status: UInt8, data1: UInt8, data2: UInt8, at time: Double) {
        let seconds = time - start
        guard seconds >= 0, seconds.isFinite, status >= 0x80, status < 0xf0 else { return }
        events.append(MIDIMessage(seconds: seconds, status: status, data1: data1, data2: data2))
        let key = Int(status & 15) * 128 + Int(data1)
        if status & 0xf0 == 0x90 && data2 > 0 { held.insert(key) }
        if status & 0xf0 == 0x80 || (status & 0xf0 == 0x90 && data2 == 0) { held.remove(key) }
        if status & 0xf0 == 0xb0 && (data1 == 123 || data1 == 120) { held = held.filter { $0 / 128 != Int(status & 15) } }
    }
    mutating func finish(at time: Double) -> MIDITake {
        let duration = max(0, time - start)
        for key in held.sorted() {
            events.append(MIDIMessage(seconds: duration, status: 0x80 | UInt8(key / 128), data1: UInt8(key % 128), data2: 0))
        }
        held.removeAll()
        return MIDITake(events: events, duration: duration, bpm: bpm, meter: meter, program: program, soundID: soundID)
    }
}
