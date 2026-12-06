import CoreAudio

@main struct CaptureChecks {
 @MainActor static func main() async throws {
  let s=Studio();s.captureSource="Guitar";s.inputUID="";s.recordBars=1;s.countIn=false;s.metronome=false
  s.newIdea();s.edit{$0.bpm=240}
  // Permission answers arrive later: one start may wait at a time, and a cancelled start never begins.
  var answers:[@Sendable (Bool)->Void]=[];s.microphoneStatus={.notDetermined};s.requestMicrophone={answers.append($0)}
  s.record();s.record();assert(answers.count==1 && !s.recording)
  s.captureSource="Piano MIDI";answers.removeFirst()(true);try await settle();assert(!s.recording && s.recorder==nil && s.pendingRecord==nil)
  s.captureSource="Guitar";s.record();assert(answers.count==1);s.windowClosed(last:true);answers.removeFirst()(true);try await settle();assert(!s.recording && s.recorder==nil)
  s.toggleInputCheck();assert(answers.count==1);s.windowClosed(last:true);answers.removeFirst()(true);try await settle();assert(!s.checkingInput && s.inputMonitor==nil)
  s.toggleInputCheck();s.toggleInputCheck();answers.removeFirst()(true);try await settle();assert(!s.checkingInput && s.inputMonitor==nil)
  s.record();answers.removeFirst()(false);try await settle();assert(!s.recording && s.error.contains("Microphone access is required"));s.error=""
  s.record();answers.removeFirst()(true);try await settle();assert(s.recording && s.recorder != nil,s.error)
  // A second start while recording keeps the first capture.
  let first=s.recorder;s.beginRecording();assert(s.recording && s.recorder===first && s.recordingURL != nil)
  try await Task.sleep(nanoseconds:1_700_000_000);assert(!s.recording && s.current!.layers.count==1,s.error);s.stopPlayers()
  s.microphoneStatus={.authorized}
  // Monitoring follows the input check and a take, sending the input to the output; turning it off or stopping releases it.
  s.monitorInput=true;s.toggleInputCheck();assert(s.checkingInput && s.liveMonitor?.engine.isRunning==true && s.inputMonitor?.tap.withLock({$0})===s.liveMonitor,s.error);s.liveMonitor?.engine.mainMixerNode.outputVolume=0
  try await Task.sleep(nanoseconds:300_000_000);s.monitorInput=false;assert(s.liveMonitor==nil && s.inputMonitor?.tap.withLock({$0})==nil);s.monitorInput=true;s.liveMonitor?.engine.mainMixerNode.outputVolume=0;assert(s.liveMonitor != nil);s.toggleInputCheck();assert(s.liveMonitor==nil && !s.checkingInput)
  s.newIdea();s.edit{$0.bpm=240};s.record();assert(s.recording && s.liveMonitor != nil && s.recorder?.tap.withLock({$0})===s.liveMonitor,s.error);s.liveMonitor?.engine.mainMixerNode.outputVolume=0
  try await Task.sleep(nanoseconds:1_700_000_000);assert(!s.recording && s.liveMonitor==nil && s.current!.layers.count==1,s.error);s.stopPlayers();s.monitorInput=false
  // A start that fails leaves no recording state behind.
  s.newIdea();s.inputUID="missing-input";s.record();assert(!s.recording && s.recorder==nil && s.recordingURL==nil && s.error.contains("disconnected"));s.error="";s.inputUID=""
  // Every built-in and USB input, chosen explicitly, records full one-second takes on its first and last channel.
  let inputs=s.devices.filter{$0.input && $0.inputChannels>0 && [kAudioDeviceTransportTypeBuiltIn,kAudioDeviceTransportTypeUSB].contains(transport($0.deviceID))}
  assert(!inputs.isEmpty,"No built-in or USB input to test.")
  for device in inputs{for channel in Set([0,device.inputChannels-1]).sorted(){
   s.newIdea();s.edit{$0.bpm=240};s.recordBars=1;s.inputUID=device.id;s.inputChannel=channel
   s.record();assert(s.recording,"\(device.name) channel \(channel+1): \(s.error)")
   try await Task.sleep(nanoseconds:1_700_000_000)
   assert(!s.recording && s.current!.layers.count==1,"\(device.name) channel \(channel+1): \(s.error)");s.stopPlayers()
   let take=try AVAudioFile(forReading:s.root.appendingPathComponent(s.current!.layers[0].file))
   assert(take.length==Int64(take.processingFormat.sampleRate),"\(device.name) channel \(channel+1): \(take.length) frames")
   print("PASS: \(device.name) channel \(channel+1) records a full one-bar take at \(Int(take.processingFormat.sampleRate)) Hz.")
  }}
  // On the first explicit input: an overdub matches the first layer, and closing the last window saves a free-length take.
  s.inputUID=inputs[0].id;s.recordBars=0;s.record();assert(s.recording && s.overdubbing,s.error)
  try await Task.sleep(nanoseconds:1_700_000_000);assert(!s.recording && s.current!.layers.count==2,s.error);s.stopPlayers()
  for layer in s.current!.layers{let f=try AVAudioFile(forReading:s.root.appendingPathComponent(layer.file));assert(f.length==Int64(f.processingFormat.sampleRate))}
  s.newIdea();s.inputUID=inputs[0].id;s.record();assert(s.recording,s.error)
  try await Task.sleep(nanoseconds:1_200_000_000);s.windowClosed(last:true);assert(!s.recording && s.current!.layers.count==1,s.error)
  let closed=try AVAudioFile(forReading:s.root.appendingPathComponent(s.current!.layers[0].file));assert(closed.length>0)
  // An input that stops delivering audio ends the take with a message instead of leaving the timer running.
  s.newIdea();s.inputUID=inputs[0].id;s.record();assert(s.recording,s.error)
  try await Task.sleep(nanoseconds:500_000_000);AudioOutputUnitStop(s.recorder!.unit!)
  try await Task.sleep(nanoseconds:3_500_000_000);assert(!s.recording && s.recorder==nil && s.error.contains("No audio is arriving"),s.error);s.error=""
  print("PASS: microphone permission waits for one answer and drops starts cancelled by source change, input-check stop, or final-window close; duplicate starts keep the first capture; failed starts reset state; explicit inputs record, overdub, and save on final-window close; a stalled input stops with a message.")
 }
 static func settle()async throws{try await Task.sleep(nanoseconds:100_000_000)}
 static func transport(_ id:AudioDeviceID)->UInt32{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyTransportType,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var value:UInt32=0;var size=UInt32(MemoryLayout<UInt32>.size);_ = AudioObjectGetPropertyData(id,&a,0,nil,&size,&value);return value}
}
