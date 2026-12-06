import SwiftUI
import CoreAudio
import AVFoundation

// Drives a real SwiftUI window, with the app's own Lifecycle and Content, through the ways a person closes it or quits.
// Each stage is a separate launch (WINDOW_STAGE); "after-quit" reopens the library left by "quit".
@main struct WindowCloseChecks:App {
 @NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle
 @StateObject var studio=Studio()
 static var started=false
 var body:some Scene{WindowGroup("Bounce"){Content(studio:studio).onAppear{
  lifecycle.studio=studio;lifecycle.installShortcuts()
  guard !WindowCloseChecks.started else{return};WindowCloseChecks.started=true
  Task{@MainActor in await WindowCloseChecks.run(studio)}
 }}}

 @MainActor static func run(_ s:Studio)async{
  DispatchQueue.main.asyncAfter(deadline:.now()+30){print("FAIL: \(stage) timed out");exit(1)}
  try? await Task.sleep(nanoseconds:600_000_000)
  check(s.root.path==ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"],"disposable library")
  if stage=="after-quit"{
   let layers=s.ideas.first?.layers ?? []
   check(layers.count==1 && layers[0].midi?.noteCount==3 && journals(s).isEmpty && s.error.isEmpty,"quit while recording saved the take: \(layers.map(\.name)) \(s.error)")
   pass("Quit during a MIDI recording stops, saves the take with its notes, and leaves nothing to recover.")
  }
  s.metronome=false;s.recordBars=0;s.countIn=stage=="count-in"
  if stage=="microphone"{
   guard let microphone=AudioDevices.list().first(where:{$0.input && $0.inputChannels>0 && transport($0.deviceID)==kAudioDeviceTransportTypeBuiltIn}) else{print("SKIP: no built-in microphone.");exit(0)}
   s.microphoneStatus={.authorized};s.captureSource="Guitar";s.inputUID=microphone.id
  }else{s.piano.soundID="system";s.captureSource="Piano MIDI";s.piano.engine.mainMixerNode.outputVolume=0.05}
  s.newIdea();if stage=="count-in"{s.edit{$0.bpm=60}}
  s.record();check(s.recording,"\(stage): recording started: \(s.error)")
  if stage=="count-in"{try? await Task.sleep(nanoseconds:400_000_000)}
  else{try? await Task.sleep(nanoseconds:200_000_000);for note:UInt8 in [60,64,67]{if stage != "microphone"{s.piano.note(note,down:true)};try? await Task.sleep(nanoseconds:250_000_000);if stage != "microphone"{s.piano.note(note,down:false)}}}
  guard let window=mainWindows().first else{check(false,"no window");return}
  if stage=="quit"{NSApp.terminate(nil);return}
  if stage=="sheets"{
   // Alerts and sheets close while recording; they are not the last window.
   let alert=NSAlert();alert.messageText="Check";alert.beginSheetModal(for:window){_ in}
   try? await Task.sleep(nanoseconds:400_000_000);window.endSheet(alert.window)
   s.showingPrivacy=true;try? await Task.sleep(nanoseconds:600_000_000);s.showingPrivacy=false;try? await Task.sleep(nanoseconds:600_000_000)
   check(s.recording && mainWindows().count==1,"\(stage): closing an alert and a sheet keeps the recording going")
  }
  if stage=="microphone"{window.close()}else{window.performClose(nil)}   // File → Close and the close button both perform a close
  try? await Task.sleep(nanoseconds:400_000_000)
  check(mainWindows().isEmpty && !s.recording && s.recorder==nil && s.piano.capture==nil && journals(s).isEmpty,"\(stage): closing the last window ended the recording (recording=\(s.recording))")
  let layers=s.current?.layers ?? []
  if stage=="count-in"{
   check(layers.isEmpty && s.error.isEmpty && !(try! FileManager.default.contentsOfDirectory(atPath:s.root.path)).contains{$0.hasSuffix(".wav") && $0 != "count-in.wav"},"\(stage): no take saved before recording began")
   pass("closing the last window during the count-in stops it and saves nothing.")
  }
  check(layers.count==1 && s.error.isEmpty,"\(stage): one layer saved: \(layers.map(\.name)) \(s.error)")
  let file=try! AVAudioFile(forReading:s.root.appendingPathComponent(layers[0].file))
  check(Double(file.length)/file.processingFormat.sampleRate>0.5 && (stage=="microphone" || layers[0].midi?.noteCount==3),"\(stage): saved \(file.length) frames")
  pass("closing the last real SwiftUI window\(stage=="sheets" ? " (after an alert and a sheet)":"") stops the \(stage=="microphone" ? "microphone, releasing the input,":"MIDI recording") and saves the take.")
 }
 static var stage:String{ProcessInfo.processInfo.environment["WINDOW_STAGE"] ?? "midi"}
 @MainActor static func mainWindows()->[NSWindow]{NSApp.windows.filter{$0.isVisible && $0.sheetParent==nil && !($0 is NSPanel) && $0.canBecomeMain}}
 @MainActor static func journals(_ s:Studio)->[String]{(try? FileManager.default.contentsOfDirectory(atPath:s.root.appendingPathComponent("Takes in progress").path)) ?? []}
 static func transport(_ id:AudioDeviceID)->UInt32{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyTransportType,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var value:UInt32=0;var size=UInt32(MemoryLayout<UInt32>.size);_ = AudioObjectGetPropertyData(id,&a,0,nil,&size,&value);return value}
 static func pass(_ message:String)->Never{print("PASS: \(stage): \(message)");exit(0)}
 static func check(_ condition:Bool,_ message:String){if !condition{print("FAIL: \(message)");exit(1)}}
}
