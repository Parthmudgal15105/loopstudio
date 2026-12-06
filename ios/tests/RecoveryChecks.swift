import CoreAudio
import CryptoKit

// A forced quit runs no shutdown code, so this re-runs itself as a child that records through Studio and is killed with SIGKILL;
// the parent then opens the same disposable library as the next launch would.
@main struct RecoveryChecks {
 @MainActor static func main() async throws {
  if let stage=ProcessInfo.processInfo.environment["RECOVERY_CHILD"]{try await child(stage);return}
  let base=URL(fileURLWithPath:ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!,isDirectory:true)

  for (stage,name) in [("midi-free","System Piano"),("midi-fixed","System Piano")]+(builtInMicrophone()==nil ? []:[("microphone","Guitar")]){
   let dir=base.appendingPathComponent(stage);let fixture=try seed(dir)
   try forceQuit(stage,dir)
   let journal=try journals(dir);check(journal.count==1,"\(stage): one take journal left by the forced quit")
   let take=try JSONDecoder().decode(TakeJournal.self,from:Data(contentsOf:journal[0]));let original=dir.appendingPathComponent(take.file);let originalHash=try hash(original)
   check(try TakeRepair.layout(original).declared==0,"\(stage): the killed take's WAV header was never finalized")
   let s=Studio(),target=s.ideas.first{$0.title=="Target"}!
   check(s.root.path==dir.path && target.layers.count==1 && target.layers[0].name=="\(name) (recovered)" && target.layers[0].source==take.source,"\(stage): \(target.layers.map(\.name)) \(s.error)")
   check(s.error.contains("recovered") && s.error.contains("“Target”") && s.error.contains(take.file),"\(stage): \(s.error)")
   let recovered=dir.appendingPathComponent(target.layers[0].file);let file=try AVAudioFile(forReading:recovered)
   check(recovered != original && Double(file.length)/file.processingFormat.sampleRate>0.3,"\(stage): \(file.length) frames recovered")
   check(try audio(recovered)==audio(original).prefix(Int(file.length)*Int(try TakeRepair.layout(original).frameBytes)),"\(stage): recovered samples are the recorded bytes")
   check(try hash(original)==originalHash && hash(fixture.file)==fixture.hash && s.ideas.first{$0.title=="Existing"}!.layers.count==1,"\(stage): original take and existing recording unchanged")
   check(try journals(dir).isEmpty,"\(stage): journal cleared")
   // Repeated launches, including one after a crash between saving the recovery and clearing its journal, add nothing.
   let again=Studio();check(again.error.isEmpty && again.ideas.first{$0.title=="Target"}!.layers.count==1,"\(stage): second launch: \(again.error)")
   try JSONEncoder().encode(take).write(to:dir.appendingPathComponent("Takes in progress/\(take.file).json"))
   let third=Studio();check(try third.error.isEmpty && third.ideas.first{$0.title=="Target"}!.layers.count==1 && journals(dir).isEmpty,"\(stage): relaunch with stale journal: \(third.error)")
   print("PASS: \(stage): forced quit mid-take recovers \(String(format:"%.2f",Double(file.length)/file.processingFormat.sampleRate)) s as “\(name) (recovered)” from a repaired copy; original and existing recordings untouched; idempotent across launches.")
  }
  if builtInMicrophone()==nil{print("SKIP: no built-in microphone for the forced-quit microphone stage.")}

  // Killed during the count-in: nothing was recorded, which is reported truthfully and not added as a layer.
  do{
   let dir=base.appendingPathComponent("count-in");let fixture=try seed(dir)
   try forceQuit("midi-count-in",dir)
   let take=try JSONDecoder().decode(TakeJournal.self,from:Data(contentsOf:journals(dir)[0]));let leftover=dir.appendingPathComponent(take.file);let leftoverHash=try hash(leftover)
   let s=Studio()
   check(s.ideas.first{$0.title=="Target"}!.layers.isEmpty && s.error.contains("could not be recovered") && s.error.contains("count-in") && s.error.contains(take.file),s.error)
   check(try hash(leftover)==leftoverHash && hash(fixture.file)==fixture.hash && journals(dir).isEmpty && Studio().error.isEmpty,"count-in leftovers kept, reported once")
   print("PASS: forced quit during the count-in reports that no audio was written, keeps the file, adds no layer, and reports once.")
  }

  // Synthetic interrupted files cover cases a live kill cannot choose.
  do{
   let dir=base.appendingPathComponent("synthetic");let fixture=try seed(dir)
   var s=Studio();let target=s.ideas.first{$0.title=="Target"}!.id
   let cut=try interrupted(dir,"cut",frames:24000,extra:2)          // a trailing partial frame is dropped
   let closed=dir.appendingPathComponent("closed.wav");try write(closed,frames:12000)   // closed properly, then a crash before the library was saved
   let garbage=dir.appendingPathComponent("garbage.wav");try Data("not a recording".utf8).write(to:garbage)
   let orphan=try interrupted(dir,"orphan",frames:4800,extra:0)      // its sketch no longer exists
   let busy=try interrupted(dir,"busy",frames:9600,extra:0);let squatter=dir.appendingPathComponent("busy-recovered.wav");try write(squatter,frames:100);let squatterHash=try hash(squatter)
   // Same length, different audio: a file already named like the recovered copy is not this take's.
   let twin=try interrupted(dir,"twin",frames:9600,extra:0,step:0.11);let lookalike=dir.appendingPathComponent("twin-recovered.wav");try write(lookalike,frames:9600);let lookalikeHash=try hash(lookalike)
   // A copy left by an earlier attempt that holds exactly this take's audio is reused.
   let kept=try interrupted(dir,"kept",frames:7200,extra:0);_ = try TakeRepair.recover(kept,as:"kept-recovered")
   for (file,project) in [(cut,target),(closed,target),(garbage,target),(orphan,UUID()),(busy,target),(twin,target),(kept,target)]{try journal(dir,file.lastPathComponent,project)}
   try journal(dir,"missing.wav",target)
   let hashes=try [cut,closed,garbage,orphan,busy].map(hash)
   s=Studio()
   let layers=s.ideas.first{$0.id==target}!.layers
   check(layers.map(\.file).sorted()==["busy-recovered-2.wav","closed.wav","cut-recovered.wav","kept-recovered.wav","twin-recovered-2.wav"],"\(layers.map(\.file))")
   check(try hash(lookalike)==lookalikeHash && audio(dir.appendingPathComponent("twin-recovered-2.wav"))==audio(twin) && audio(lookalike) != audio(twin),"a same-length file with different audio is neither reused nor overwritten")
   check(!FileManager.default.fileExists(atPath:dir.appendingPathComponent("kept-recovered-2.wav").path),"an identical earlier copy is reused")
   check(try AVAudioFile(forReading:dir.appendingPathComponent("cut-recovered.wav")).length==24000 && AVAudioFile(forReading:dir.appendingPathComponent("busy-recovered-2.wav")).length==9600,"repaired lengths")
   check(try hash(squatter)==squatterHash,"an existing file with the recovered name is never overwritten")
   check(s.ideas.first{$0.title=="Recovered recording"}?.layers.map(\.file)==["orphan-recovered.wav"],"a take whose sketch is gone gets its own sketch")
   check(s.error.contains("garbage.wav") && s.error.contains("not a WAV recording") && s.error.contains("missing.wav") && s.error.contains("missing"),s.error)
   check(try [cut,closed,garbage,orphan,busy].map(hash)==hashes && hash(fixture.file)==fixture.hash,"originals unchanged")
   check(try journals(dir).isEmpty && Studio().error.isEmpty,"reported once")
   print("PASS: same-length different audio is not mistaken for the recovered copy, an identical earlier copy is reused; partial trailing frame trimmed; properly closed take reused as is; unreadable and missing files reported with their names and kept; a take whose sketch is gone gets a new sketch; existing files are never overwritten; reported once.")
  }
  do{
   let dir=base.appendingPathComponent("unsaved");_ = try seed(dir)
   let s=Studio();s.select(s.ideas.first{$0.title=="Target"}!.id)
   let take=dir.appendingPathComponent("unsaved.wav");try write(take,frames:24000);try journal(dir,take.lastPathComponent,s.selected!)
   s.recordingURL=take;s.recordStarted=Date().addingTimeInterval(-1);s.recording=true;s.takeSource="Guitar"
   try FileManager.default.setAttributes([.posixPermissions:0o500],ofItemAtPath:dir.path)   // the library cannot be saved
   s.stopRecording()
   try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:dir.path)
   check(try s.error.contains("Could not save") && journals(dir).count==1,"a failed library save keeps the journal: \(s.error)")
   let next=Studio();let layers=next.ideas.first{$0.title=="Target"}!.layers
   check(try layers.map(\.file)==["unsaved.wav"] && layers[0].name=="Guitar (recovered)" && journals(dir).isEmpty && next.error.contains("recovered"),"recovered at next launch: \(layers.map(\.file)) \(next.error)")
   print("PASS: a take whose library save fails keeps its journal and is recovered at the next launch.")
  }
 }

 // Records through Studio, then is killed without any chance to finish the take.
 @MainActor static func child(_ stage:String)async throws{
  let s=Studio();s.select(s.ideas.first{$0.title=="Target"}!.id);s.metronome=false;s.countIn=stage=="midi-count-in";s.recordBars=stage=="midi-fixed" ? 4:0
  if stage=="microphone"{s.microphoneStatus={.authorized};s.captureSource="Guitar";s.inputUID=builtInMicrophone()!}
  else{s.piano.soundID="system";s.captureSource="Piano MIDI";s.piano.engine.mainMixerNode.outputVolume=0.05}
  if stage=="midi-count-in"{s.edit{$0.bpm=60}}
  s.record();guard s.recording else{print("child could not record: \(s.error)");exit(2)}
  if stage=="midi-count-in"{try await Task.sleep(nanoseconds:300_000_000)}
  else{for note:UInt8 in [60,64,67]{if stage != "microphone"{s.piano.note(note,down:true)};try await Task.sleep(nanoseconds:300_000_000);if stage != "microphone"{s.piano.note(note,down:false)}};try await Task.sleep(nanoseconds:400_000_000)}
  kill(getpid(),SIGKILL)
 }
 static func forceQuit(_ stage:String,_ dir:URL)throws{
  let process=Process();process.executableURL=URL(fileURLWithPath:CommandLine.arguments[0])
  process.environment=ProcessInfo.processInfo.environment.merging(["RECOVERY_CHILD":stage,"BOUNCE_DATA_DIR":dir.path]){$1}
  try process.run();process.waitUntilExit()
  check(process.terminationReason == .uncaughtSignal && process.terminationStatus==SIGKILL,"\(stage): child ended by SIGKILL (status \(process.terminationStatus))")
 }
 // A disposable library with an existing recording to protect and an empty "Target" sketch to record into.
 @MainActor static func seed(_ dir:URL)throws->(file:URL,hash:String){
  try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);setenv("BOUNCE_DATA_DIR",dir.path,1)
  let s=Studio();check(s.root.path==dir.path,"library is the disposable fixture")
  let file=dir.appendingPathComponent("existing.wav");try write(file,frames:48000)
  s.newIdea();s.edit{$0.title="Existing";$0.layers=[Layer(name:"Guitar",file:file.lastPathComponent)];$0.file=file.lastPathComponent}
  s.newIdea();s.edit{$0.title="Target"}
  return (file,try hash(file))
 }
 static func write(_ url:URL,frames:Int,step:Double=0.05)throws{
  let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
  let file=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:24,AVLinearPCMIsFloatKey:false],commonFormat:.pcmFormatFloat32,interleaved:false)
  let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!;buffer.frameLength=AVAudioFrameCount(frames)
  for i in 0..<frames{buffer.floatChannelData![0][i]=Float(sin(Double(i)*step))*0.3};try file.write(from:buffer)
 }
 // The layout a forced quit leaves: audio after a data chunk, and a RIFF chunk, whose sizes were never written.
 static func interrupted(_ dir:URL,_ name:String,frames:Int,extra:Int,step:Double=0.05)throws->URL{
  let url=dir.appendingPathComponent(name+".wav");try write(url,frames:frames,step:step)
  let take=try TakeRepair.layout(url);let handle=try FileHandle(forWritingTo:url)
  try handle.seek(toOffset:take.sizeField);try handle.write(contentsOf:Data(count:4))
  try handle.seek(toOffset:4);try handle.write(contentsOf:withUnsafeBytes(of:UInt32(take.audio-8).littleEndian){Data($0)})
  try handle.seekToEnd();try handle.write(contentsOf:Data(count:extra));try handle.close()
  return url
 }
 static func journal(_ dir:URL,_ file:String,_ project:UUID)throws{
  let folder=dir.appendingPathComponent("Takes in progress");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
  try JSONEncoder().encode(TakeJournal(file:file,project:project,source:"Guitar",name:"Guitar",started:Date())).write(to:folder.appendingPathComponent(file+".json"))
 }
 static func journals(_ dir:URL)throws->[URL]{let folder=dir.appendingPathComponent("Takes in progress");guard FileManager.default.fileExists(atPath:folder.path) else{return []};return try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}}
 static func audio(_ url:URL)throws->Data{let take=try TakeRepair.layout(url);return try Data(contentsOf:url).subdata(in:Int(take.audio)..<Int(take.audio+take.available))}
 static func hash(_ url:URL)throws->String{SHA256.hash(data:try Data(contentsOf:url)).map{String(format:"%02x",$0)}.joined()}
 static func builtInMicrophone()->String?{AudioDevices.list().first{$0.input && $0.inputChannels>0 && transport($0.deviceID)==kAudioDeviceTransportTypeBuiltIn}?.id}
 static func transport(_ id:AudioDeviceID)->UInt32{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyTransportType,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var value:UInt32=0;var size=UInt32(MemoryLayout<UInt32>.size);_ = AudioObjectGetPropertyData(id,&a,0,nil,&size,&value);return value}
 static func check(_ condition:Bool,_ message:String){if !condition{print("FAIL: \(message)");exit(1)}}
}
