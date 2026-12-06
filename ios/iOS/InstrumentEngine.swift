import Foundation
import AVFoundation
import AudioToolbox

@MainActor final class InstrumentEngine: ObservableObject {
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var sound = IOSInstrumentSound.upright
    private(set) var requested = IOSInstrumentSound.upright
    @Published private(set) var pressed: Set<UInt8> = []
    @Published private(set) var capturing = false
    // Opens on middle C (C4) at the left edge: at 44 pt per key an iPhone shows 8-10 white keys, and the keys cannot be dragged to scroll (a drag plays notes).
    @Published var octave = 4
    @Published var sustain = false { didSet { send(0xb0, 64, sustain ? 127 : 0) } }
    var onInterruption: ((String) -> Void)?
    let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    private let reverb = AVAudioUnitReverb()
    private var observers: [NSObjectProtocol] = []
    private var activeSession = false
    private var capture: InstrumentCapture?
    private var builder: MIDITakeBuilder?
    private var players: [AVAudioPlayerNode] = []
    private var scheduledFiles: [AVAudioFile] = []
    private var startHost: UInt64 = 0
    private var clickTrack: ClickTrack?

    init() {
        engine.attach(sampler); engine.attach(reverb)
        reverb.loadFactoryPreset(.mediumHall); reverb.wetDryMix = 18
        engine.connect(sampler, to: reverb, format: nil)
        engine.connect(reverb, to: engine.mainMixerNode, format: nil)
    }
    func load(_ value: IOSInstrumentSound = .upright) {
        guard !loading, capture == nil else { return }
        loading = true; error = nil; loaded = false; requested = value
        Task { @MainActor in
            do {
                try StudioSession.configureIfNeededForInstrument()
                let session = AVAudioSession.sharedInstance()
                try session.setPreferredIOBufferDuration(0.005)
                try session.setActive(true); activeSession = true
                try loadBank(value)
                sound = value
                if !engine.isRunning { engine.prepare(); try engine.start() }
                loaded = true
                observeRoute()
            } catch {
                do {
                    try loadBank(.upright); sound = .upright
                    if !engine.isRunning { try engine.start() }
                    loaded = true; observeRoute()
                    if value != .upright { self.error = "\(value.name) could not be loaded. Playing Warm Upright instead." }
                } catch {
                    do {
                        let url = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
                        try sampler.loadSoundBankInstrument(at: url, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
                        sound = .upright
                        if !engine.isRunning { try engine.start() }
                        loaded = true; observeRoute()
                    } catch { self.error = "Could not load an instrument: \(error.localizedDescription)"; shutdown() }
                }
            }
            loading = false
        }
    }
    private func loadBank(_ value: IOSInstrumentSound) throws {
        guard let url = Bundle.main.url(forResource: value.bank, withExtension: "sf2", subdirectory: "Sounds") else {
            throw NSError(domain: "LoopStudio.Instrument", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(value.bank).sf2 is missing"])
        }
        silence()
        try sampler.loadSoundBankInstrument(at: url, program: value.program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
    }
    private func observeRoute() {
        guard observers.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs.map { $0.portType.rawValue + $0.portName }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] _ in self?.onInterruption?("audio was interrupted"); self?.shutdown() })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] _ in
            guard session.currentRoute.outputs.map({ $0.portType.rawValue + $0.portName }) != route else { return }
            self?.onInterruption?("the audio route changed"); self?.shutdown()
        })
    }
    private func send(_ status: UInt8, _ first: UInt8, _ second: UInt8) {
        guard loaded || loading else { return }
        sampler.sendMIDIEvent(status, data1: first, data2: second)
        builder?.record(status: status, data1: first, data2: second, at: AVAudioTime.seconds(forHostTime: mach_absolute_time()))
    }
    func noteOn(_ note: UInt8, velocity: UInt8) { guard loaded else { return }; send(0x90, note, velocity); pressed.insert(note) }
    func noteOff(_ note: UInt8) { send(0x80, note, 0); pressed.remove(note) }
    func silence() {
        for note in pressed { sampler.sendMIDIEvent(0x80, data1: note, data2: 0) }
        sampler.sendMIDIEvent(0xb0, data1: 64, data2: 0)
        sampler.sendMIDIEvent(0xb0, data1: 123, data2: 0)
        pressed.removeAll()
    }
    /// Returns seconds until the take starts (headroom plus any count-in).
    @discardableResult func beginCapture(url: URL, layers: [Layer], root: URL, click: ClickPlan? = nil) throws -> Double {
        guard loaded, capture == nil else { throw NSError(domain: "LoopStudio.Instrument", code: 2, userInfo: [NSLocalizedDescriptionKey: "Instrument is not ready"] ) }
        silence()
        for layer in layers {
            let file = try AVAudioFile(forReading: root.appendingPathComponent(layer.file))
            let player = AVAudioPlayerNode()
            engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
            player.volume = layer.volume
            player.scheduleFile(file, at: nil)
            players.append(player); scheduledFiles.append(file)
        }
        let format = reverb.outputFormat(forBus: 0)
        let writer = try InstrumentCapture(url: url, format: format)
        capture = writer; capturing = true
        reverb.installTap(onBus: 0, bufferSize: 512, format: format) { [weak writer] buffer, time in
            guard let writer, time.isHostTimeValid else { return }
            writer.consume(buffer, hostSeconds: AVAudioTime.seconds(forHostTime: time.hostTime))
        }
        let plan = click?.active == true ? click : nil
        if let plan { clickTrack = ClickTrack(plan: plan, engine: engine) }
        let lead = 0.1 + (plan?.leadSeconds ?? 0)
        startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: lead)
        writer.align(to: AVAudioTime.seconds(forHostTime: startHost))
        builder = MIDITakeBuilder(start: AVAudioTime.seconds(forHostTime: startHost), program: sound.program, soundID: sound.id)
        if let click { builder?.bpm = click.bpm; builder?.meter = click.meter }
        for player in players { player.play(at: AVAudioTime(hostTime: startHost)) }
        clickTrack?.start(takeStartHost: startHost)
        return lead
    }
    func finishCapture() -> (MIDITake, Int64)? {
        guard let capture, var builder else { return nil }
        reverb.removeTap(onBus: 0)
        self.capture = nil; self.builder = nil; capturing = false
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        let take = builder.finish(at: now)
        let frames = capture.finish()
        for player in players { player.stop(); engine.detach(player) }
        players.removeAll(); scheduledFiles.removeAll()
        clickTrack?.remove(from: engine); clickTrack = nil
        silence()
        return (take, frames)
    }
    func shutdown() {
        _ = finishCapture(); silence(); engine.stop(); loaded = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if activeSession { try? AVAudioSession.sharedInstance().setActive(false); activeSession = false }
    }
}

private final class InstrumentCapture {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var aligner: OverdubAligner?
    private(set) var frames: Int64 = 0
    init(url: URL, format: AVAudioFormat) throws {
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    func align(to time: Double) { lock.lock(); aligner = OverdubAligner(startHostSeconds: time, sampleRate: file?.processingFormat.sampleRate ?? 44100); lock.unlock() }
    func consume(_ buffer: AVAudioPCMBuffer, hostSeconds: Double) {
        lock.lock(); defer { lock.unlock() }
        guard let file, let source = buffer.floatChannelData else { return }
        let count = Int(buffer.frameLength)
        let drop = aligner?.leadingFramesToDrop(bufferHostSeconds: hostSeconds, frameCount: count) ?? count
        guard drop < count else { return }
        let kept = count - drop
        guard let part = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(kept)), let destination = part.floatChannelData else { return }
        part.frameLength = AVAudioFrameCount(kept)
        for channel in 0..<Int(buffer.format.channelCount) { destination[channel].update(from: source[channel].advanced(by: drop), count: kept) }
        do { try file.write(from: part); frames += Int64(kept) } catch { self.file = nil }
    }
    func finish() -> Int64 { lock.lock(); defer { lock.unlock() }; file = nil; return frames }
}

private extension StudioSession {
    static func configureIfNeededForInstrument() throws { try configure() }
}
