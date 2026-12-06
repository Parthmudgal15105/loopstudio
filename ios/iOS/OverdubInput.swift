import Foundation
import AVFoundation

final class OverdubInput: AudioInputSource {
    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var files: [AVAudioFile] = []
    private var observers: [NSObjectProtocol] = []
    private var tapInstalled = false
    private let offsetMs: Double
    private let click: ClickPlan?
    private var clickTrack: ClickTrack?
    private let monitor: Bool
    private(set) var monitoring = false
    var onInterruption: ((String) -> Void)?

    static func playableLayers(in idea: Idea, root: URL) -> [Layer] {
        LayerMix.audible(idea.layers, solo: nil, root: root)
    }

    func setGains(_ layers: [Layer], solo: UUID?) {
        for (layer, player) in zip(layers, players) { player.volume = LayerMix.gain(for: layer, solo: solo) }
    }

    init(layers: [Layer], root: URL, offsetMs: Double, click: ClickPlan? = nil, monitor: Bool = false) throws {
        self.monitor = monitor
        self.offsetMs = offsetMs
        self.click = click?.active == true ? click : nil
        try StudioSession.configure()
        try AVAudioSession.sharedInstance().setActive(true)
        do {
            for layer in layers {
                let file = try AVAudioFile(forReading: root.appendingPathComponent(layer.file))
                let player = AVAudioPlayerNode()
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
                player.volume = LayerMix.gain(for: layer, solo: nil)
                players.append(player)
                files.append(file)
            }
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false)
            throw error
        }
    }

    var format: AVAudioFormat { engine.inputNode.outputFormat(forBus: 0) }
    var leadSeconds: Double { 0.25 + (click?.leadSeconds ?? 0) }

    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        let input = engine.inputNode
        let inputFormat = format
        // The start time is chosen only once the engine runs (as calibration does), so a slow engine start cannot pass it; input before then is dropped.
        let alignment = InputAlignment()
        if let click { clickTrack = ClickTrack(plan: click, engine: engine) }
        monitoring = InputMonitoring.attach(engine, format: inputFormat, requested: monitor)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, time in alignment.process(buffer, at: time, handler) }
        tapInstalled = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] _ in
            self?.onInterruption?("audio was interrupted")
        })
        // Starting the engine or reapplying the category also posts route changes; stop only when the calibrated route itself is gone.
        let route = CalibrationRunner.signature(session)
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] _ in
            guard CalibrationRunner.signature(session) != route else { return }
            self?.onInterruption?("the audio route changed")
        })
        do {
            for (player, file) in zip(players, files) { player.scheduleFile(file, at: nil, completionHandler: nil) }
            try engine.start()
            let startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: leadSeconds)
            alignment.align(startHost: startHost, offsetMs: offsetMs, sampleRate: inputFormat.sampleRate)
            for player in players { player.play(at: AVAudioTime(hostTime: startHost)) }
            clickTrack?.start(takeStartHost: startHost)
        } catch { stop(); throw error }
    }

    func stop() {
        clickTrack?.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        for player in players { player.stop() }
        engine.stop()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
