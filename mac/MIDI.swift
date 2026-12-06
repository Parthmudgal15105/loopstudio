import AVFoundation
import AudioUnit
import CoreMIDI
import Combine

struct InstrumentSound: Identifiable {
    let id: String
    let name: String
    let filename: String
    let program: UInt8
    let midiProgram: UInt8
    let credit: String
    var url: URL? { SoundLibrary.locate(filename) }
}

enum SoundLibrary {
    static let sounds = [
        InstrumentSound(id: "grand", name: "Grand Piano", filename: "SalamanderGrandPiano.sf2", program: 0, midiProgram: 0, credit: "Salamander Grand Piano by Alexander Holm · CC BY 3.0"),
        InstrumentSound(id: "upright", name: "Warm Upright", filename: "UprightPianoKW.sf2", program: 0, midiProgram: 0, credit: "Upright Piano KW · FreePats · CC0"),
        InstrumentSound(id: "electric", name: "Electric Piano", filename: "MuseScore_General.sf2", program: 4, midiProgram: 4, credit: "MuseScore General · MIT"),
        InstrumentSound(id: "nylon", name: "Acoustic Guitar", filename: "MuseScore_General.sf2", program: 24, midiProgram: 24, credit: "MuseScore General · MIT"),
        InstrumentSound(id: "clean", name: "Clean Guitar", filename: "MuseScore_General.sf2", program: 27, midiProgram: 27, credit: "MuseScore General · MIT"),
        InstrumentSound(id: "bass", name: "Warm Bass", filename: "MuseScore_General.sf2", program: 33, midiProgram: 33, credit: "MuseScore General · MIT"),
        InstrumentSound(id: "strings", name: "Strings", filename: "MuseScore_General.sf2", program: 48, midiProgram: 48, credit: "MuseScore General · MIT"),
        InstrumentSound(id: "pad", name: "Soft Pad", filename: "MuseScore_General.sf2", program: 89, midiProgram: 89, credit: "MuseScore General · MIT")
    ]
    static let fallback = InstrumentSound(id: "system", name: "System Piano", filename: "gs_instruments.dls", program: 0, midiProgram: 0, credit: "Apple system sound bank")
    static var available: [InstrumentSound] {
        let installed = sounds.filter { $0.url != nil }
        return installed.isEmpty ? [fallback] : installed
    }
    static func locate(_ name: String) -> URL? {
        var roots = [ProcessInfo.processInfo.environment["BOUNCE_SOUNDS_DIR"].map { URL(fileURLWithPath: $0) },
                     Bundle.main.resourceURL?.appendingPathComponent("Sounds")].compactMap { $0 }
        // Release (App Store) builds use only the sounds packaged in the app.
        #if !BOUNCE_PACKAGED_ONLY
        roots.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Sounds"))
        #endif
        roots.append(URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources"))
        return roots.map { $0.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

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

struct MIDIInput: Identifiable {
    var id: Int32
    var endpoint: MIDIEndpointRef
    var name: String
}

// The instrument output is written separately from the microphone and other layers.
final class PianoCapture {
    let id = UUID()
    let format: AVAudioFormat
    let start: Double
    let limit: Int64?
    let queue = DispatchQueue(label: "com.parth.bounce.piano-capture")
    private var file: AVAudioFile?
    private var frames: Int64 = 0
    private var failed = false
    private var power: Float = -80
    private var received = 0
    var completion: ((String?) -> Void)?

    init(url: URL, format: AVAudioFormat, start: Double, duration: Double?) throws {
        self.format = format; self.start = start
        limit = duration.map { Int64(($0 * format.sampleRate).rounded()) }
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func consume(_ buffer: AVAudioPCMBuffer, at host: Double) {
        guard let source = buffer.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return }
        copy.frameLength = buffer.frameLength
        for channel in 0..<Int(format.channelCount) {
            copy.floatChannelData![channel].update(from: source[channel], count: Int(buffer.frameLength))
        }
        queue.async { [self] in
            received += 1
            guard file != nil, !failed else { return }
            let skip = max(0, Int(ceil((start - host) * format.sampleRate)))
            guard skip < Int(copy.frameLength) else { return }
            var count = Int(copy.frameLength) - skip
            if let limit { count = min(count, Int(max(0, limit - frames))) }
            guard count > 0, let part = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
            part.frameLength = AVAudioFrameCount(count)
            var squares: Float = 0
            for channel in 0..<Int(format.channelCount) {
                part.floatChannelData![channel].update(from: copy.floatChannelData![channel] + skip, count: count)
                for index in 0..<count { let value = part.floatChannelData![channel][index]; squares += value * value }
            }
            power = 10 * log10(max(0.00000001, squares / Float(count * Int(format.channelCount))))
            do {
                try file?.write(from: part); frames += Int64(count)
                if let limit, frames >= limit {
                    file = nil
                    DispatchQueue.main.async { [weak self] in self?.completion?(nil) }
                }
            } catch {
                failed = true; file = nil; let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in self?.completion?(message) }
            }
        }
    }

    // A running engine delivers buffers even in silence, so none arriving means the instrument output stopped:
    // end the take with a message instead of leaving the timer running.
    func watch(_ seen: Int = 0) {
        queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.file != nil, !self.failed else { return }
            guard self.received == seen else { self.watch(self.received); return }
            self.stop(because: "No audio is coming from the instrument. Check the output in Options, or reconnect it, and try again.")
        }
    }

    // Closes the file, keeping the audio written so far, and reports why.
    func fail(_ message: String) { queue.async { [self] in stop(because: message) } }
    private func stop(because message: String) {
        guard file != nil, !failed else { return }
        failed = true; file = nil
        DispatchQueue.main.async { [weak self] in self?.completion?(message) }
    }

    var level: Double { queue.sync { pow(10, Double(power) / 20) } }
    func finish() -> Double { queue.sync { file = nil; return Double(frames) / format.sampleRate } }
}

@MainActor final class MIDIPiano: ObservableObject {
    @Published var sources: [MIDIInput] = []
    @Published var selectedInput: Int32 = 0 { didSet { reconnect() } }
    @Published var pressed: Set<UInt8> = []
    @Published var running = false
    @Published var soundID = "grand"
    @Published var showKeys = true
    var sound: InstrumentSound { SoundLibrary.sounds.first { $0.id == soundID } ?? SoundLibrary.fallback }
    var program: UInt8 { sound.program }
    @Published var reverbAmount: Double = 18 { didSet { reverb.wetDryMix = Float(reverbAmount) } }
    @Published var octave = 4
    let engine = AVAudioEngine()
    let sampler = AVAudioUnitSampler()
    let reverb = AVAudioUnitReverb()
    private var configured = false
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var connections: [MIDIEndpointRef] = []
    var connectedInputCount: Int { connections.count }
    private var parsers: [Int32: MIDIStreamParser] = [:]
    private var heldKeys: [String: UInt8] = [:]
    private var messages: [MIDIMessage] = []
    private var recordingBPM = 90.0
    private var recordingMeter = "4/4"
    private(set) var capture: PianoCapture?
    private var outputDevice: AudioDeviceID?
    var failed: (@MainActor (String) -> Void)?
    static let typingKeys = ["a", "w", "s", "e", "d", "f", "t", "g", "y", "h", "u", "j", "k"]

    func start(outputDevice: AudioDeviceID? = nil) throws {
        // The engine stops itself when its output device or format changes; start it again rather than recording silence.
        if running && !engine.isRunning && capture == nil { stop() }
        guard !running else { return }
        if !configured {
            engine.attach(sampler); engine.attach(reverb)
            reverb.loadFactoryPreset(.mediumHall); configured = true
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.outputChanged() }
            }
        }
        self.outputDevice = outputDevice
        var device = outputDevice ?? 0
        if device == 0 {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        }
        if device != 0 {
            guard let unit = engine.outputNode.audioUnit else { throw failure("Piano output is unavailable.") }
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                             &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw failure("Could not select the piano output device.") }
        }
        let rate = engine.outputNode.inputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            throw failure("No audio output is available for the piano.")
        }
        engine.connect(sampler, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)
        try loadSound()
        reverb.wetDryMix = Float(reverbAmount)
        engine.prepare(); try engine.start(); running = true
        do { try connectMIDI() } catch { stop(); throw error }
    }

    // A take in progress ends with what it recorded (finishCapture then restarts the engine); otherwise restart now.
    private func outputChanged() {
        guard running, !engine.isRunning else { return }
        if let capture { capture.fail("The audio output changed during the take, so Bounce stopped recording. Check the output in Options and record again."); return }
        restart()
    }

    private func restart() {
        let device = outputDevice
        stop()
        do { try start(outputDevice: device) } catch { failed?("The instrument stopped: \(error.localizedDescription)") }
    }

    func loadSound() throws {
        guard configured else { return }
        silence()
        if sound.url == nil { soundID = SoundLibrary.available[0].id }
        guard let bank = sound.url else { throw failure("The sound library is missing. Rebuild Bounce with its Sounds folder.") }
        try sampler.loadSoundBankInstrument(at: bank, program: program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
    }

    private func connectMIDI() throws {
        if client == 0 {
            let status = MIDIClientCreateWithBlock("Bounce Piano" as CFString, &client) { [weak self] _ in
                Task { @MainActor in self?.refreshSources() }
            }
            guard status == noErr else { throw failure("Could not open MIDI. Try reconnecting your keyboard.") }
        }
        if port == 0 {
            let status = MIDIInputPortCreateWithBlock(client, "Bounce MIDI Input" as CFString, &port) { [weak self] list, context in
                let sourceID = Int32(truncatingIfNeeded: Int(bitPattern: context))
                let offset = MemoryLayout<MIDIPacketList>.offset(of: \.packet)!
                var packet = UnsafeRawPointer(list).advanced(by: offset).assumingMemoryBound(to: MIDIPacket.self)
                var packets: [(Double, [UInt8])] = []
                for _ in 0..<list.pointee.numPackets {
                    let value = packet.pointee
                    let bytes = UnsafeRawPointer(packet).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \.data)!).assumingMemoryBound(to: UInt8.self)
                    let time = value.timeStamp == 0 ? mach_absolute_time() : value.timeStamp
                    packets.append((AVAudioTime.seconds(forHostTime: time), Array(UnsafeBufferPointer(start: bytes, count: Int(value.length)))))
                    packet = UnsafePointer(MIDIPacketNext(packet))
                }
                Task { @MainActor in
                    guard let self, self.running else { return }
                    for (time, bytes) in packets {
                        var parser = self.parsers[sourceID] ?? MIDIStreamParser()
                        let events = parser.feed(bytes); self.parsers[sourceID] = parser
                        for (status, first, second) in events { self.receive(status: status, data1: first, data2: second, at: time) }
                    }
                }
            }
            guard status == noErr else { throw failure("Could not create the MIDI input port.") }
        }
        refreshSources()
    }

    func refreshSources() {
        guard client != 0 else { return }
        var found: [MIDIInput] = []
        for index in 0..<MIDIGetNumberOfSources() {
            let endpoint = MIDIGetSource(index)
            var identifier: Int32 = 0; var name: Unmanaged<CFString>?
            guard MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &identifier) == noErr else { continue }
            MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
            found.append(MIDIInput(id: identifier, endpoint: endpoint, name: name?.takeRetainedValue() as String? ?? "MIDI Input"))
        }
        sources = found.sorted { $0.name < $1.name }; reconnect()
    }

    private func reconnect() {
        guard port != 0 else { return }
        silence()
        connections.forEach { MIDIPortDisconnectSource(port, $0) }; connections = []; parsers = [:]
        guard running else { return }
        for source in sources where selectedInput == 0 || source.id == selectedInput {
            if MIDIPortConnectSource(port, source.endpoint, UnsafeMutableRawPointer(bitPattern: Int(source.id))) == noErr {
                connections.append(source.endpoint)
            }
        }
    }

    func receive(status: UInt8, data1: UInt8, data2: UInt8, at time: Double? = nil) {
        guard running, status >= 0x80, status < 0xf0, status & 0xf0 != 0xc0 else { return }
        sampler.sendMIDIEvent(status, data1: data1, data2: data2)
        if status & 0xf0 == 0x90 && data2 > 0 { pressed.insert(data1) }
        else if status & 0xf0 == 0x80 || (status & 0xf0 == 0x90 && data2 == 0) { pressed.remove(data1) }
        if let capture {
            let seconds = (time ?? AVAudioTime.seconds(forHostTime: mach_absolute_time())) - capture.start
            if seconds >= 0 { messages.append(MIDIMessage(seconds: seconds, status: status, data1: data1, data2: data2)) }
        }
    }

    func note(_ number: UInt8, down: Bool) { receive(status: down ? 0x90 : 0x80, data1: number, data2: down ? 90 : 0) }

    func typing(_ key: String, down: Bool) -> Bool {
        guard running, let offset = Self.typingKeys.firstIndex(of: key.lowercased()) else { return false }
        if down {
            if heldKeys[key] == nil { let value = UInt8((octave + 1) * 12 + offset); heldKeys[key] = value; note(value, down: true) }
        } else if let value = heldKeys.removeValue(forKey: key) { note(value, down: false) }
        return true
    }

    func releaseTypingKeys() {
        let notes = Array(heldKeys.values); heldKeys = [:]
        for value in notes { note(value, down: false) }
    }

    func silence() {
        guard configured else { return }
        for channel: UInt8 in 0..<16 {
            receive(status: 0xb0 | channel, data1: 64, data2: 0)
            receive(status: 0xb0 | channel, data1: 123, data2: 0)
        }
        heldKeys = [:]; pressed = []
    }

    func beginCapture(url: URL, start: Double, duration: Double?, bpm: Double, meter: String, completion: @escaping (UUID, String?) -> Void) throws {
        guard running, capture == nil else { throw failure("Choose Piano MIDI and enable its audio output first.") }
        silence(); messages = []; recordingBPM = bpm; recordingMeter = meter
        let writer = try PianoCapture(url: url, format: engine.mainMixerNode.outputFormat(forBus: 0), start: start, duration: duration)
        let id = writer.id
        writer.completion = { error in completion(id, error) }
        capture = writer
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: writer.format) { buffer, time in
            writer.consume(buffer, at: AVAudioTime.seconds(forHostTime: time.isHostTimeValid ? time.hostTime : mach_absolute_time()))
        }
        writer.watch()
    }

    func finishCapture() -> MIDITake? {
        guard let writer = capture else { return nil }
        engine.mainMixerNode.removeTap(onBus: 0)
        let duration = writer.finish(); capture = nil
        // With no audio, keep the notes played so far.
        let span = duration > 0 ? duration : max(0, AVAudioTime.seconds(forHostTime: mach_absolute_time()) - writer.start)
        let take = MIDITake(events: messages, duration: span, bpm: recordingBPM, meter: recordingMeter, program: sound.midiProgram, soundID: sound.id)
        messages = []; silence()
        if running && !engine.isRunning { DispatchQueue.main.async { [weak self] in self?.restartIfStopped() } }
        return take.window(start: 0, end: span)
    }

    private func restartIfStopped() { if running && !engine.isRunning && capture == nil { restart() } }

    func stop() {
        _ = finishCapture(); silence(); engine.stop(); running = false
        connections.forEach { MIDIPortDisconnectSource(port, $0) }; connections = []; parsers = [:]
    }

    func shutdown() {
        stop()
        if port != 0 { MIDIPortDispose(port); port = 0 }
        if client != 0 { MIDIClientDispose(client); client = 0 }
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "Bounce.MIDI", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
