#if DEBUG
import Foundation
import AVFoundation

enum UITestMode {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-uiTesting")
    static let root: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-library", isDirectory: true)
        if enabled && !ProcessInfo.processInfo.arguments.contains("-uiTestingKeepLibrary") { try? FileManager.default.removeItem(at: url) }
        return url
    }()
    static let waveformRoot: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-waveforms", isDirectory: true)
        if enabled && !ProcessInfo.processInfo.arguments.contains("-uiTestingKeepLibrary") { try? FileManager.default.removeItem(at: url) }
        return url
    }()
    static func option(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
    static let route = RouteSignature(inputs: [.init(type: "Test Mic", uid: "uitest-mic")], outputs: [.init(type: "Test Speaker", uid: "uitest-speaker")], sampleRate: 48000, ioBufferDuration: 1024.0 / 48000, mode: "uitest")
}

final class UITestAudioInput: AudioInputSource {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
    private let queue = DispatchQueue(label: "LoopStudio.UITestAudio")
    private var timer: DispatchSourceTimer?
    private var frame = 0
    func start(_ handler: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Double(1024) / 48000)
        timer.setEventHandler { [weak self] in
            guard let self, let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: 1024), let samples = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = 1024
            for index in 0..<1024 {
                samples[index] = Float(pow(10.0, -18.0 / 20.0) * sin(2 * Double.pi * 440 * Double(self.frame + index) / 48000))
            }
            self.frame += 1024
            handler(buffer)
        }
        self.timer = timer
        timer.resume()
    }
    func stop() { timer?.cancel(); timer = nil }
}
#endif
