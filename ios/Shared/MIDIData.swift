import Foundation

struct MIDIMessage: Codable, Equatable {
    var seconds: Double
    var status: UInt8
    var data1: UInt8
    var data2: UInt8
    var channel: UInt8 { status & 15 }
    var command: UInt8 { status & 0xf0 }
}

// Keep the performance as well as its piano audio so Logic can use another sound.
struct MIDITake: Codable, Equatable {
    var events: [MIDIMessage]
    var duration: Double
    var bpm: Double
    var meter: String
    var program: UInt8
    var soundID: String? = nil
    var noteCount: Int { events.filter { $0.command == 0x90 && $0.data2 > 0 }.count }

    func window(start: Double, end: Double, repeating: Bool = false) -> MIDITake {
        let span = max(0, end - start)
        guard duration > 0, span > 0 else {
            return MIDITake(events: [], duration: span, bpm: bpm, meter: meter, program: program, soundID: soundID)
        }
        let ordered = events.enumerated().sorted {
            $0.element.seconds == $1.element.seconds ? $0.offset < $1.offset : $0.element.seconds < $1.element.seconds
        }.map(\.element)
        var result: [MIDIMessage] = []
        let first = repeating ? max(0, Int(floor(start / duration))) : 0
        let last = repeating ? max(first, Int(ceil(end / duration)) - 1) : 0
        for cycle in first...last {
            let offset = Double(cycle) * duration
            let lower = max(0, start - offset)
            let upper = min(duration, end - offset)
            guard upper > lower else { continue }
            var held: [Int: UInt8] = [:]
            var sustained: [Int: UInt8] = [:]
            var controls: [Int: MIDIMessage] = [:]
            var pedal: Set<UInt8> = []
            for event in ordered where event.seconds < lower {
                let key = Int(event.channel) * 128 + Int(event.data1)
                if event.command == 0x90 && event.data2 > 0 {
                    held[key] = event.data2; sustained.removeValue(forKey: key)
                } else if event.command == 0x80 || (event.command == 0x90 && event.data2 == 0) {
                    if let velocity = held.removeValue(forKey: key), pedal.contains(event.channel) { sustained[key] = velocity }
                } else if event.command == 0xb0 {
                    controls[key] = event
                    if event.data1 == 64 {
                        if event.data2 >= 64 { pedal.insert(event.channel) }
                        else { pedal.remove(event.channel); sustained = sustained.filter { $0.key / 128 != Int(event.channel) } }
                    }
                    if event.data1 == 120 || event.data1 == 123 {
                        held = held.filter { $0.key / 128 != Int(event.channel) }
                        sustained = sustained.filter { $0.key / 128 != Int(event.channel) }
                    }
                } else if event.command == 0xe0 || event.command == 0xd0 {
                    controls[2048 + Int(event.status)] = event
                }
            }
            let begin = max(0, offset + lower - start)
            for key in controls.keys.sorted() {
                var event = controls[key]!; event.seconds = begin; result.append(event)
            }
            for key in held.keys.sorted() {
                result.append(MIDIMessage(seconds: begin, status: 0x90 | UInt8(key / 128), data1: UInt8(key % 128), data2: held[key]!))
            }
            for key in sustained.keys.sorted() {
                result.append(MIDIMessage(seconds: begin, status: 0x90 | UInt8(key / 128), data1: UInt8(key % 128), data2: sustained[key]!))
                result.append(MIDIMessage(seconds: begin, status: 0x80 | UInt8(key / 128), data1: UInt8(key % 128), data2: 0))
            }
            for var event in ordered where event.seconds >= lower && event.seconds < upper {
                event.seconds += offset - start; result.append(event)
                let key = Int(event.channel) * 128 + Int(event.data1)
                if event.command == 0x90 && event.data2 > 0 { held[key] = event.data2 }
                else if event.command == 0x80 || (event.command == 0x90 && event.data2 == 0) { held.removeValue(forKey: key) }
                else if event.command == 0xb0 && (event.data1 == 120 || event.data1 == 123) {
                    held = held.filter { $0.key / 128 != Int(event.channel) }
                }
            }
            // Close each loop and clipped note, including notes held by the sustain pedal.
            let channels = Set(ordered.map(\.channel))
            let finish = min(span, offset + upper - start)
            for key in held.keys.sorted() {
                result.append(MIDIMessage(seconds: finish, status: 0x80 | UInt8(key / 128), data1: UInt8(key % 128), data2: 0))
            }
            for channel in channels.sorted() {
                result.append(MIDIMessage(seconds: finish, status: 0xb0 | channel, data1: 64, data2: 0))
                result.append(MIDIMessage(seconds: finish, status: 0xb0 | channel, data1: 123, data2: 0))
            }
        }
        return MIDITake(events: result, duration: span, bpm: bpm, meter: meter, program: program, soundID: soundID)
    }

    func write(to url: URL) throws {
        // Standard MIDI file, format 0, 480 ticks per quarter note.
        let tempo = max(30, min(300, bpm))
        let micros = Int((60_000_000 / tempo).rounded())
        let parts = meter.split(separator: "/").compactMap { Int($0) }
        let numerator = UInt8(clamping: parts.first ?? 4)
        let denominator = parts.count == 2 ? parts[1] : 4
        let power = UInt8(clamping: Int(log2(Double(max(1, denominator)))))
        var track: [UInt8] = [0, 0xff, 0x51, 3, UInt8((micros >> 16) & 255), UInt8((micros >> 8) & 255), UInt8(micros & 255), 0, 0xff, 0x58, 4, numerator, power, 24, 8]
        let channels = Set(events.map(\.channel))
        for channel in channels.sorted() { track += [0, 0xc0 | channel, program] }
        var previous = 0
        for event in events.enumerated().sorted(by: {
            $0.element.seconds == $1.element.seconds ? $0.offset < $1.offset : $0.element.seconds < $1.element.seconds
        }).map(\.element) {
            guard event.seconds.isFinite, event.seconds >= 0, event.seconds <= duration,
                  event.status >= 0x80, event.status < 0xf0 else { continue }
            let tick = max(previous, Int((event.seconds * tempo * 8).rounded()))
            track += Self.variableLength(tick - previous)
            track += [event.status, event.data1 & 127]
            if event.command != 0xc0 && event.command != 0xd0 { track.append(event.data2 & 127) }
            previous = tick
        }
        let finalTick = max(previous, Int((duration * tempo * 8).rounded()))
        track += Self.variableLength(finalTick - previous) + [0xff, 0x2f, 0]
        let count = UInt32(track.count)
        let header: [UInt8] = [0x4d,0x54,0x68,0x64, 0,0,0,6, 0,0, 0,1, 1,0xe0, 0x4d,0x54,0x72,0x6b,
                               UInt8((count >> 24) & 255),UInt8((count >> 16) & 255),UInt8((count >> 8) & 255),UInt8(count & 255)]
        try Data(header + track).write(to: url, options: .atomic)
    }

    private static func variableLength(_ value: Int) -> [UInt8] {
        var value = max(0, value); var bytes = [UInt8(value & 127)]; value >>= 7
        while value > 0 { bytes.insert(UInt8(value & 127) | 128, at: 0); value >>= 7 }
        return bytes
    }
}

// MIDI packets may split messages, use running status, and interleave clock bytes.
struct MIDIStreamParser {
    private var status: UInt8 = 0
    private var pending: [UInt8] = []
    mutating func feed(_ bytes: [UInt8]) -> [(UInt8, UInt8, UInt8)] {
        var messages: [(UInt8, UInt8, UInt8)] = []
        for byte in bytes {
            if byte >= 0xf8 { continue }
            if byte >= 0x80 { status = byte < 0xf0 ? byte : 0; pending.removeAll(keepingCapacity: true); continue }
            guard status >= 0x80 else { continue }
            pending.append(byte)
            let count = (status & 0xf0 == 0xc0 || status & 0xf0 == 0xd0) ? 1 : 2
            if pending.count == count {
                messages.append((status, pending[0], count == 2 ? pending[1] : 0))
                pending.removeAll(keepingCapacity: true)
            }
        }
        return messages
    }
}
