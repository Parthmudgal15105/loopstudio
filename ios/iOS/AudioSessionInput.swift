import Foundation
import AVFoundation
import UIKit

enum StudioSession {
    /// Recording, calibration and the calibration status share one setup, so a saved route signature describes the route a take is recorded on.
    /// As in the spike (S1.swift:81), play through the speaker rather than the earpiece.
    /// Default mode, not .measurement: measurement turns off the built-in mic's level control, and on iPhone 15 takes peaked near −26 dBFS and played back quietly.
    /// For reading the route while idle: applies the setup only when it is not already in place, because setting the category
    /// while another engine is recording cut a take short on device.
    static func configureIfNeeded() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playAndRecord || session.mode != .default || !session.categoryOptions.contains(.defaultToSpeaker) else { return }
        try? configure()
    }

    static func configure() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
    }
}

final class AudioSessionInput: AudioInputSource {
    private let engine = AVAudioEngine()
    private var observers: [NSObjectProtocol] = []
    private var clickTrack: ClickTrack?
    private let click: ClickPlan?
    private var offsetMs: Double = 0
    private let monitor: Bool
    private(set) var monitoring = false
    var onInterruption: ((String) -> Void)?
    /// With a click, the take starts on a host-time grid (after the count-in) and `offsetMs` moves the input onto it;
    /// without a calibration for this route, the session's reported input and output latency is used.
    init(click: ClickPlan? = nil, offsetMs: Double? = nil, monitor: Bool = false) throws {
        self.click = click?.active == true ? click : nil
        self.monitor = monitor
        try StudioSession.configure()
        let session = AVAudioSession.sharedInstance()
        try session.setActive(true)
        self.offsetMs = offsetMs ?? (session.inputLatency + session.outputLatency) * 1000
    }
    var leadSeconds: Double { click.map { 0.25 + $0.leadSeconds } ?? 0 }
    var format: AVAudioFormat { engine.inputNode.outputFormat(forBus: 0) }

    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        let node = engine.inputNode
        let alignment = click == nil ? nil : InputAlignment()
        if let click { clickTrack = ClickTrack(plan: click, engine: engine) }
        monitoring = InputMonitoring.attach(engine, format: format, requested: monitor)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, time in
            if let alignment { alignment.process(buffer, at: time, handler) } else { handler(buffer) }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] _ in
            self?.onInterruption?("audio was interrupted")
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else { return }
            self?.onInterruption?("the audio input changed")
        })
        do {
            try engine.start()
            if click != nil, let alignment {
                let startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: leadSeconds)
                alignment.align(startHost: startHost, offsetMs: offsetMs, sampleRate: format.sampleRate)
                clickTrack?.start(takeStartHost: startHost)
                            }
        } catch { stop(); throw error }
    }

    func stop() {
        clickTrack?.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    static func requestPermission(_ completion: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission(completionHandler: completion)
    }
}

/// Plays the click on the take's own engine, so its beats are scheduled on the same host clock as the recording start.
/// The click goes to the output only; it is not part of the input tap (with the speaker it can still bleed into the mic).
final class ClickTrack {
    private let node = AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer
    private let plan: ClickPlan

    init?(plan: ClickPlan, engine: AVAudioEngine) {
        guard plan.active else { return nil }
        let mixerRate = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        let rate = mixerRate > 0 ? mixerRate : 48000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount((plan.barSeconds * rate).rounded())),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        let total = Int(buffer.frameLength)
        data.initialize(repeating: 0, count: total)
        // Same click as the Mac app: a higher tone on the downbeat, decaying sine pulses.
        for beat in 0..<plan.parts[0] {
            let offset = Int(Double(beat) * plan.beatSeconds * rate)
            let frequency = beat == 0 ? 1100.0 : 780.0
            let length = min(Int(0.04 * rate), total - offset)
            guard length > 0 else { continue }
            for j in 0..<length {
                data[offset + j] = Float(sin(2 * Double.pi * frequency * Double(j) / rate) * exp(-Double(j) / (rate / 126))) * 0.3
            }
        }
        self.buffer = buffer; self.plan = plan
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    /// Call after the engine runs. `takeStartHost` is the host time of the take's first sample; the count-in bar ends there.
    func start(takeStartHost: UInt64) {
        if plan.metronome { node.scheduleBuffer(buffer, at: nil, options: [.loops], completionHandler: nil) }
        else { for _ in 0..<plan.countInBars { node.scheduleBuffer(buffer, at: nil, completionHandler: nil) } }
        node.play(at: AVAudioTime(hostTime: takeStartHost - AVAudioTime.hostTime(forSeconds: plan.leadSeconds)))
    }

    func stop() { node.stop() }
    func remove(from engine: AVAudioEngine) { node.stop(); engine.detach(node) }
}

/// "Hear yourself while recording" (as on the Mac): the input plays to the output as it happens and is never stored.
/// Only on headphones or an external output: the iPhone speaker next to its mic would feed back.
enum InputMonitoring {
    static let safePorts: Set<AVAudioSession.Port> = [.headphones, .usbAudio, .lineOut, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
    static func outputAllows(_ session: AVAudioSession = .sharedInstance()) -> Bool {
        session.currentRoute.outputs.contains { safePorts.contains($0.portType) }
    }
    /// Call before the engine starts. Returns whether monitoring is on.
    static func attach(_ engine: AVAudioEngine, format: AVAudioFormat, requested: Bool) -> Bool {
        guard requested, outputAllows() else { return false }
        engine.connect(engine.inputNode, to: engine.mainMixerNode, format: format)
        return true
    }
}

/// Drops input captured before a host-time start, so a take begins on that sample (after any count-in).
final class InputAlignment {
    private let lock = NSLock()
    private var aligner: OverdubAligner?
    private let ticksPerSecond = Double(AVAudioTime.hostTime(forSeconds: 1))

    func align(startHost: UInt64, offsetMs: Double, sampleRate: Double) {
        lock.lock(); aligner = OverdubAligner(startHostSeconds: Double(startHost) / ticksPerSecond + offsetMs / 1000, sampleRate: sampleRate); lock.unlock()
    }

    func process(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime, _ handler: (AVAudioPCMBuffer) -> Void) {
        guard time.isHostTimeValid else { return }
        let count = Int(buffer.frameLength)
        lock.lock(); defer { lock.unlock() }
        guard aligner != nil else { return }
        let drop = aligner!.leadingFramesToDrop(bufferHostSeconds: Double(time.hostTime) / ticksPerSecond, frameCount: count)
        guard drop < count else { return }
        if drop == 0 { handler(buffer); return }
        let kept = count - drop
        guard let sliced = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(kept)),
              let source = buffer.floatChannelData, let destination = sliced.floatChannelData else { return }
        sliced.frameLength = AVAudioFrameCount(kept)
        for channel in 0..<Int(buffer.format.channelCount) {
            destination[channel].update(from: source[channel].advanced(by: drop), count: kept)
        }
        handler(sliced)
    }
}
