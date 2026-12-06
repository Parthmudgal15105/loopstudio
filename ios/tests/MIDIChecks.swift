import AudioToolbox
import CoreMIDI
import AVFoundation

@main struct MIDIChecks {
 @MainActor static func main() async throws {
  let studio=Studio()
  let legacy=Data(#"{"id":"58148B68-851F-4D7E-A834-98532B28EE41","name":"Guitar","file":"old.wav","muted":false,"volume":1}"#.utf8)
  let legacyLayer=try JSONDecoder().decode(Layer.self,from:legacy)
  assert(legacyLayer.midi==nil)
  let settings=try JSONDecoder().decode(RecordingSettings.self,from:Data(#"{"input":"","output":"","bars":0,"metronome":false,"countIn":false}"#.utf8))
  assert(settings.source==nil && settings.sound==nil)
  studio.inputUID="test-guitar-interface";studio.inputChannel=1
  studio.captureSource="Voice";assert(studio.inputUID.isEmpty && studio.inputChannel==0)
  studio.captureSource="Guitar";assert(studio.inputUID=="test-guitar-interface" && studio.inputChannel==1)
  studio.inputUID=""

  var parser=MIDIStreamParser()
  assert(parser.feed([0x90,60]).isEmpty)
  let parsed=parser.feed([0xf8,100,64,80,0x80,60,0,64,0])
  assert(parsed.count==4 && parsed[0].0==0x90 && parsed[0].1==60 && parsed[1].1==64 && parsed[2].0==0x80)
  assert(parser.feed([0xf0,1,2,3,0xf7,60,1]).isEmpty)
  let take=MIDITake(events:[MIDIMessage(seconds:0.1,status:0x90,data1:60,data2:97),MIDIMessage(seconds:0.8,status:0x80,data1:60,data2:0)],duration:1,bpm:120,meter:"4/4",program:0)
  let cropped=take.window(start:0.4,end:0.7)
  assert(cropped.noteCount==1 && cropped.events.first{$0.command==0x90}?.seconds==0)
  assert(abs(cropped.events.first{$0.command==0x80}!.seconds-0.3)<0.00001)
  let repeated=take.window(start:0,end:3,repeating:true)
  assert(repeated.noteCount==3)
  assert(repeated.events.filter{$0.command==0x90}.map{$0.seconds}==[0.1,1.1,2.1])
  assert(take.window(start:0.6,end:1.2,repeating:true).noteCount==2)
  let pedal=MIDITake(events:[MIDIMessage(seconds:0,status:0xb0,data1:64,data2:127),MIDIMessage(seconds:0.1,status:0x90,data1:64,data2:70),MIDIMessage(seconds:0.2,status:0x80,data1:64,data2:0),MIDIMessage(seconds:0.9,status:0xb0,data1:64,data2:0)],duration:1,bpm:90,meter:"3/4",program:0)
  let sustained=pedal.window(start:0.5,end:0.8)
  assert(sustained.noteCount==1 && sustained.events.contains{$0.command==0xb0 && $0.data1==64 && $0.data2==127 && $0.seconds==0})
  let midiURL=studio.root.appendingPathComponent("cropped.mid")
  try cropped.write(to:midiURL)
  let notes=try readNotes(midiURL)
  assert(notes.count==1 && abs(Double(notes[0].duration)-0.6)<0.001)
  let repeatedNotes=try readNotes(write(repeated,to:studio.root.appendingPathComponent("repeated.mid")))
  assert(repeatedNotes.count==3)

  let stereo=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
  let captureURL=studio.root.appendingPathComponent("stereo.wav")
  let capture=try PianoCapture(url:captureURL,format:stereo,start:10,duration:0.25)
  let buffer=AVAudioPCMBuffer(pcmFormat:stereo,frameCapacity:8820)!
  buffer.frameLength=8820
  for channel in 0..<2{for frame in 0..<8820{buffer.floatChannelData![channel][frame]=Float(sin(Double(frame)*0.04))*Float(channel+1)*0.1}}
  capture.consume(buffer,at:9.95);capture.consume(buffer,at:10.15)
  assert(abs(capture.finish()-0.25)<0.000001)
  let written=try AVAudioFile(forReading:captureURL)
  assert(written.length==11025 && written.processingFormat.channelCount==2 && peak(captureURL)>0.1)
  print("PASS: legacy libraries, MIDI stream/running status, held-note and sustain trimming, loop repetition, independent MIDI import, exact stereo audio frame limits.")

  // Exercise the native sampler offline, so every shipped sound is actually playable.
  for sound in SoundLibrary.available {
   let engine=AVAudioEngine();let sampler=AVAudioUnitSampler();engine.attach(sampler)
   engine.connect(sampler,to:engine.mainMixerNode,format:stereo)
   try sampler.loadSoundBankInstrument(at:sound.url!,program:sound.program,bankMSB:UInt8(kAUSampler_DefaultMelodicBankMSB),bankLSB:0)
   try engine.enableManualRenderingMode(.offline,format:stereo,maximumFrameCount:1024)
   try engine.start();sampler.startNote(60,withVelocity:100,onChannel:0)
   let rendered=AVAudioPCMBuffer(pcmFormat:stereo,frameCapacity:1024)!
   var maximum:Float=0
   for _ in 0..<40{
    let status=try engine.renderOffline(1024,to:rendered)
    if status == .success{for channel in 0..<2{for i in 0..<Int(rendered.frameLength){maximum=max(maximum,abs(rendered.floatChannelData![channel][i]))}}}
   }
   engine.stop();assert(maximum>0.00001,"Silent sound: \(sound.name)")
   print("PASS: \(sound.name) renders with Apple's sampler (peak \(maximum)).")
  }

  // A virtual CoreMIDI keyboard covers the real input port, live synth, recording,
  // automatic overdub limit, persistence, trim, and WAV + MIDI export together.
  studio.piano.soundID="system"
  studio.captureSource="Piano MIDI"
  assert(studio.piano.running,studio.error)
  studio.piano.engine.mainMixerNode.outputVolume=0.06
  var client:MIDIClientRef=0;var endpoint:MIDIEndpointRef=0
  assert(MIDIClientCreateWithBlock("Bounce Test Keyboard" as CFString,&client,nil)==noErr)
  assert(MIDISourceCreate(client,"Bounce Test Keys" as CFString,&endpoint)==noErr)
  defer{MIDIEndpointDispose(endpoint);MIDIClientDispose(client);studio.piano.shutdown()}
  studio.piano.refreshSources()
  assert(studio.piano.sources.contains{$0.endpoint==endpoint})
  studio.record()
  assert(studio.recording,studio.error)
  try await Task.sleep(nanoseconds:300_000_000)
  send(endpoint,[0x90,60,101])
  try await Task.sleep(nanoseconds:220_000_000)
  send(endpoint,[0xb0,64,127]);send(endpoint,[0x80,60,0])
  try await Task.sleep(nanoseconds:120_000_000)
  send(endpoint,[0xb0,64,0])
  try await Task.sleep(nanoseconds:120_000_000)
  studio.stopRecording()
  assert(studio.error.isEmpty,studio.error)
  let first=studio.current!.layers[0]
  assert(first.midi?.noteCount==1 && first.source=="Piano MIDI")
  assert(first.midi!.events.contains{$0.command==0xb0 && $0.data1==64 && $0.data2==127})
  assert(peak(studio.root.appendingPathComponent(first.file))>0.00001)
  let duration=studio.length
  assert(duration>0.35 && duration<1)
  studio.record()
  try await Task.sleep(nanoseconds:260_000_000)
  send(endpoint,[0x90,67,86])
  try await Task.sleep(nanoseconds:150_000_000)
  send(endpoint,[0x80,67,0])
  try await Task.sleep(nanoseconds:UInt64((duration+0.35)*1_000_000_000))
  assert(!studio.recording && studio.current!.layers.count==2,studio.error)
  studio.stopPlayers()
  let second=studio.current!.layers[1]
  let audio=try AVAudioFile(forReading:studio.root.appendingPathComponent(second.file))
  assert(abs(Double(audio.length)/audio.processingFormat.sampleRate-duration)<0.00001)
  let id=studio.selected!
  studio.saveTrim(start:0.1,end:0.4);studio.stopPlayers()
  assert(studio.error.isEmpty && abs(studio.length-0.3)<0.00001,studio.error)
  assert(studio.current!.layers.allSatisfy{$0.midi != nil})
  let folder=studio.root.appendingPathComponent("logic-export")
  try studio.exportTo(folder)
  let exportedNotes=try readNotes(folder.appendingPathComponent(studio.stemName(0,studio.current!.layers[0])+".mid"))
  assert(exportedNotes.count==1)
  assert(peak(folder.appendingPathComponent(studio.stemName(0,studio.current!.layers[0])+".wav"))>0.00001)
  let reloaded=Studio()
  assert(reloaded.ideas.first{$0.id==id}!.layers[0].midi != nil)
  assert(reloaded.captureSource=="Piano MIDI")
  studio.newIdea();studio.edit{$0.bpm=240};studio.recordBars=1;studio.countIn=true;studio.metronome=true
  studio.record();assert(studio.recording)
  try await Task.sleep(nanoseconds:220_000_000)
  send(endpoint,[0x90,48,90])
  try await Task.sleep(nanoseconds:100_000_000);send(endpoint,[0x80,48,0])
  try await Task.sleep(nanoseconds:1_050_000_000);send(endpoint,[0x90,72,100])
  try await Task.sleep(nanoseconds:170_000_000);send(endpoint,[0x80,72,0])
  try await Task.sleep(nanoseconds:900_000_000)
  assert(!studio.recording && studio.current!.layers.count==1,studio.error);studio.stopPlayers()
  let counted=studio.current!.layers[0]
  assert(counted.midi?.noteCount==1 && counted.midi!.events.first{$0.command==0x90}!.data1==72)
  let fixed=try AVAudioFile(forReading:studio.root.appendingPathComponent(counted.file))
  assert(fixed.length==Int64(fixed.processingFormat.sampleRate))
  print("PASS: virtual MIDI input → live piano → WAV and MIDI → automatic aligned overdub → trim → Logic export → reload; one-bar count-in/metronome with exact frame limit.")

  // AVAudioEngine stops itself when its output device or format changes, while the instrument still looked ready.
  // A take on that stopped engine used to run past its length and end as "The take was empty".
  studio.countIn=false;studio.metronome=false
  studio.newIdea();studio.edit{$0.bpm=240};studio.recordBars=1
  studio.piano.engine.stop();assert(studio.piano.running && !studio.piano.engine.isRunning)
  studio.record();assert(studio.recording && studio.piano.engine.isRunning,studio.error)
  try await Task.sleep(nanoseconds:1_600_000_000)
  assert(!studio.recording && studio.current!.layers.count==1 && studio.error.isEmpty,studio.error);studio.stopPlayers()
  // A change during a take ends it with a message, keeps the audio so far, and brings the instrument back.
  studio.newIdea();studio.recordBars=0;studio.record();assert(studio.recording,studio.error)
  try await Task.sleep(nanoseconds:400_000_000);send(endpoint,[0x90,64,90]);try await Task.sleep(nanoseconds:200_000_000);send(endpoint,[0x80,64,0])
  studio.piano.engine.stop();NotificationCenter.default.post(name:.AVAudioEngineConfigurationChange,object:studio.piano.engine)
  try await Task.sleep(nanoseconds:500_000_000)
  assert(!studio.recording && studio.error.contains("audio output changed") && studio.current!.layers.count==1,studio.error)
  assert(studio.current!.layers[0].midi?.noteCount==1);studio.error="";studio.stopPlayers()
  assert(studio.piano.running && studio.piano.engine.isRunning,"instrument restarted after the change")
  // With the notification missed, the watchdog still ends the take, never later than a few seconds, and keeps the notes when no audio arrived.
  studio.newIdea();studio.recordBars=4;studio.record();assert(studio.recording,studio.error);studio.piano.engine.stop()
  try await Task.sleep(nanoseconds:250_000_000);send(endpoint,[0x90,62,80]);try await Task.sleep(nanoseconds:150_000_000);send(endpoint,[0x80,62,0])
  try await Task.sleep(nanoseconds:2_600_000_000)
  assert(!studio.recording && studio.error.contains("No audio is coming from the instrument") && studio.current!.layers.isEmpty,studio.error)
  let saved=studio.error.components(separatedBy:"saved as ").last!.components(separatedBy:" in the library").first!
  let savedNotes=saved.hasSuffix(".mid") ? try readNotes(studio.root.appendingPathComponent(saved)):[];assert(savedNotes.count==1,studio.error);studio.error=""
  try await Task.sleep(nanoseconds:200_000_000);assert(studio.piano.engine.isRunning,"instrument restarted after the stall")
  print("PASS: a stopped instrument engine restarts before recording; an output change mid-take stops with a message, keeps the audio and notes, and restarts the instrument; a silent tap is caught by the watchdog and the notes are saved.")

  // Repeated cycles: exact one-bar takes at 300 BPM, with the output changing between some of them.
  for cycle in 0..<12{
   studio.newIdea();studio.edit{$0.bpm=300};studio.recordBars=1
   if cycle%4==3{studio.piano.engine.stop();NotificationCenter.default.post(name:.AVAudioEngineConfigurationChange,object:studio.piano.engine);try await Task.sleep(nanoseconds:300_000_000);assert(studio.piano.engine.isRunning,"cycle \(cycle): restarted")}
   studio.record();assert(studio.recording,"cycle \(cycle): \(studio.error)")
   try await Task.sleep(nanoseconds:250_000_000);send(endpoint,[0x90,UInt8(60+cycle),90]);try await Task.sleep(nanoseconds:100_000_000);send(endpoint,[0x80,UInt8(60+cycle),0])
   try await Task.sleep(nanoseconds:1_000_000_000)
   assert(!studio.recording && studio.current!.layers.count==1 && studio.error.isEmpty,"cycle \(cycle): \(studio.error)");studio.stopPlayers()
   let layer=studio.current!.layers[0];let take=try AVAudioFile(forReading:studio.root.appendingPathComponent(layer.file))
   assert(take.length==Int64((take.processingFormat.sampleRate*0.8).rounded()) && layer.midi?.noteCount==1,"cycle \(cycle): \(take.length) frames")
  }
  let leftJournals=(try? FileManager.default.contentsOfDirectory(atPath:studio.root.appendingPathComponent("Takes in progress").path)) ?? [];assert(leftJournals.isEmpty,"\(leftJournals)")
  print("PASS: 12 repeated one-bar MIDI takes, with output changes between cycles, each save exactly 0.8 s and their notes; no take journal is left behind.")
  studio.captureSource="Voice"
  assert(!studio.piano.running)
  print("PASS: independent Guitar/Voice routes; source switching releases the instrument.")
 }

 static func write(_ take:MIDITake,to url:URL)throws->URL{try take.write(to:url);return url}
 static func peak(_ url:URL)->Float{
  let file=try! AVAudioFile(forReading:url)
  let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
  try! file.read(into:buffer);var maximum:Float=0
  for channel in 0..<Int(buffer.format.channelCount){for i in 0..<Int(buffer.frameLength){maximum=max(maximum,abs(buffer.floatChannelData![channel][i]))}}
  return maximum
 }
 static func send(_ endpoint:MIDIEndpointRef,_ bytes:[UInt8]){
  var list=MIDIPacketList()
  withUnsafeMutablePointer(to:&list){pointer in
   let packet=MIDIPacketListInit(pointer)
   bytes.withUnsafeBufferPointer{data in
    _ = MIDIPacketListAdd(pointer,MemoryLayout<MIDIPacketList>.size,packet,0,bytes.count,data.baseAddress!)
   }
   assert(MIDIReceived(endpoint,pointer)==noErr)
  }
 }
 static func readNotes(_ url:URL)throws->[MIDINoteMessage]{
  var sequence:MusicSequence?
  assert(NewMusicSequence(&sequence)==noErr)
  defer{DisposeMusicSequence(sequence!)}
  assert(MusicSequenceFileLoad(sequence!,url as CFURL,.midiType,[])==noErr)
  var count:UInt32=0;MusicSequenceGetTrackCount(sequence!,&count)
  var notes:[MIDINoteMessage]=[]
  for index in 0..<count{
   var track:MusicTrack?;MusicSequenceGetIndTrack(sequence!,index,&track)
   var iterator:MusicEventIterator?;NewMusicEventIterator(track!,&iterator)
   defer{DisposeMusicEventIterator(iterator!)}
   var more:DarwinBoolean=false;MusicEventIteratorHasCurrentEvent(iterator!,&more)
   while more.boolValue{
    var time:MusicTimeStamp=0;var type:MusicEventType=0;var data:UnsafeRawPointer?;var length:UInt32=0
    MusicEventIteratorGetEventInfo(iterator!,&time,&type,&data,&length)
    if type==kMusicEventType_MIDINoteMessage{notes.append(data!.assumingMemoryBound(to:MIDINoteMessage.self).pointee)}
    MusicEventIteratorNextEvent(iterator!);MusicEventIteratorHasCurrentEvent(iterator!,&more)
   }
  }
  return notes
 }
}
