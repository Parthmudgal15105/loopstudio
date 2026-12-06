import Foundation
import AVFoundation
import AudioToolbox

// Renders middle C offline with every iOS sound, from the same bank files and programs the iOS app bundles.
@main struct IOSSoundRenderChecks {
    static func main() throws {
        let sounds = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Sounds", isDirectory: true)
        precondition(IOSInstrumentSound.sounds.count == 7 && Set(IOSInstrumentSound.sounds.map(\.id)).count == 7)
        precondition(Set(IOSInstrumentSound.sounds.map(\.bank)) == ["UprightPianoKW", "MuseScore_General"], "iOS must use only the two approved banks")
        for sound in IOSInstrumentSound.sounds {
            let engine = AVAudioEngine()
            let sampler = AVAudioUnitSampler()
            engine.attach(sampler)
            engine.connect(sampler, to: engine.mainMixerNode, format: nil)
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
            try sampler.loadSoundBankInstrument(at: sounds.appendingPathComponent(sound.bank + ".sf2"), program: sound.program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
            sampler.startNote(60, withVelocity: 100, onChannel: 0)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
            var peak: Float = 0
            for _ in 0..<12 {
                guard try engine.renderOffline(4096, to: buffer) == .success, let data = buffer.floatChannelData else { fatalError("\(sound.name): render failed") }
                for channel in 0..<2 { for index in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[channel][index])) } }
            }
            sampler.stopNote(60, onChannel: 0)
            engine.stop()
            precondition(peak > 0.01, "\(sound.name) (\(sound.bank) program \(sound.program)) rendered silence, peak \(peak)")
            print("  \(sound.name): peak \(String(format: "%.3f", peak))")
        }
        print("PASS iOS sounds: all 7 load from the two bundled banks and play")
    }
}
