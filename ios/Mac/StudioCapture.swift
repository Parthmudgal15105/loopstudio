import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreAudio
import AudioUnit

extension Studio {
 func refreshDevices(){devices=AudioDevices.list()}
 func validateDevices()throws{refreshDevices();if captureSource != "Piano MIDI" && !inputUID.isEmpty && !devices.contains(where:{$0.id==inputUID && $0.input}){throw NSError(domain:"Bounce",code:3,userInfo:[NSLocalizedDescriptionKey:"Your selected input is disconnected. Choose an input in Options."])};if !outputUID.isEmpty && !devices.contains(where:{$0.id==outputUID && $0.output}){throw NSError(domain:"Bounce",code:4,userInfo:[NSLocalizedDescriptionKey:"Your selected output is disconnected. Choose an output in Options."])}}
 func configureSource(){guard !recording else{return};stopInputCheck();NSApp?.keyWindow?.makeFirstResponder(nil);if captureSource=="Piano MIDI"{do{try preparePiano()}catch{self.error="Could not start piano: \(error.localizedDescription)"}}else{piano.stop()}}
 func preparePiano()throws{try validateDevices();try piano.start(outputDevice:devices.first{$0.id==outputUID && $0.output}?.deviceID)}
 func stopInputCheck(){pendingInputCheck=nil;inputMonitor?.stop();inputMonitor=nil;checkingInput=false;level=0}
 // With no window left there is no visible recording indicator or stop button, so finish and save the take.
 func windowClosed(last:Bool){if last{pendingRecord=nil};stopInputCheck();if last && recording{stopRecording()};piano.silence()}
 func toggleInputCheck(){if checkingInput || pendingInputCheck != nil{stopInputCheck();return};guard !recording else{return};switch microphoneStatus(){case .authorized:startInputCheck();case .notDetermined:let token=UUID();pendingInputCheck=token;requestMicrophone{allowed in Task{@MainActor in guard self.pendingInputCheck==token else{return};self.pendingInputCheck=nil;if allowed{self.startInputCheck()}else{self.error="Enable microphone access in System Settings → Privacy & Security → Microphone."}}};default:error="Enable microphone access in System Settings → Privacy & Security → Microphone."}}
 func startInputCheck(){guard !recording,!checkingInput else{return};do{try validateDevices();let monitor=CaptureRecorder(url:root.appendingPathComponent("input-check.wav"),inputDevice:devices.first{$0.id==inputUID && $0.input}?.deviceID,channel:inputChannel);inputMonitor=monitor;try monitor.prepareToRecord(meterOnly:true);try monitor.startMetering();checkingInput=true}catch{stopInputCheck();self.error="Input check failed: \(error.localizedDescription)"}}
 func record(){if recording{stopRecording();return};guard pendingRecord==nil else{return};if captureSource=="Piano MIDI"{beginRecording();return};switch microphoneStatus(){case .authorized:beginRecording();case .notDetermined:let token=UUID();pendingRecord=token;requestMicrophone{allowed in Task{@MainActor in guard self.pendingRecord==token else{return};self.pendingRecord=nil;if allowed{self.beginRecording()}else{self.error="Microphone access is required. Enable LoopStudio in System Settings → Privacy & Security → Microphone."}}};default:error="Microphone access is disabled. Enable LoopStudio in System Settings → Privacy & Security → Microphone."}}
 func beginRecording(){
  guard !recording else{return}
  stopInputCheck();stopTrimPreview();stopPlayers()
  if current==nil{newIdea()}
  let url=root.appendingPathComponent(UUID().uuidString+".wav")
  do{
   try validateDevices()
   takeSource=captureSource
   if takeSource=="Piano MIDI"{try preparePiano()}
   let lead=0.15+(countIn ? barSeconds:0)
   recordStarted=Date().addingTimeInterval(lead)
   let start=AVAudioTime.seconds(forHostTime:mach_absolute_time())+lead
   let duration=takeDuration
   if takeSource=="Piano MIDI"{
    try piano.beginCapture(url:url,start:start,duration:duration,bpm:current?.bpm ?? 90,meter:current?.meter ?? "4/4"){[weak self] id,failure in
     guard let self,self.recording,self.piano.capture?.id==id else{return}
     self.stopRecording(continueLoop:failure==nil && duration != nil)
     if let failure{self.error="Recording stopped: \(failure)"+(self.error.isEmpty ? "":"\n\n"+self.error)}
    }
   }else{
    let r=CaptureRecorder(url:url,inputDevice:devices.first{$0.id==inputUID && $0.input}?.deviceID,channel:inputChannel)
    recorder=r;try r.prepareToRecord()
    r.completion={[weak self,weak r] failure in
     guard let self,let r,self.recorder===r,self.recording else{return}
     self.stopRecording(continueLoop:failure==nil && duration != nil)
     if let failure{self.error="Recording stopped: \(failure)"}
    }
    // Audio input setup can take time; schedule after it is ready.
    recordStarted=Date().addingTimeInterval(lead)
    try r.record(atTime:r.deviceCurrentTime+lead,duration:duration)
   }
   try JSONEncoder().encode(TakeJournal(file:url.lastPathComponent,project:current?.id ?? UUID(),source:takeSource,name:takeSource=="Piano MIDI" ? piano.sound.name:takeSource,started:recordStarted)).write(to:journalURL(url.lastPathComponent),options:.atomic)
   recordingURL=url;position=0;overdubbing = !players.isEmpty
   if overdubbing{setLoop(true)}
   let remaining=max(0,recordStarted.timeIntervalSinceNow)
   if countIn || metronome{
    try prepareCountIn()
    if let click=countPlayer{click.numberOfLoops=metronome ? -1:0;click.play(atTime:click.deviceCurrentTime+max(0,remaining-(countIn ? barSeconds:0)))}
   }
   for p in players.values{p.currentTime=0;p.numberOfLoops=looping ? -1:0;p.play(atTime:p.deviceCurrentTime+max(0,recordStarted.timeIntervalSinceNow))}
   playing=overdubbing;recordSeconds=0;recording=true
  }catch{
   recorder?.stop();recorder=nil;_ = piano.finishCapture();recordingURL=nil;countPlayer?.stop();stopPlayers();recording=false;overdubbing=false
   try? FileManager.default.removeItem(at:url);try? FileManager.default.removeItem(at:journalURL(url.lastPathComponent))
   self.error="Recording failed: \(error.localizedDescription)"
  }
 }
 func fitTake(_ url:URL,to seconds:Double)throws{let input=try AVAudioFile(forReading:url);let frames=AVAudioFramePosition((seconds*input.processingFormat.sampleRate).rounded());guard input.length != frames else{return};let temporary=url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".wav");do{let output=try AVAudioFile(forWriting:temporary,settings:input.fileFormat.settings,commonFormat:.pcmFormatFloat32,interleaved:false);var remaining=frames;while remaining>0{let n=AVAudioFrameCount(min(65536,remaining));let buffer=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:n)!;let available=min(Int64(n),input.length-input.framePosition);buffer.frameLength=n;if let data=buffer.floatChannelData{for c in 0..<Int(buffer.format.channelCount){data[c].initialize(repeating:0,count:Int(n))}};if available>0{try input.read(into:buffer,frameCount:AVAudioFrameCount(available));buffer.frameLength=n};try output.write(from:buffer);remaining-=Int64(n)}};do{_ = try FileManager.default.replaceItemAt(url,withItemAt:temporary)}catch{try? FileManager.default.removeItem(at:temporary);throw error}}
 func stopRecording(continueLoop:Bool=false){
  countPlayer?.stop();recorder?.stop()
  var midi=piano.finishCapture()
  stopPlayers();recording=false
  guard let url=recordingURL else{return}
  // The journal stays until the take is saved in the library or there is nothing to recover, so a failed save is recovered at the next launch.
  var settled=false
  defer{recorder=nil;recordingURL=nil;if settled{try? FileManager.default.removeItem(at:journalURL(url.lastPathComponent))}}
  if Date()<recordStarted{try? FileManager.default.removeItem(at:url);settled=true;return}
  do{
   let file=try AVAudioFile(forReading:url)
   guard file.length>0 else{settled=true;throw NSError(domain:"Bounce",code:6,userInfo:[NSLocalizedDescriptionKey:"The take was empty. Try recording again."])}
   if let duration=anchorDuration{try fitTake(url,to:duration)}
   if let take=midi{
    let audio=try AVAudioFile(forReading:url)
    midi=take.window(start:0,end:Double(audio.length)/audio.processingFormat.sampleRate)
   }
  }catch{
   self.error="Could not finish this layer: \(error.localizedDescription)"
   // The notes are kept even when the instrument audio failed.
   let notes=url.deletingPathExtension().appendingPathExtension("mid")
   if let midi,midi.noteCount>0,(try? midi.write(to:notes)) != nil{self.error+="\n\nThe notes you played were saved as \(notes.lastPathComponent) in the library folder (Help → LoopStudio Privacy & Help)."}
   return
  }
  if let midi{do{try midi.write(to:url.deletingPathExtension().appendingPathExtension("mid"))}catch{self.error="Audio saved; MIDI export needs retrying: \(error.localizedDescription)"}}
  let base=takeSource=="Piano MIDI" ? piano.sound.name : takeSource
  settled=edit{idea in
   let count=idea.layers.filter{$0.source==takeSource || $0.name==base}.count+1
   idea.layers.append(Layer(name:count==1 ? base:"\(base) \(count)",file:url.lastPathComponent,source:takeSource,midi:midi))
   if idea.file.isEmpty{idea.file=url.lastPathComponent}
  }
  if let id=selected{select(id)}
  if continueLoop{setLoop(true);position=0;startPlayers()}
 }
 // Beats left in the count-in, counted down from the meter's top number.
 func countInBeats(remaining:Double)->Int{MusicMath.countInBeats(countIn:countIn,remaining:remaining,beatSeconds:beatSeconds,meterParts:meterParts)}
}
