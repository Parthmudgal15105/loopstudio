import AVFoundation
import AudioUnit

// Runs from inside a copy of the built app, so Bundle.main is that app and only its packaged sounds can be found.
@main struct PackagedSoundsCheck {
 @MainActor static func main()throws {
  func check(_ condition:Bool,_ message:String){if !condition{print("FAIL: \(message)");exit(1)}}
  check(ProcessInfo.processInfo.environment["BOUNCE_SOUNDS_DIR"]==nil,"BOUNCE_SOUNDS_DIR must be unset")
  let packaged=Bundle.main.resourceURL!.appendingPathComponent("Sounds").resolvingSymlinksInPath().path+"/"
  check(SoundLibrary.available.map(\.id)==SoundLibrary.sounds.map(\.id) && SoundLibrary.sounds.count==8,"all eight instruments are available")
  for notice in ["README.md","SalamanderGrandPiano-Readme.txt","UprightPianoKW-Readme.txt","UprightPianoKW-CC0.txt","MuseScore_General_License.md","MuseScore_General_Readme.md","MuseScore_General_Sample_Sources.csv"]{
   check(SoundLibrary.locate(notice)?.resolvingSymlinksInPath().path.hasPrefix(packaged)==true,"\(notice) is packaged")
  }
  let stereo=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
  for sound in SoundLibrary.sounds {
   guard let url=sound.url else{check(false,"\(sound.name) has no sound bank");return}
   check(url.resolvingSymlinksInPath().path.hasPrefix(packaged),"\(sound.name) loads from the app bundle, not \(url.path)")
   // Same sampler, program and bank as MIDIPiano.loadSound.
   let engine=AVAudioEngine();let sampler=AVAudioUnitSampler();engine.attach(sampler)
   engine.connect(sampler,to:engine.mainMixerNode,format:stereo)
   try sampler.loadSoundBankInstrument(at:url,program:sound.program,bankMSB:UInt8(kAUSampler_DefaultMelodicBankMSB),bankLSB:0)
   try engine.enableManualRenderingMode(.offline,format:stereo,maximumFrameCount:1024)
   try engine.start();sampler.startNote(60,withVelocity:100,onChannel:0)
   let rendered=AVAudioPCMBuffer(pcmFormat:stereo,frameCapacity:1024)!
   var maximum:Float=0
   for _ in 0..<40{if try engine.renderOffline(1024,to:rendered) == .success{for channel in 0..<2{for i in 0..<Int(rendered.frameLength){maximum=max(maximum,abs(rendered.floatChannelData![channel][i]))}}}}
   engine.stop();check(maximum>0.00001,"\(sound.name) is silent")
   print("PASS: \(sound.name) renders from \(url.lastPathComponent) in the app bundle (peak \(maximum)).")
  }
  print("PASS: all eight instruments and their license notices come only from the packaged app resources.")
 }
}
