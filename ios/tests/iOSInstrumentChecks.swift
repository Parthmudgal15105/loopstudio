import Foundation

@main struct IOSInstrumentChecks {
    static func main() {
        precondition(InstrumentKeyboard.noteName(60) == "C4")
        precondition(InstrumentKeyboard.noteName(61, spoken: true) == "C sharp 4")
        precondition(InstrumentKeyboard.notes(baseOctave: -10).lowerBound >= 21)
        precondition(InstrumentKeyboard.notes(baseOctave: 20).upperBound <= 108)
        precondition(InstrumentKeyboard.rangeLabel(baseOctave: 3) == "C3–B4")
        precondition(InstrumentKeyboard.rangeLabel(baseOctave: 4) == "C4–B5")
        precondition(InstrumentKeyboard.velocity(position: -1) == 40)
        precondition(InstrumentKeyboard.velocity(position: 1) == 127)
        for count in [7, 14, 18, 30] {
            let range = InstrumentKeyboard.fittedNotes(baseOctave: 3, whiteKeyCount: count)
            precondition(range.filter { ![1,3,6,8,10].contains($0 % 12) }.count == count)
            precondition(range.lowerBound == 48 && range.upperBound <= 108)
        }
        precondition(InstrumentKeyboard.fittedNotes(baseOctave: 20, whiteKeyCount: 40).upperBound == 108)
        var builder = MIDITakeBuilder(start: 10, program: 4, soundID: "electric")
        builder.record(status: 0x90, data1: 60, data2: 80, at: 10.25)
        builder.record(status: 0x80, data1: 60, data2: 0, at: 10.75)
        builder.record(status: 0x90, data1: 64, data2: 90, at: 11)
        let take = builder.finish(at: 12)
        precondition(take.noteCount == 2 && take.duration == 2 && take.events[0].seconds == 0.25)
        precondition(take.events.last?.seconds == 2 && take.events.last?.data1 == 64 && take.events.last?.command == 0x80)
        precondition(take.program == 4 && take.soundID == "electric" && take.bpm == 90 && take.meter == "4/4")
        print("PASS iOS instrument model: sounds, note names, octave range, velocity, MIDI take builder")
    }
}
