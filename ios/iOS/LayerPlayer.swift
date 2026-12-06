import Foundation
import AVFoundation

final class LayerPlayer {
    private let engine = AVAudioEngine()
    private var nodes: [UUID: AVAudioPlayerNode] = [:]
    private var buffers: [UUID: AVAudioPCMBuffer] = [:]
    private var sources: [UUID: AVAudioPCMBuffer] = [:]
    private var repeated: Set<UUID> = []
    private var observers: [NSObjectProtocol] = []
    private var startHost: UInt64 = 0
    private var startedAt: Date?
    private var sampleRate: Double = 44100
    private var reference: AVAudioPlayerNode?
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private var looping = false
    var onFinish: (() -> Void)?

    var position: Double {
        guard isPlaying else { return 0 }
        let wall = max(0, Date().timeIntervalSince(startedAt ?? Date()))
        let sample: Double
        if let reference, let render = reference.lastRenderTime,
           let time = reference.playerTime(forNodeTime: render) {
            sample = Double(time.sampleTime) / time.sampleRate
        } else { sample = 0 }
        let seconds = max(sample, wall)
        return looping && duration > 0 ? seconds.truncatingRemainder(dividingBy: duration) : min(seconds, duration)
    }

    func play(layers: [Layer], root: URL, loop: Bool, solo: UUID?) throws {
        stop()
        let playable = LayerMix.audible(layers, solo: solo, root: root)
        guard !playable.isEmpty else { return }
        try StudioSession.configure()
        try AVAudioSession.sharedInstance().setActive(true)
        do {
            looping = loop
            var lengths: [UUID: Double] = [:]
            for layer in playable {
                let file = try AVAudioFile(forReading: root.appendingPathComponent(layer.file))
                guard file.length > 0, file.length <= AVAudioFramePosition(UInt32.max),
                      let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { continue }
                try file.read(into: buffer)
                let node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
                node.volume = LayerMix.gain(for: layer, solo: solo)
                nodes[layer.id] = node
                sources[layer.id] = buffer
                if layer.looping { repeated.insert(layer.id) }
                let length = Double(buffer.frameLength) / file.processingFormat.sampleRate
                lengths[layer.id] = length
            }
            duration = LayerMix.cycleDuration(playable, durations: lengths)
            try prepareBuffers(loop: loop)
            reference = nodes.values.first
            guard !nodes.isEmpty else { stop(); return }
            for (id, node) in nodes { if let buffer = buffers[id] { node.scheduleBuffer(buffer, at: nil, options: loop ? [.loops] : [], completionHandler: nil) } }
            try engine.start()
            startHost = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.1)
            for node in nodes.values { node.play(at: AVAudioTime(hostTime: startHost)) }
            startedAt = Date().addingTimeInterval(0.1)
            isPlaying = true
            let session = AVAudioSession.sharedInstance()
            let route = session.currentRoute.outputs.map { $0.portType.rawValue + $0.portName }
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] _ in self?.stop(); self?.onFinish?() })
            observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] _ in
                guard session.currentRoute.outputs.map({ $0.portType.rawValue + $0.portName }) != route else { return }
                self?.stop(); self?.onFinish?()
            })
        } catch { stop(); throw error }
    }

    func setGain(_ id: UUID, gain: Float) { nodes[id]?.volume = gain }

    func setLoop(_ value: Bool) throws {
        guard value != looping else { return }
        guard isPlaying else { looping = value; return }
        try prepareBuffers(loop: value)
        looping = value
        // Requeue every buffer at one future host time to keep the layers aligned.
        let host = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.1)
        for (id, node) in nodes {
            node.stop()
            if let buffer = buffers[id] { node.scheduleBuffer(buffer, at: nil, options: value ? [.loops] : [], completionHandler: nil) }
        }
        startHost = host
        startedAt = Date().addingTimeInterval(0.1)
        for node in nodes.values { node.play(at: AVAudioTime(hostTime: host)) }
    }

    private func prepareBuffers(loop: Bool) throws {
        var prepared: [UUID: AVAudioPCMBuffer] = [:]
        for (id, source) in sources {
            if !loop && !repeated.contains(id) { prepared[id] = source; continue }
            guard let cycle = LayerMix.cycleBuffer(source, seconds: duration, repeating: repeated.contains(id)) else {
                throw NSError(domain: "LoopStudio.Playback", code: 1, userInfo: [NSLocalizedDescriptionKey: "This sketch is too long to loop. Try removing its longest layer."])
            }
            prepared[id] = cycle
        }
        buffers = prepared
    }

    func finishIfNeeded() {
        if isPlaying && !looping && position >= duration { stop(); onFinish?() }
    }

    func stop() {
        // Only release the session this player activated: stopping an idle player must not cut off a recording.
        let wasActive = !nodes.isEmpty
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        for node in nodes.values { node.stop(); engine.detach(node) }
        engine.stop()
        nodes.removeAll(); buffers.removeAll(); sources.removeAll(); repeated.removeAll(); reference = nil
        isPlaying = false; duration = 0; startedAt = nil
        if wasActive { try? AVAudioSession.sharedInstance().setActive(false) }
    }
}
