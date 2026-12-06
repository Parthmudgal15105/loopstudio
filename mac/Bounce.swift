import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreAudio
import AudioUnit
import os

struct Note: Codable, Identifiable { var id=UUID(); var seconds:Double; var text:String }
struct RemovedLayer: Codable { var projectID:UUID; var index:Int; var layer:Layer }
struct Layer: Codable, Identifiable { var id=UUID(); var name:String; var file:String; var muted=false; var volume:Float=1; var source:String?=nil; var midi:MIDITake?=nil }
struct Idea: Codable, Identifiable {
 var id=UUID(); var title:String; var file:String; var kind="Idea"; var stage="Sketch"; var created=Date(); var notes:[Note]=[]; var fixes:[String]=[]; var layers:[Layer]=[]; var bpm:Double=90; var meter="4/4"; var bars=2
}
extension Idea {
 enum CodingKeys:String,CodingKey{case id,title,file,kind,stage,created,notes,fixes,layers,bpm,meter,bars}
 init(from decoder:Decoder)throws{let c=try decoder.container(keyedBy:CodingKeys.self);id=try c.decode(UUID.self,forKey:.id);title=try c.decode(String.self,forKey:.title);file=try c.decode(String.self,forKey:.file);kind=try c.decodeIfPresent(String.self,forKey:.kind) ?? "Idea";stage=try c.decodeIfPresent(String.self,forKey:.stage) ?? "Sketch";created=try c.decodeIfPresent(Date.self,forKey:.created) ?? Date();notes=try c.decodeIfPresent([Note].self,forKey:.notes) ?? [];fixes=try c.decodeIfPresent([String].self,forKey:.fixes) ?? [];layers=try c.decodeIfPresent([Layer].self,forKey:.layers) ?? [];bpm=try c.decodeIfPresent(Double.self,forKey:.bpm) ?? 90;meter=try c.decodeIfPresent(String.self,forKey:.meter) ?? "4/4";bars=try c.decodeIfPresent(Int.self,forKey:.bars) ?? 2}
}
struct AudioDevice:Identifiable {var id:String;var deviceID:AudioDeviceID;var name:String;var input:Bool;var output:Bool;var inputChannels:Int}
enum AudioDevices {
 static func text(_ id:AudioDeviceID,_ selector:AudioObjectPropertySelector)->String{var address=AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var value:Unmanaged<CFString>?;var size=UInt32(MemoryLayout<Unmanaged<CFString>?>.size);guard AudioObjectGetPropertyData(id,&address,0,nil,&size,&value)==noErr,let value else{return ""};return value.takeRetainedValue() as String}
 static func supports(_ id:AudioDeviceID,_ scope:AudioObjectPropertyScope)->Bool{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,mScope:scope,mElement:kAudioObjectPropertyElementMain);var size:UInt32=0;return AudioObjectGetPropertyDataSize(id,&a,0,nil,&size)==noErr && size>0}
 static func hidden(_ id:AudioDeviceID)->Bool{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyIsHidden,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var value:UInt32=0;var size=UInt32(MemoryLayout<UInt32>.size);return AudioObjectGetPropertyData(id,&a,0,nil,&size,&value)==noErr && value != 0}
 static func channels(_ id:AudioDeviceID)->Int{var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreamConfiguration,mScope:kAudioDevicePropertyScopeInput,mElement:kAudioObjectPropertyElementMain);var size:UInt32=0;guard AudioObjectGetPropertyDataSize(id,&a,0,nil,&size)==noErr,size>0 else{return 0};let storage=UnsafeMutableRawPointer.allocate(byteCount:Int(size),alignment:MemoryLayout<AudioBufferList>.alignment);defer{storage.deallocate()};guard AudioObjectGetPropertyData(id,&a,0,nil,&size,storage)==noErr else{return 0};let buffers=UnsafeMutableAudioBufferListPointer(storage.assumingMemoryBound(to:AudioBufferList.self));return buffers.reduce(0){$0+Int($1.mNumberChannels)}}
 static func list()->[AudioDevice]{var a=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var size:UInt32=0;guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),&a,0,nil,&size)==noErr else{return []};var ids=Array(repeating:AudioDeviceID(0),count:Int(size)/MemoryLayout<AudioDeviceID>.size);guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&a,0,nil,&size,&ids)==noErr else{return []};return ids.map{AudioDevice(id:text($0,kAudioDevicePropertyDeviceUID),deviceID:$0,name:text($0,kAudioObjectPropertyName),input:supports($0,kAudioDevicePropertyScopeInput),output:supports($0,kAudioDevicePropertyScopeOutput),inputChannels:channels($0))}.filter{!$0.id.isEmpty && !hidden($0.deviceID)}.sorted{$0.name<$1.name}}
}
// The input unit routes only this app; system audio defaults are never changed.
// A HAL input unit reads the chosen device directly: AVAudioEngine's input node delivers no audio once its device is changed.
final class CaptureRecorder {
 let queue=DispatchQueue(label:"com.parth.bounce.capture");let url:URL;let inputDevice:AudioDeviceID?;let channel:Int;var destination:AVAudioFile?;var format:AVAudioFormat!;var start=0.0;var limit:Int64?;var frames:Int64=0;var power:Float = -80;var active=false;var failed=false;var running=false;var received:Int64=0;var completion:((String?)->Void)?
 // Live monitoring: the I/O thread hands each input buffer to this monitor while one is set.
 let tap=OSAllocatedUnfairLock<LiveMonitor?>(initialState:nil)
 var unit:AudioUnit?;var input:UnsafeMutableAudioBufferListPointer?;var capacity:UInt32=0
 init(url:URL,inputDevice:AudioDeviceID?,channel:Int=0){self.url=url;self.inputDevice=inputDevice;self.channel=channel}
 deinit{release()}
 var deviceCurrentTime:Double{AVAudioTime.seconds(forHostTime:mach_absolute_time())}
 static func defaultInput()->AudioDeviceID?{var a=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultInputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain);var id=AudioDeviceID(0);var size=UInt32(MemoryLayout<AudioDeviceID>.size);guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&a,0,nil,&size,&id)==noErr,id != 0 else{return nil};return id}
 func check(_ status:OSStatus,_ message:String)throws{guard status==noErr else{throw NSError(domain:"Bounce",code:Int(status),userInfo:[NSLocalizedDescriptionKey:message])}}
 func prepareToRecord(meterOnly:Bool=false)throws{
  guard var device=inputDevice ?? CaptureRecorder.defaultInput() else{throw NSError(domain:"Bounce",code:2,userInfo:[NSLocalizedDescriptionKey:"No audio input is available."])}
  var description=AudioComponentDescription(componentType:kAudioUnitType_Output,componentSubType:kAudioUnitSubType_HALOutput,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0);var created:AudioUnit?
  guard let component=AudioComponentFindNext(nil,&description) else{throw NSError(domain:"Bounce",code:1,userInfo:[NSLocalizedDescriptionKey:"Input device is unavailable."])};try check(AudioComponentInstanceNew(component,&created),"Input device is unavailable.");guard let unit=created else{throw NSError(domain:"Bounce",code:1,userInfo:[NSLocalizedDescriptionKey:"Input device is unavailable."])};self.unit=unit
  var on:UInt32=1,off:UInt32=0;let flag=UInt32(MemoryLayout<UInt32>.size);try check(AudioUnitSetProperty(unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Input,1,&on,flag),"Input device is unavailable.");try check(AudioUnitSetProperty(unit,kAudioOutputUnitProperty_EnableIO,kAudioUnitScope_Output,0,&off,flag),"Input device is unavailable.")
  try check(AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&device,UInt32(MemoryLayout<AudioDeviceID>.size)),"Could not select this input device.")
  var hardware=AudioStreamBasicDescription();var size=UInt32(MemoryLayout<AudioStreamBasicDescription>.size);try check(AudioUnitGetProperty(unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,1,&hardware,&size),"No audio input is available.")
  let channels=Int(hardware.mChannelsPerFrame);guard hardware.mSampleRate>0,channels>0,channel>=0,channel<channels else{throw NSError(domain:"Bounce",code:2,userInfo:[NSLocalizedDescriptionKey:"No audio input is available."])}
  var client=AudioStreamBasicDescription(mSampleRate:hardware.mSampleRate,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked|kAudioFormatFlagIsNonInterleaved,mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:hardware.mChannelsPerFrame,mBitsPerChannel:32,mReserved:0);try check(AudioUnitSetProperty(unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Output,1,&client,size),"This input's audio format is not supported.")
  var callback=AURenderCallbackStruct(inputProc:{refCon,flags,time,bus,count,_ in Unmanaged<CaptureRecorder>.fromOpaque(refCon).takeUnretainedValue().receive(flags,time,bus,count)},inputProcRefCon:Unmanaged.passUnretained(self).toOpaque());try check(AudioUnitSetProperty(unit,kAudioOutputUnitProperty_SetInputCallback,kAudioUnitScope_Global,0,&callback,UInt32(MemoryLayout<AURenderCallbackStruct>.size)),"Input device is unavailable.")
  try check(AudioUnitInitialize(unit),"Input device is unavailable.")
  var maximum:UInt32=4096;var maximumSize=flag;_ = AudioUnitGetProperty(unit,kAudioUnitProperty_MaximumFramesPerSlice,kAudioUnitScope_Global,0,&maximum,&maximumSize);capacity=max(maximum,4096)
  let list=AudioBufferList.allocate(maximumBuffers:channels);for i in 0..<channels{list[i]=AudioBuffer(mNumberChannels:1,mDataByteSize:capacity*4,mData:malloc(Int(capacity)*4))};input=list
  format=AVAudioFormat(standardFormatWithSampleRate:hardware.mSampleRate,channels:1)!
  if !meterOnly{destination=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:hardware.mSampleRate,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:24,AVLinearPCMIsFloatKey:false],commonFormat:.pcmFormatFloat32,interleaved:false)}
 }
 // Runs on the device's I/O thread: copy the chosen channel and hand it to the capture queue.
 func receive(_ flags:UnsafeMutablePointer<AudioUnitRenderActionFlags>,_ time:UnsafePointer<AudioTimeStamp>,_ bus:UInt32,_ count:UInt32)->OSStatus{
  guard let unit,let input,count<=capacity else{return kAudioUnitErr_TooManyFramesToProcess}
  for i in 0..<input.count{input[i].mDataByteSize=count*4}
  let status=AudioUnitRender(unit,flags,time,bus,count,input.unsafeMutablePointer);guard status==noErr,let source=input[channel].mData,let copy=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:count)else{return status}
  copy.frameLength=count;copy.floatChannelData![0].update(from:source.assumingMemoryBound(to:Float.self),count:Int(count))
  if let monitor=tap.withLock({$0}){monitor.write(source.assumingMemoryBound(to:Float.self),Int(count))}
  let host=time.pointee.mFlags.contains(.hostTimeValid) ? AVAudioTime.seconds(forHostTime:time.pointee.mHostTime):deviceCurrentTime;queue.async{self.received+=Int64(count);self.consume(copy,host:host)};return noErr
 }
 func record(atTime time:Double,duration:Double?)throws{queue.sync{start=time;limit=duration.map{Int64(($0*format.sampleRate).rounded())};active=true};try begin()}
 func startMetering()throws{try begin()}
 func begin()throws{guard let unit else{throw NSError(domain:"Bounce",code:1,userInfo:[NSLocalizedDescriptionKey:"Input device is unavailable."])};try check(AudioOutputUnitStart(unit),"Could not start this input device.");queue.sync{running=true};watch(0)}
 // A device that stops delivering audio ends the take with a message instead of leaving the timer running.
 func watch(_ seen:Int64){queue.asyncAfter(deadline:.now()+1.5){[weak self] in guard let self,self.running,!self.failed else{return};guard self.received==seen else{self.watch(self.received);return};self.failed=true;self.active=false;self.destination=nil;DispatchQueue.main.async{[weak self] in self?.completion?("No audio is arriving from this input. Check it in Options, or reconnect it, and try again.")}}}
 func consume(_ buffer:AVAudioPCMBuffer,host:Double){if let samples=buffer.floatChannelData,buffer.frameLength>0{var sum:Float=0;for i in 0..<Int(buffer.frameLength){let x=samples[0][i];sum+=x*x};power=10*log10(max(0.00000001,sum/Float(buffer.frameLength)))};guard active,!failed else{return};let skip=max(0,Int(ceil((start-host)*format.sampleRate)));guard skip<Int(buffer.frameLength)else{return};var count=Int(buffer.frameLength)-skip;if let limit{count=min(count,Int(max(0,limit-frames)))};guard count>0 else{return};guard let part=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))else{return};part.frameLength=AVAudioFrameCount(count);part.floatChannelData![0].update(from:buffer.floatChannelData![0]+skip,count:count);var squares:Float=0;for i in 0..<count{let x=part.floatChannelData![0][i];squares+=x*x};power=10*log10(max(0.00000001,squares/Float(count)));do{try destination?.write(from:part);frames+=Int64(count);if let limit,frames>=limit{active=false;destination=nil;DispatchQueue.main.async{[weak self] in self?.completion?(nil)}}}catch{failed=true;active=false;destination=nil;let message=error.localizedDescription;DispatchQueue.main.async{[weak self] in self?.completion?(message)}}}
 func stop(){if let unit{AudioOutputUnitStop(unit)};queue.sync{running=false;active=false;destination=nil};release()}
 func release(){if let unit{AudioUnitUninitialize(unit);AudioComponentInstanceDispose(unit)};unit=nil;if let input{for buffer in input{free(buffer.mData)};free(input.unsafeMutablePointer)};input=nil}
 func updateMeters(){}
 func averagePower(forChannel:Int)->Float{queue.sync{power}}
}
// Plays the live input to the chosen output so you can hear yourself. Nothing it plays is stored.
// Input and output can be different devices, so a short buffer bridges their clocks; it is capped to keep latency low.
final class LiveMonitor {
 let engine=AVAudioEngine();let rate:Double;let output:AudioDeviceID?;let size:Int;let ring:UnsafeMutablePointer<Float>;var read=0,filled=0;let lock=OSAllocatedUnfairLock()
 init(rate:Double,output:AudioDeviceID?)throws{
  self.rate=rate;self.output=output;size=max(8192,Int(rate));ring = .allocate(capacity:size);ring.initialize(repeating:0,count:size)
  if var device=output{guard let unit=engine.outputNode.audioUnit,AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&device,UInt32(MemoryLayout<AudioDeviceID>.size))==noErr else{throw NSError(domain:"Bounce",code:10,userInfo:[NSLocalizedDescriptionKey:"Could not select the output device."])}}
  let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)!
  let source=AVAudioSourceNode(format:format){[unowned self] _,_,count,list in self.pull(UnsafeMutableAudioBufferListPointer(list),Int(count));return noErr}
  engine.attach(source);engine.connect(source,to:engine.mainMixerNode,format:format);try engine.start()
 }
 deinit{engine.stop();ring.deallocate()}
 func stop(){engine.stop()}
 // Input I/O thread. Old audio is dropped once more than ~30 ms waits, so the delay does not grow.
 func write(_ samples:UnsafePointer<Float>,_ count:Int){lock.lock();defer{lock.unlock()};for i in 0..<min(count,size){ring[(read+filled)%size]=samples[i];if filled<size{filled+=1}else{read=(read+1)%size}};let limit=min(size,max(Int(rate*0.03),count*2));if filled>limit{read=(read+filled-limit)%size;filled=limit}}
 // Output I/O thread: silence fills any gap.
 func pull(_ list:UnsafeMutableAudioBufferListPointer,_ count:Int){lock.lock();defer{lock.unlock()};let n=min(count,filled);for buffer in list{guard let data=buffer.mData?.assumingMemoryBound(to:Float.self) else{continue};for i in 0..<count{data[i]=i<n ? ring[(read+i)%size]:0}};read=(read+n)%size;filled-=n}
}
struct TakeJournal:Codable {var file:String;var project:UUID;var source:String;var name:String;var started:Date}
// AVAudioFile writes a WAV's sizes only when it closes, so a take cut off by a crash or forced quit keeps its audio after a "data" chunk that still declares 0 bytes.
enum TakeRepair {
 static func fail(_ message:String)->NSError{NSError(domain:"Bounce",code:9,userInfo:[NSLocalizedDescriptionKey:message])}
 // Byte offsets of the data chunk's size field and audio, the audio bytes present, and bytes per frame.
 static func layout(_ url:URL)throws->(sizeField:UInt64,audio:UInt64,declared:UInt64,available:UInt64,frameBytes:UInt64){
  let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
  let size=try handle.seekToEnd();try handle.seek(toOffset:0);let header=[UInt8](try handle.read(upToCount:65536) ?? Data())
  func number(_ at:Int,_ bytes:Int)->UInt64{(0..<bytes).reduce(0){$0|UInt64(header[at+$1])<<(8*UInt64($1))}}
  guard header.count>=12,header[0..<4].elementsEqual("RIFF".utf8),header[8..<12].elementsEqual("WAVE".utf8) else{throw fail("it is not a WAV recording")}
  var offset=12;var frameBytes:UInt64=0
  while offset+8<=header.count{
   let id=String(decoding:header[offset..<offset+4],as:UTF8.self);let length=number(offset+4,4)
   if id=="fmt " && offset+24<=header.count{frameBytes=number(offset+20,2)}
   if id=="data"{guard frameBytes>0 else{break};return (UInt64(offset+4),UInt64(offset+8),length,size-UInt64(offset+8),frameBytes)}
   offset+=8+Int(length)+Int(length&1)
  }
  throw fail("its audio format could not be read")
 }
 // A repaired copy is this take's only if its audio bytes are the take's, not merely as long.
 static func same(_ source:URL,_ audio:UInt64,_ copy:URL,frames:UInt64,frameBytes:UInt64)throws->Bool{
  let other=try layout(copy);guard other.frameBytes==frameBytes,other.declared==frames*frameBytes,other.available>=other.declared else{return false}
  let a=try FileHandle(forReadingFrom:source),b=try FileHandle(forReadingFrom:copy);defer{try? a.close();try? b.close()}
  try a.seek(toOffset:audio);try b.seek(toOffset:other.audio);var left=Int(other.declared)
  while left>0{let n=min(left,1<<20);guard let x=try a.read(upToCount:n),let y=try b.read(upToCount:n),x.count==n,x==y else{return false};left-=n}
  return true
 }
 // Returns the take's playable file: the original when it was closed properly, otherwise a repaired copy named `name`.wav. Zero frames means no audio was written.
 static func recover(_ source:URL,as name:String)throws->(file:URL,frames:Int64,rate:Double){
  let take=try layout(source);let frames=take.available/take.frameBytes
  if take.declared>0 && take.declared<=take.available{let file=try AVAudioFile(forReading:source);return (source,file.length,file.processingFormat.sampleRate)}
  guard frames>0 else{return (source,0,0)}
  let audioBytes=frames*take.frameBytes;guard take.audio+audioBytes<=UInt64(UInt32.max) else{throw fail("it is too large to repair automatically")}
  // A copy left by an earlier attempt is reused only if it holds exactly this audio; nothing existing is overwritten.
  var copy=0;var destination=source.deletingLastPathComponent().appendingPathComponent(name+".wav")
  while FileManager.default.fileExists(atPath:destination.path){
   if (try? same(source,take.audio,destination,frames:frames,frameBytes:take.frameBytes))==true,let file=try? AVAudioFile(forReading:destination){return (destination,file.length,file.processingFormat.sampleRate)}
   copy+=1;destination=source.deletingLastPathComponent().appendingPathComponent("\(name)-\(copy+1).wav")
  }
  let temporary=source.deletingLastPathComponent().appendingPathComponent(".recovering-"+UUID().uuidString+".wav")
  do{
   try FileManager.default.copyItem(at:source,to:temporary)
   let handle=try FileHandle(forWritingTo:temporary)
   func write(_ value:UInt64,at offset:UInt64)throws{try handle.seek(toOffset:offset);try handle.write(contentsOf:Data((0..<4).map{UInt8(truncatingIfNeeded:value>>(8*UInt64($0)))}))}
   try handle.truncate(atOffset:take.audio+audioBytes);try write(take.audio+audioBytes-8,at:4);try write(audioBytes,at:take.sizeField);try handle.close()
   let file=try AVAudioFile(forReading:temporary);guard file.length==Int64(frames) else{throw fail("the repaired copy did not match the recorded audio")}
   try FileManager.default.moveItem(at:temporary,to:destination)
   return (destination,Int64(frames),file.processingFormat.sampleRate)
  }catch{try? FileManager.default.removeItem(at:temporary);throw error}
 }
}
struct AudioInputRoute:Codable {var input="";var channel=0}
struct RecordingSettings:Codable {var input="";var output="";var bars=0;var metronome=false;var countIn=false;var channel:Int?=nil;var source:String?=nil;var midiInput:Int32?=nil;var pianoProgram:UInt8?=nil;var reverb:Double?=nil;var sound:String?=nil;var audioRoutes:[String:AudioInputRoute]?=nil;var countInBars:Int?=nil;var monitor:Bool?=nil}

@MainActor final class Studio: NSObject, ObservableObject, AVAudioPlayerDelegate {
 let piano=MIDIPiano()
 var audioRoutes:[String:AudioInputRoute]=[:]
 @Published var captureSource="Guitar"{didSet{
  pendingRecord=nil
  guard preferencesReady else{return}
  if oldValue != "Piano MIDI"{audioRoutes[oldValue]=AudioInputRoute(input:inputUID,channel:inputChannel)}
  if captureSource != "Piano MIDI"{
   let route=audioRoutes[captureSource] ?? AudioInputRoute()
   preferencesReady=false;inputUID=route.input;inputChannel=route.channel;preferencesReady=true
  }
  configureSource();savePreferences()
 }}
 var takeSource="Guitar"
 @Published var checkingInput=false;var inputMonitor:CaptureRecorder?; @Published var devices:[AudioDevice]=[]; @Published var soloLayer:UUID?; var preferencesReady=false; @Published var inputChannel=0{didSet{stopInputCheck();savePreferences()}}; @Published var inputUID=""{didSet{stopInputCheck();inputChannel=0;savePreferences()}}; @Published var outputUID=""{didSet{savePreferences();routeOutput();updateMonitor()}}; @Published var recordBars=0{didSet{savePreferences()}}; @Published var metronome=false{didSet{savePreferences()}}; @Published var removedLayers:[RemovedLayer]=[]; @Published var countInBars=0{didSet{savePreferences()}}; var countIn:Bool{get{countInBars>0}set{countInBars=newValue ? max(1,countInBars):0}}; @Published var monitorInput=false{didSet{savePreferences();updateMonitor()}}; var liveMonitor:LiveMonitor?; @Published var countdown=0; @Published var tapMessage="Tap along to your phrase"; var taps:[Double]=[]; var countPlayer:AVAudioPlayer?; @Published var wave:[Double]=Array(repeating:0.02,count:65); @Published var level=0.0; @Published var ideas:[Idea]=[]; @Published var selected:UUID?; @Published var recording=false; @Published var playing=false; @Published var looping=false; @Published var position=0.0; @Published var length=0.0; @Published var error=""; @Published var recordSeconds=0
 var players:[UUID:AVAudioPlayer]=[:]; var overdubbing=false; var recorder:CaptureRecorder?; var player:AVAudioPlayer?; var recordingURL:URL?; var ticker:Timer?; var recordStarted=Date()
 let root=ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"].map{URL(fileURLWithPath:$0,isDirectory:true)} ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Bounce",isDirectory:true)
 override init(){super.init();piano.failed={[weak self] message in self?.error=message};do {try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]);try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:root.path)}catch{self.error="Could not load library: \(error.localizedDescription)"};loadLibrary();recoverInterruptedTakes();refreshDevices();if let data=try? Data(contentsOf:root.appendingPathComponent("recording-settings.json")),let settings=try? JSONDecoder().decode(RecordingSettings.self,from:data){inputUID=settings.input;outputUID=settings.output;recordBars=settings.bars;metronome=settings.metronome;countInBars=max(0,min(4,settings.countInBars ?? (settings.countIn ? 1:0)));monitorInput=settings.monitor ?? false;inputChannel=settings.channel ?? 0;captureSource=["Guitar","Voice","Piano MIDI"].contains(settings.source ?? "") ? settings.source! : "Guitar";piano.selectedInput=settings.midiInput ?? 0;piano.soundID=settings.sound ?? (settings.pianoProgram==4 ? "electric":"grand");piano.reverbAmount=max(0,min(60,settings.reverb ?? 18));audioRoutes=settings.audioRoutes ?? [captureSource=="Voice" ? "Voice":"Guitar":AudioInputRoute(input:inputUID,channel:inputChannel)]};preferencesReady=true;ticker=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){[weak self] _ in Task{@MainActor in guard let s=self else{return};if s.playing{s.position=s.player?.currentTime ?? 0;if !s.recording && !s.looping && !s.players.values.contains(where:{$0.isPlaying}){s.playing=false;s.position=s.length}};if s.checkingInput{s.level=pow(10,Double(s.inputMonitor?.averagePower(forChannel:0) ?? -80)/20)};if s.recording{s.recorder?.updateMeters();s.level=s.piano.capture?.level ?? pow(10,Double(s.recorder?.averagePower(forChannel:0) ?? -80)/20);s.countdown=s.countInBeats(remaining:s.recordStarted.timeIntervalSinceNow);s.recordSeconds=max(0,Int(Date().timeIntervalSince(s.recordStarted)))}}}}
 var anchorDuration:Double?{guard let first=current?.layers.first,let duration=players[first.id]?.duration,duration>0 else{return nil};return duration}
 var takeDuration:Double?{anchorDuration ?? fixedDuration}
 var fixedDuration:Double?{[1,2,4].contains(recordBars) ? barSeconds*Double(recordBars):nil}
 func savePreferences(){guard preferencesReady else{return};if captureSource != "Piano MIDI"{audioRoutes[captureSource]=AudioInputRoute(input:inputUID,channel:inputChannel)};do{try JSONEncoder().encode(RecordingSettings(input:inputUID,output:outputUID,bars:recordBars,metronome:metronome,countIn:countIn,channel:inputChannel,source:captureSource,midiInput:piano.selectedInput,pianoProgram:piano.program,reverb:piano.reverbAmount,sound:piano.soundID,audioRoutes:audioRoutes,countInBars:countInBars,monitor:monitorInput)).write(to:root.appendingPathComponent("recording-settings.json"),options:.atomic)}catch{self.error="Could not save recording options: \(error.localizedDescription)"}}
 func refreshDevices(){devices=AudioDevices.list()}
 func validateDevices()throws{refreshDevices();if captureSource != "Piano MIDI" && !inputUID.isEmpty && !devices.contains(where:{$0.id==inputUID && $0.input}){throw NSError(domain:"Bounce",code:3,userInfo:[NSLocalizedDescriptionKey:"Your selected input is disconnected. Choose an input in Options."])};if !outputUID.isEmpty && !devices.contains(where:{$0.id==outputUID && $0.output}){throw NSError(domain:"Bounce",code:4,userInfo:[NSLocalizedDescriptionKey:"Your selected output is disconnected. Choose an output in Options."])}}
 func routeOutput(){guard preferencesReady,!recording else{return};stopPlayers();for p in players.values{p.currentDevice=outputUID.isEmpty ? nil:outputUID;p.prepareToPlay()};countPlayer?.currentDevice=outputUID.isEmpty ? nil:outputUID;if captureSource=="Piano MIDI"{piano.stop();configureSource()}}
 func configureSource(){guard !recording else{return};stopInputCheck();NSApp?.keyWindow?.makeFirstResponder(nil);if captureSource=="Piano MIDI"{do{try preparePiano()}catch{self.error="Could not start piano: \(error.localizedDescription)"}}else{piano.stop()}}
 func preparePiano()throws{try validateDevices();try piano.start(outputDevice:devices.first{$0.id==outputUID && $0.output}?.deviceID)}
 func applyVolumes(){for layer in current?.layers ?? []{players[layer.id]?.volume=(!layer.muted && (soloLayer==nil || soloLayer==layer.id)) ? layer.volume:0}}
 func toggleSolo(_ id:UUID){if soloLayer==id{soloLayer=nil}else{soloLayer=id;edit{idea in if let i=idea.layers.firstIndex(where:{$0.id==id}){idea.layers[i].muted=false}}};applyVolumes()}
 var current:Idea?{ideas.first{$0.id==selected}}
 // A library that exists but cannot be read is never replaced; this session saves to a separate file instead.
 var libraryFile="library.json"
 @Published var showingPrivacy=false
 func loadLibrary(){
  let stamp="\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))";let url=root.appendingPathComponent("library.json")
  if FileManager.default.fileExists(atPath:url.path){do{ideas=try JSONDecoder().decode([Idea].self,from:Data(contentsOf:url))}catch{
   let copy="library-unreadable-\(stamp).json";libraryFile="library-session-\(stamp).json"
   let copied=(try? FileManager.default.copyItem(at:url,to:root.appendingPathComponent(copy))) != nil
   self.error="LoopStudio could not read your library (library.json): \(error.localizedDescription)\n\nThat file has not been changed\(copied ? ", and a copy was saved as \(copy)":""). Changes you make now are saved separately in \(libraryFile), so your original library is never replaced. To recover, quit LoopStudio and restore library.json from a backup. Help → LoopStudio Privacy & Help shows the library folder."
  }}
  let removedURL=root.appendingPathComponent("removed-layers.json")
  if FileManager.default.fileExists(atPath:removedURL.path){if let data=try? Data(contentsOf:removedURL),let removed=try? JSONDecoder().decode([RemovedLayer].self,from:data){removedLayers=removed}else{try? FileManager.default.copyItem(at:removedURL,to:root.appendingPathComponent("removed-layers-unreadable-\(stamp).json"))}}
 }
 // A take in progress is journaled so that one cut off by a crash or forced quit can be found at the next launch.
 func journalURL(_ file:String)->URL{let folder=root.appendingPathComponent("Takes in progress",isDirectory:true);try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);return folder.appendingPathComponent(file+".json")}
 // Its audio is added as a clearly marked layer from a repaired copy; the original file is never changed or removed. A journal is removed only once its outcome is saved, so repeated launches never add a take twice.
 func recoverInterruptedTakes(){
  let folder=root.appendingPathComponent("Takes in progress",isDirectory:true)
  guard let names=try? FileManager.default.contentsOfDirectory(atPath:folder.path) else{return}
  var report:[String]=[]
  for name in names.sorted() where name.hasSuffix(".json"){
   let journal=folder.appendingPathComponent(name)
   guard let take=try? JSONDecoder().decode(TakeJournal.self,from:Data(contentsOf:journal)) else{continue}
   let stem=URL(fileURLWithPath:take.file).deletingPathExtension().lastPathComponent;let layerName=take.name+" (recovered)"
   if (ideas.flatMap(\.layers)+removedLayers.map(\.layer)).contains(where:{$0.file==take.file || $0.file.hasPrefix(stem+"-recovered")}){try? FileManager.default.removeItem(at:journal);continue}
   do{
    let original=root.appendingPathComponent(take.file)
    guard FileManager.default.fileExists(atPath:original.path) else{throw NSError(domain:"Bounce",code:7,userInfo:[NSLocalizedDescriptionKey:"its audio file is missing"])}
    let recovered=try TakeRepair.recover(original,as:stem+"-recovered")
    guard recovered.frames>0 else{throw NSError(domain:"Bounce",code:8,userInfo:[NSLocalizedDescriptionKey:"no audio had been written yet (it may have stopped during the count-in)"])}
    var list=ideas;var index=list.firstIndex{$0.id==take.project} ?? -1
    if index<0{list.insert(Idea(title:"Recovered recording",file:""),at:0);index=0}
    list[index].layers.append(Layer(name:layerName,file:recovered.file.lastPathComponent,source:take.source));if list[index].file.isEmpty{list[index].file=recovered.file.lastPathComponent}
    do{try JSONEncoder().encode(list).write(to:root.appendingPathComponent(libraryFile),options:.atomic);ideas=list}catch{report.append("LoopStudio found a recording interrupted when it last quit unexpectedly but could not add it to the library (\(error.localizedDescription)). It will try again the next time LoopStudio opens.");continue}
    let seconds=Int(Double(recovered.frames)/recovered.rate)
    report.append("LoopStudio quit unexpectedly while recording. It recovered \(seconds/60):\(String(format:"%02d",seconds%60)) of that take and added it to “\(list[index].title)” as “\(layerName)”. Listen to it before relying on it: the last moment may be missing. The original file, \(take.file), is kept in the library folder.")
   }catch{
    report.append("LoopStudio quit unexpectedly while recording, and that take could not be recovered: \(error.localizedDescription). Any audio file it left, \(take.file), is kept unchanged in the library folder (Help → LoopStudio Privacy & Help).")
   }
   try? FileManager.default.removeItem(at:journal)
  }
  if !report.isEmpty{error=([error]+report).filter{!$0.isEmpty}.joined(separator:"\n\n")}
 }
 @discardableResult func save()->Bool{do{try JSONEncoder().encode(ideas).write(to:root.appendingPathComponent(libraryFile),options:.atomic);try JSONEncoder().encode(removedLayers).write(to:root.appendingPathComponent("removed-layers.json"),options:.atomic);return true}catch{self.error="Could not save: \(error.localizedDescription)";return false}}
 @discardableResult func edit(_ change:(inout Idea)->Void)->Bool{guard let i=ideas.firstIndex(where:{$0.id==selected})else{return false};change(&ideas[i]);return save()}
 func select(_ id:UUID){guard !recording else{return};stopPlayers();selected=id;position=0;soloLayer=nil;players=[:];taps=[];tapMessage="Tap along to your phrase";do{guard let c=current else{return};for layer in c.layers{let p=try AVAudioPlayer(contentsOf:root.appendingPathComponent(layer.file));p.currentDevice=outputUID.isEmpty ? nil:outputUID;p.prepareToPlay();p.volume=layer.muted ? 0:layer.volume;players[layer.id]=p};player=c.layers.first.flatMap{players[$0.id]};length=players.values.map{$0.duration}.max() ?? 0;setLoop(looping);if let first=c.layers.first{loadWave(root.appendingPathComponent(first.file))}else{wave=Array(repeating:0.025,count:65)}}catch{self.error="Could not open audio: \(error.localizedDescription)"}}
 var beatSeconds:Double{60/max(30,min(300,current?.bpm ?? 90))}
 var meterParts:[Int]{(current?.meter ?? "4/4").split(separator:"/").map{Int($0) ?? 4}}
 var barSeconds:Double{beatSeconds*Double(meterParts[0])*4/Double(meterParts[1])}
 func tapTempo(){registerTap(ProcessInfo.processInfo.systemUptime)}
 func registerTap(_ now:Double){guard !recording else{return};if let last=taps.last,now-last>2{taps=[]};taps.append(now);if taps.count>9{taps.removeFirst()};guard taps.count>=3 else{tapMessage="\(taps.count) taps · keep going";return};let intervals=zip(taps.dropFirst(),taps).map{$0-$1}.sorted();let interval=intervals[intervals.count/2];guard interval>0 else{return};let value=(60/interval).rounded();guard value>=30,value<=300 else{tapMessage="Tap steadily between 30 and 300 BPM";return};edit{$0.bpm=value};tapMessage="\(Int(value)) BPM · \(taps.count) taps"}
 func prepareCountIn()throws{let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!;let frames=AVAudioFrameCount(ceil(barSeconds*44100));let url=root.appendingPathComponent("count-in.wav");do{let f=try AVAudioFile(forWriting:url,settings:format.settings);let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:frames)!;b.frameLength=frames;let data=b.floatChannelData![0];data.initialize(repeating:0,count:Int(frames));let pulse=beatSeconds*4/Double(meterParts[1]);for beat in 0..<meterParts[0]{let offset=Int(Double(beat)*pulse*44100);let frequency=beat==0 ? 1100.0:780.0;for j in 0..<min(1800,Int(frames)-offset){data[offset+j]=Float(sin(2*Double.pi*frequency*Double(j)/44100)*exp(-Double(j)/350))*0.3}};try f.write(from:b)};countPlayer=try AVAudioPlayer(contentsOf:url);countPlayer?.currentDevice=outputUID.isEmpty ? nil:outputUID;countPlayer?.numberOfLoops=metronome ? -1:max(0,countInBars-1);countPlayer?.prepareToPlay()}
 func loadWave(_ url:URL){do{let f=try AVAudioFile(forReading:url);var values:[Double]=[];for i in 0..<65{f.framePosition=min(max(0,f.length-1),AVAudioFramePosition(Double(f.length)*Double(i)/65));let n=AVAudioFrameCount(min(2048,f.length-f.framePosition));guard let b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:max(1,n))else{continue};try f.read(into:b,frameCount:n);var peak:Float=0;if let samples=b.floatChannelData{for j in 0..<Int(b.frameLength){peak=max(peak,abs(samples[0][j]))}};values.append(Double(peak))};let maxValue=max(values.max() ?? 0,0.001);wave=values.map{max(0.025,$0/maxValue)}}catch{wave=Array(repeating:0.025,count:65)}}
 func stopPlayers(){players.values.forEach{$0.stop()};playing=false}
 func startPlayers(){let start=(player?.deviceCurrentTime ?? 0)+0.12;for p in players.values{p.currentTime=min(position,p.duration);p.play(atTime:start)};playing = !players.isEmpty}
 func newIdea(){guard !recording else{return};stopPlayers();let idea=Idea(title:"Untitled sketch",file:"");ideas.insert(idea,at:0);save();select(idea.id)}
 // A blank page: nothing is selected, so the next take becomes a new sketch (beginRecording creates it). Nothing is added to the list until something is recorded.
 func startNewIdea(){guard !recording else{return};stopPlayers();selected=nil;players=[:];player=nil;position=0;length=0;soloLayer=nil;wave=Array(repeating:0.025,count:65)}
 func deleteSketch(_ id:UUID){guard !recording,let index=ideas.firstIndex(where:{$0.id==id})else{return};let idea=ideas[index];do{let folder=root.appendingPathComponent("Deleted sketches",isDirectory:true);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);try JSONEncoder().encode(idea).write(to:folder.appendingPathComponent(id.uuidString+".json"),options:.atomic)}catch{self.error="Could not delete sketch: \(error.localizedDescription)";return};let wasSelected=selected==id;if wasSelected{stopTrimPreview();stopPlayers()};ideas.remove(at:index);removedLayers.removeAll{$0.projectID==id};save();if wasSelected{if let next=ideas.first{select(next.id)}else{selected=nil;players=[:];player=nil;position=0;length=0;soloLayer=nil;wave=Array(repeating:0.025,count:65)}}}
 func removeLayer(_ id:UUID){guard !recording,let project=current,let index=project.layers.firstIndex(where:{$0.id==id})else{return};removedLayers.append(RemovedLayer(projectID:project.id,index:index,layer:project.layers[index]));edit{$0.layers.remove(at:index);$0.file=$0.layers.first?.file ?? ""};select(project.id)}
 func undoRemoveLayer(){guard !recording,let removed=removedLayers.last,let index=ideas.firstIndex(where:{$0.id==removed.projectID})else{return};removedLayers.removeLast();ideas[index].layers.insert(removed.layer,at:min(removed.index,ideas[index].layers.count));ideas[index].file=ideas[index].layers.first?.file ?? "";save();select(removed.projectID)}
 func updateLayer(_ id:UUID,volume:Float?=nil,mute:Bool?=nil){edit{idea in if let i=idea.layers.firstIndex(where:{$0.id==id}){if let v=volume{idea.layers[i].volume=v};if let m=mute{idea.layers[i].muted=m};}};applyVolumes()}
 // Microphone prompts answer later. Only one start waits at a time, and changing the source, stopping the check, or closing the last window cancels it.
 var pendingRecord:UUID?;var pendingInputCheck:UUID?
 var microphoneStatus:()->AVAuthorizationStatus={AVCaptureDevice.authorizationStatus(for:.audio)}
 var requestMicrophone:(@escaping @Sendable (Bool)->Void)->Void={AVCaptureDevice.requestAccess(for:.audio,completionHandler:$0)}
 func stopInputCheck(){pendingInputCheck=nil;inputMonitor?.stop();inputMonitor=nil;checkingInput=false;level=0;updateMonitor()}
 // Monitoring follows whichever audio capture is running: a Guitar/Voice take, or the input check.
 func updateMonitor(){let capture=recording ? (takeSource=="Piano MIDI" ? nil:recorder):inputMonitor;let output=devices.first{$0.id==outputUID && $0.output}?.deviceID;guard monitorInput,let capture,let rate=capture.format?.sampleRate,rate>0 else{recorder?.tap.withLock{$0=nil};inputMonitor?.tap.withLock{$0=nil};liveMonitor?.stop();liveMonitor=nil;return};if let m=liveMonitor,m.rate != rate || m.output != output{capture.tap.withLock{$0=nil};m.stop();liveMonitor=nil};if liveMonitor==nil{do{liveMonitor=try LiveMonitor(rate:rate,output:output)}catch{self.error="Could not start monitoring: \(error.localizedDescription)";return}};let m=liveMonitor;capture.tap.withLock{$0=m}}
 // With no window left there is no visible recording indicator or stop button, so finish and save the take.
 func windowClosed(last:Bool){if last{pendingRecord=nil};stopInputCheck();if last && recording{stopRecording()};piano.silence()}
 func toggleInputCheck(){if checkingInput || pendingInputCheck != nil{stopInputCheck();return};guard !recording else{return};switch microphoneStatus(){case .authorized:startInputCheck();case .notDetermined:let token=UUID();pendingInputCheck=token;requestMicrophone{allowed in Task{@MainActor in guard self.pendingInputCheck==token else{return};self.pendingInputCheck=nil;if allowed{self.startInputCheck()}else{self.error="Enable microphone access in System Settings → Privacy & Security → Microphone."}}};default:error="Enable microphone access in System Settings → Privacy & Security → Microphone."}}
 func startInputCheck(){guard !recording,!checkingInput else{return};do{try validateDevices();let monitor=CaptureRecorder(url:root.appendingPathComponent("input-check.wav"),inputDevice:devices.first{$0.id==inputUID && $0.input}?.deviceID,channel:inputChannel);inputMonitor=monitor;try monitor.prepareToRecord(meterOnly:true);try monitor.startMetering();checkingInput=true;updateMonitor()}catch{stopInputCheck();self.error="Input check failed: \(error.localizedDescription)"}}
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
   let lead=0.15+Double(countInBars)*barSeconds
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
    if let click=countPlayer{click.numberOfLoops=metronome ? -1:max(0,countInBars-1);click.play(atTime:click.deviceCurrentTime+max(0,remaining-Double(countInBars)*barSeconds))}
   }
   for p in players.values{p.currentTime=0;p.numberOfLoops=looping ? -1:0;p.play(atTime:p.deviceCurrentTime+max(0,recordStarted.timeIntervalSinceNow))}
   playing=overdubbing;recordSeconds=0;recording=true;updateMonitor()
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
  stopPlayers();recording=false;updateMonitor()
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
 func togglePlay(){guard !recording else{return};if playing{players.values.forEach{$0.pause()};playing=false}else{if position>=length{position=0};startPlayers()}}
 func seek(_ value:Double){position=value;for p in players.values{p.currentTime=min(value,p.duration)}}
 func setLoop(_ value:Bool){looping=value;players.values.forEach{$0.numberOfLoops=value ? -1:0}}
 var trimPlayers:[AVAudioPlayer]=[];var trimFolder:URL?;@Published var trimPlaying=false
 func stopTrimPreview(){trimPlayers.forEach{$0.stop()};trimPlayers=[];trimPlaying=false;if let trimFolder{try? FileManager.default.removeItem(at:trimFolder)};trimFolder=nil}
 func trimmedLayers(start:Double,end:Double,to folder:URL)throws->[Layer]{guard let c=current,start.isFinite,end.isFinite,start>=0,end<=length+0.0001,end-start>=0.02 else{throw NSError(domain:"Bounce",code:5,userInfo:[NSLocalizedDescriptionKey:"Choose at least 0.02 seconds within this take."])};try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]);try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:folder.path);var result:[Layer]=[];for layer in c.layers{let aligned=folder.appendingPathComponent("aligned.wav");try writeStem(layer:layer,to:aligned,seconds:length,repeatAudio:looping);let input=try AVAudioFile(forReading:aligned);let rate=input.processingFormat.sampleRate;let first=AVAudioFramePosition((start*rate).rounded());let last=min(input.length,AVAudioFramePosition((end*rate).rounded()));let name=UUID().uuidString+".wav";let output=try AVAudioFile(forWriting:folder.appendingPathComponent(name),settings:input.processingFormat.settings);input.framePosition=first;var left=last-first;var offset:Int64=0;let total=left;let fade=min(Int64(rate*0.003),total/2);while left>0{let n=AVAudioFrameCount(min(left,65536));let b=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:n)!;try input.read(into:b,frameCount:n);guard b.frameLength>0 else{break};if let data=b.floatChannelData,fade>0{for channel in 0..<Int(b.format.channelCount){for i in 0..<Int(b.frameLength){let frame=offset+Int64(i);let gain=min(1,Double(frame)/Double(fade),Double(total-1-frame)/Double(fade));data[channel][i]*=Float(max(0,gain))}}};try output.write(from:b);left-=Int64(b.frameLength);offset+=Int64(b.frameLength)};try FileManager.default.removeItem(at:aligned);let midi=layer.midi?.window(start:start,end:end,repeating:looping);if let midi{try midi.write(to:folder.appendingPathComponent(name).deletingPathExtension().appendingPathExtension("mid"))};result.append(Layer(name:layer.name,file:name,muted:layer.muted,volume:layer.volume,source:layer.source,midi:midi))};return result}
 func previewTrim(start:Double,end:Double){if trimPlaying{stopTrimPreview();return};stopPlayers();stopTrimPreview();let folder=FileManager.default.temporaryDirectory.appendingPathComponent("bounce-trim-"+UUID().uuidString);trimFolder=folder;do{let layers=try trimmedLayers(start:start,end:end,to:folder);for (index,layer) in layers.enumerated(){let p=try AVAudioPlayer(contentsOf:folder.appendingPathComponent(layer.file));p.currentDevice=outputUID.isEmpty ? nil:outputUID;p.volume=(!layer.muted && (soloLayer==nil || current?.layers[index].id==soloLayer)) ? layer.volume:0;p.numberOfLoops = -1;p.prepareToPlay();trimPlayers.append(p)};let time=(trimPlayers.first?.deviceCurrentTime ?? 0)+0.12;trimPlayers.forEach{$0.play(atTime:time)};trimPlaying = !trimPlayers.isEmpty}catch{stopTrimPreview();self.error=error.localizedDescription}}
 func saveTrim(start:Double,end:Double){guard !recording,let c=current else{return};stopTrimPreview();stopPlayers();let folder=FileManager.default.temporaryDirectory.appendingPathComponent("bounce-trim-"+UUID().uuidString);defer{try? FileManager.default.removeItem(at:folder)};do{let layers=try trimmedLayers(start:start,end:end,to:folder);for layer in layers{try FileManager.default.moveItem(at:folder.appendingPathComponent(layer.file),to:root.appendingPathComponent(layer.file));if layer.midi != nil{let midiFile=URL(fileURLWithPath:layer.file).deletingPathExtension().appendingPathExtension("mid").lastPathComponent;try FileManager.default.moveItem(at:folder.appendingPathComponent(midiFile),to:root.appendingPathComponent(midiFile))}};try JSONEncoder().encode(c).write(to:root.appendingPathComponent("before-trim-"+UUID().uuidString+".json"),options:.atomic);edit{idea in idea.layers=layers;idea.file=layers.first?.file ?? "";idea.kind="Loop"};select(c.id);setLoop(true);startPlayers()}catch{self.error="Could not trim: \(error.localizedDescription)"}}
 func makeLoop(start:Double,end:Double){saveTrim(start:start,end:end)}
 func writeStem(layer:Layer,to url:URL,seconds:Double,repeatAudio:Bool)throws{let source=try AVAudioFile(forReading:root.appendingPathComponent(layer.file));guard source.length>0 else{return};let output=try AVAudioFile(forWriting:url,settings:source.processingFormat.settings);var remaining=AVAudioFramePosition(ceil(seconds*source.processingFormat.sampleRate));while remaining>0{if source.framePosition>=source.length && repeatAudio{source.framePosition=0};let available=source.length-source.framePosition;let n=AVAudioFrameCount(min(65536,remaining,available>0 ? available:remaining));guard let buffer=AVAudioPCMBuffer(pcmFormat:source.processingFormat,frameCapacity:n)else{return};if available>0{try source.read(into:buffer,frameCount:n)}else{buffer.frameLength=n;if let channels=buffer.floatChannelData{for c in 0..<Int(buffer.format.channelCount){channels[c].initialize(repeating:0,count:Int(n))}}};try output.write(from:buffer);remaining-=AVAudioFramePosition(buffer.frameLength);if buffer.frameLength==0{break}}}
 // Exported names carry the layer and sketch titles so DAW tracks arrive labelled; the number keeps stems unique and in order.
 static func safeName(_ text:String,fallback:String)->String{let cleaned=text.components(separatedBy:CharacterSet(charactersIn:"/:\\").union(.controlCharacters)).joined(separator:"-").trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:".-")));return cleaned.isEmpty ? fallback:String(cleaned.prefix(60))}
 func stemName(_ index:Int,_ layer:Layer)->String{String(format:"%02d ",index+1)+Studio.safeName(layer.name,fallback:"Layer")}
 static func describe(_ format:AVAudioFormat)->String{"\(String(format:"%g",format.sampleRate/1000)) kHz, \(format.channelCount==1 ? "mono":format.channelCount==2 ? "stereo":"\(format.channelCount) channels")"}
 func exportTo(_ folder:URL)throws{
  guard let c=current else{return}
  try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
  var files:[String]=[];var rates:Set<Double>=[]
  for (i,layer) in c.layers.enumerated(){
   let name=stemName(i,layer);let stem=folder.appendingPathComponent(name+".wav")
   try writeStem(layer:layer,to:stem,seconds:length,repeatAudio:looping)
   if let midi=layer.midi{try midi.window(start:0,end:length,repeating:looping).write(to:folder.appendingPathComponent(name+".mid"))}
   let format=(try? AVAudioFile(forReading:stem))?.fileFormat;if let format{rates.insert(format.sampleRate)}
   files.append("\(i+1). \(layer.name): \(name).wav\(format.map{" (\(Studio.describe($0)))"} ?? "")\(layer.midi != nil ? " and \(name).mid":"")")
  }
  if c.layers.contains(where:{$0.midi?.soundID != nil}),let credits=SoundLibrary.locate("README.md"){
   try FileManager.default.copyItem(at:credits,to:folder.appendingPathComponent("Sound Credits.md"))
  }
  let readme="""
  Drag the WAV files into Logic or another DAW at the same starting position. Each file begins at zero and has the same duration. WAV files are 32-bit float.
  MIDI layers also include a .mid file with tempo, meter, velocity, sustain, and note timing. Import it onto a software instrument track and choose any instrument. The matching WAV contains the LoopStudio sound and reverb; use one version of that layer in your mix to avoid doubling it.
  Loop playback at export: \(looping ? "on (short layers repeated)":"off (short layers padded with silence)"). Volume and mute controls are for sketch playback; exported files retain their original levels.

  \(rates.count>1 ? "These layers use different sample rates. Make sure your DAW converts them to the project sample rate on import, or they will play at the wrong speed.\n":"")
  """+files.joined(separator:"\n")+"\n"
  try readme.write(to:folder.appendingPathComponent("Read me.txt"),atomically:true,encoding:.utf8)
 }
 func export(){guard let c=current,!c.layers.isEmpty else{return};let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.prompt="Export layers";guard panel.runModal() == .OK,let destination=panel.url else{return};let base=Studio.safeName(c.title,fallback:"LoopStudio sketch")+" (LoopStudio "+Date().formatted(.iso8601.year().month().day())+")";var folder=destination.appendingPathComponent(base);var copy=2;while FileManager.default.fileExists(atPath:folder.path){folder=destination.appendingPathComponent(base+" \(copy)");copy+=1};do{try exportTo(folder);NSWorkspace.shared.open(folder)}catch{self.error="Export failed: \(error.localizedDescription)"}}
 func openMicrophoneSettings(){if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"){NSWorkspace.shared.open(url)}}
 // Beats left in the count-in, counted down from the meter's top number.
 func countInBeats(remaining:Double)->Int{guard countInBars>0,remaining>0 else{return 0};let beats=min(meterParts[0]*countInBars,Int(ceil(remaining/(beatSeconds*4/Double(meterParts[1])))));return beats<=0 ? 0:(beats-1)%meterParts[0]+1}
 func importAudio(){guard !recording else{return};let panel=NSOpenPanel();panel.allowedContentTypes=[.audio];panel.allowsMultipleSelection=true;guard panel.runModal() == .OK else{return};for url in panel.urls{do{_ = try AVAudioPlayer(contentsOf:url);let filename=UUID().uuidString+"."+url.pathExtension;try FileManager.default.copyItem(at:url,to:root.appendingPathComponent(filename));if current == nil{newIdea()};edit{$0.layers.append(Layer(name:url.deletingPathExtension().lastPathComponent,file:filename));if $0.file.isEmpty{$0.file=filename}}}catch{self.error="Could not import \(url.lastPathComponent): \(error.localizedDescription)"}};save();if let id=selected{select(id)}}
 func reveal(){NSWorkspace.shared.open(root)}
 nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){Task{@MainActor in self.playing=false;self.position=self.length}}
}
// SwiftUI windows stop reporting canBecomeMain once they have closed, so a close is classified while its notification is delivered, never later.
enum WindowClose {
 // Sheets, alerts, and open/save panels are not app windows.
 static func isMain(_ window:NSWindow)->Bool{guard window.sheetParent==nil,!(window is NSPanel) else{return false};return window.canBecomeMain}
 static func isLast(_ window:NSWindow,among windows:[NSWindow])->Bool{isMain(window) && !windows.contains{$0 !== window && $0.isVisible && isMain($0)}}
 static func observe(_ closed:@escaping @MainActor (Bool)->Void)->Any{NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:nil,queue:.main){notification in guard let window=notification.object as? NSWindow else{return};MainActor.assumeIsolated{closed(isLast(window,among:NSApp.windows))}}}
}
enum TransportShortcut {
 static func action(_ key:String,blocked:Bool,isTyping:Bool,isRepeat:Bool)->String?{guard !blocked,!isTyping,!isRepeat else{return nil};return key==" " ? "play":key.lowercased()=="r" ? "record":nil}
}
func clock(_ seconds:Double)->String{let n=max(0,Int(seconds));return String(format:"%d:%02d",n/60,n%60)}
let ink=Color.primary
let muted=Color.secondary
let accent=Color(red:0.91,green:0.22,blue:0.25)
let paper=Color(nsColor:.windowBackgroundColor)
let surface=Color(nsColor:.textBackgroundColor)
let sidebarSurface=Color(nsColor:.controlBackgroundColor)
@MainActor final class ViewState: ObservableObject {
 @Published var trimming=false
 @Published var trimStart=0.0
 @Published var trimEnd=0.0
 @Published var guided=false
 @Published var tools=false
 @Published var step=0
 @Published var seed=0
 @Published var loopStart=0.0
 @Published var search=""
 @Published var deleting:Idea?
 // nil follows the Mac's appearance until the person picks light or dark.
 @Published var darkMode=UserDefaults.standard.object(forKey:"BounceDarkMode") as? Bool {didSet{UserDefaults.standard.set(darkMode,forKey:"BounceDarkMode")}}
 var scheme:ColorScheme?{darkMode.map{$0 ? .dark : .light}}
}
struct Content:View {
 @ObservedObject var studio:Studio
 @StateObject var ui=ViewState()
 @Environment(\.colorScheme) var colorScheme
 var hasAudio:Bool{!(studio.current?.layers.isEmpty ?? true)}
 var captureSourceIsPiano:Bool{studio.captureSource=="Piano MIDI"}
 var visibleIdeas:[Idea]{ui.search.isEmpty ? studio.ideas : studio.ideas.filter{$0.title.localizedCaseInsensitiveContains(ui.search)}}
 var body:some View {
 HStack(spacing:0){sidebar;Rectangle().fill(ink.opacity(0.09)).frame(width:1);VStack(spacing:0){header;ScrollView{VStack(spacing:24){sourceControls;if captureSourceIsPiano{PianoPanel(studio:studio,piano:studio.piano)};if ui.guided{guide};if hasAudio{player;layers}else if !captureSourceIsPiano{emptyState}}.frame(maxWidth:760).frame(maxWidth:.infinity).padding(.horizontal,36).padding(.top,32).padding(.bottom,28)};transport}.frame(maxWidth:.infinity)}
 .background(paper).foregroundStyle(ink).frame(minWidth:820,minHeight:650).preferredColorScheme(ui.scheme)
 .sheet(isPresented:$ui.trimming,onDismiss:{studio.stopTrimPreview()}){trimEditor}
 .sheet(isPresented:$ui.tools){tools.onAppear{studio.refreshDevices()}}
 .sheet(isPresented:$studio.showingPrivacy){PrivacyHelp(studio:studio).preferredColorScheme(ui.scheme)}
 .alert("LoopStudio",isPresented:Binding(get:{!studio.error.isEmpty},set:{if !$0{studio.error=""}})){if studio.error.contains("Privacy & Security → Microphone"){Button("Open System Settings"){studio.error="";studio.openMicrophoneSettings()}};Button("OK"){studio.error=""}}message:{Text(studio.error)}
 .confirmationDialog("Delete “\(ui.deleting?.title ?? "")”?",isPresented:Binding(get:{ui.deleting != nil},set:{if !$0{ui.deleting=nil}}),presenting:ui.deleting){idea in Button("Delete Sketch",role:.destructive){studio.deleteSketch(idea.id)}}message:{_ in Text("It leaves the list. Its audio files stay in the library folder, shown in Help → LoopStudio Privacy & Help.")}
 .onChange(of:studio.selected){ui.loopStart=0}
 // Opens on a blank page so R captures a new idea straight away; earlier sketches are one click away in the sidebar.
 // SwiftUI gives the Search field keyboard focus at launch, which would swallow R and Space; start with nothing focused.
 .onAppear{studio.configureSource();DispatchQueue.main.asyncAfter(deadline:.now()+0.1){Content.releaseTextFocus()}}
 }
 // Hands the keyboard back to the transport (R / Space) when a text field holds it.
 static func releaseTextFocus(){for window in NSApp.windows where window.firstResponder is NSText || window.firstResponder is NSTextField{window.makeFirstResponder(nil)}}
 var sourceControls:some View {
  VStack(alignment:.leading,spacing:8){
   Picker("Capture",selection:$studio.captureSource){
    Label("Guitar",systemImage:"guitars").tag("Guitar")
    Label("Voice",systemImage:"mic").tag("Voice")
    Label("MIDI",systemImage:"pianokeys").tag("Piano MIDI")
   }.pickerStyle(.segmented).labelsHidden().disabled(studio.recording)
   if !captureSourceIsPiano{
    HStack{Text(studio.devices.first{$0.id==studio.inputUID}?.name ?? "System microphone / audio input").lineLimit(1);Spacer();Button("Change"){ui.tools=true}.buttonStyle(.plain).foregroundStyle(accent).disabled(studio.recording)}.font(.system(size:11)).foregroundStyle(muted)
   }
  }
 }
 var sidebar:some View {
 VStack(alignment:.leading,spacing:0){
 HStack{Text("Sketches").font(.system(size:27,weight:.bold));Spacer();Button(action:studio.startNewIdea){Image(systemName:"plus").font(.system(size:17,weight:.medium)).foregroundStyle(accent)}.help("New sketch (⌘N)").accessibilityLabel("New sketch").disabled(studio.recording)}.padding(.horizontal,20).padding(.top,28).padding(.bottom,18)
 HStack(spacing:8){Image(systemName:"magnifyingglass").foregroundStyle(muted);TextField("Search",text:$ui.search).textFieldStyle(.plain).onExitCommand{ui.search="";Content.releaseTextFocus()}}.font(.system(size:13)).padding(.horizontal,11).padding(.vertical,9).background(surface).clipShape(RoundedRectangle(cornerRadius:9)).padding(.horizontal,16).padding(.bottom,18)
 ScrollView{LazyVStack(spacing:2){ForEach(visibleIdeas){idea in HStack(spacing:0){Button{studio.select(idea.id)}label:{VStack(alignment:.leading,spacing:6){Text(idea.title).font(.system(size:14,weight:.semibold)).lineLimit(1);HStack(spacing:7){Text(idea.created.formatted(.dateTime.month(.abbreviated).day().hour().minute()));Text("·");Text(idea.layers.count==1 ? "1 layer":"\(idea.layers.count) layers")}.font(.system(size:11)).foregroundStyle(muted)}.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,13).padding(.leading,13)}.buttonStyle(.plain);Menu{Button("Delete sketch…",role:.destructive){ui.deleting=idea}}label:{Image(systemName:"ellipsis").foregroundStyle(muted).frame(width:32,height:32)}.accessibilityLabel("More for \(idea.title)").menuStyle(.borderlessButton).frame(width:32).padding(.trailing,7).disabled(studio.recording)}.background(studio.selected==idea.id ? surface : Color.clear).clipShape(RoundedRectangle(cornerRadius:10)).padding(.horizontal,9).disabled(studio.recording)}}.padding(.bottom,12)}
 Divider();HStack{Button(action:studio.importAudio){Label("Import Audio",systemImage:"square.and.arrow.down")}.disabled(studio.recording);Spacer();Text("\(studio.ideas.count)").foregroundStyle(muted)}.font(.system(size:12)).padding(17)
 }.buttonStyle(.plain).frame(width:270).background(sidebarSurface)
 }
 var header:some View {
 HStack(spacing:14){VStack(alignment:.leading,spacing:4){if studio.current != nil{TextField("Untitled sketch",text:Binding(get:{studio.current?.title ?? ""},set:{v in studio.edit{$0.title=v}})).textFieldStyle(.plain).font(.system(size:25,weight:.semibold))}else{Text("New idea").font(.system(size:25,weight:.semibold));Text("Your next take starts a new sketch").font(.system(size:12)).foregroundStyle(muted)};if let date=studio.current?.created{Text(date.formatted(.dateTime.month(.wide).day().year().hour().minute())).font(.system(size:12)).foregroundStyle(muted)}};Spacer();if !studio.removedLayers.isEmpty{Button("Undo",action:studio.undoRemoveLayer).help("Restore the last deleted layer").disabled(studio.recording)};if hasAudio{Button(action:studio.export){Image(systemName:"square.and.arrow.up")}.help("Export for Logic").accessibilityLabel("Export layers").disabled(studio.recording)};Button{if studio.current==nil{studio.newIdea()};ui.tools=true}label:{Image(systemName:"slider.horizontal.3")}.help("Recording Options").accessibilityLabel("Recording options").disabled(studio.recording);Button{ui.guided.toggle()}label:{Image(systemName:"sparkles")}.help("Need a spark?").accessibilityLabel("Need a spark?");Button{ui.darkMode=colorScheme != .dark}label:{Image(systemName:colorScheme == .dark ? "sun.max.fill":"moon.fill")}.help(colorScheme == .dark ? "Use light appearance":"Use dark appearance").accessibilityLabel(colorScheme == .dark ? "Use light appearance":"Use dark appearance")}.buttonStyle(.plain).font(.system(size:16)).foregroundStyle(accent).padding(.horizontal,36).padding(.vertical,23).background(surface)
 }
 var transport:some View {
 VStack(spacing:13){HStack(spacing:38){Button{studio.setLoop(!studio.looping)}label:{Image(systemName:"repeat").foregroundStyle(studio.looping ? accent:muted).frame(width:32,height:32)}.disabled(!hasAudio || studio.recording).help("Loop playback").accessibilityLabel("Loop playback").accessibilityValue(studio.looping ? "On":"Off");Button(action:studio.togglePlay){Image(systemName:studio.playing ? "pause.fill":"play.fill").foregroundStyle(ink).font(.system(size:23)).frame(width:42,height:42)}.disabled(!hasAudio || studio.recording).help(studio.playing ? "Pause":"Play").accessibilityLabel(studio.playing ? "Pause":"Play");Button(action:studio.record){ZStack{Circle().stroke(accent,lineWidth:3).frame(width:68,height:68);Circle().fill(accent).frame(width:54,height:54);if studio.recording{RoundedRectangle(cornerRadius:4).fill(.white).frame(width:21,height:21)}}}.keyboardShortcut("r",modifiers:[.command,.shift]).help(studio.recording ? "Stop recording":"Record").accessibilityLabel(studio.recording ? "Stop recording":"Record")
 Button{if captureSourceIsPiano{studio.piano.silence()}else{studio.toggleInputCheck()}}label:{Image(systemName:captureSourceIsPiano ? "speaker.slash" : studio.checkingInput ? "mic.fill":"mic").foregroundStyle(studio.checkingInput ? accent:muted).frame(width:32,height:32)}.help(captureSourceIsPiano ? "Silence piano notes":studio.checkingInput ? "Stop input check":"Check microphone level").accessibilityLabel(captureSourceIsPiano ? "Silence piano notes":studio.checkingInput ? "Stop input check":"Check microphone level").disabled(studio.recording && !captureSourceIsPiano);Button{studio.stopPlayers();ui.trimStart=0;ui.trimEnd=studio.length;ui.trimming=true}label:{Image(systemName:"crop").foregroundStyle(muted).frame(width:32,height:32)}.disabled(!hasAudio || studio.recording).help("Trim recording").accessibilityLabel("Trim recording")}.buttonStyle(.plain)
 HStack(spacing:8){if studio.recording{Circle().fill(accent).frame(width:7,height:7)};Text(studio.recording ? (studio.countdown>0 ? "Count in · \(studio.countdown)":"Recording · \(clock(Double(studio.recordSeconds)))") : (hasAudio ? "Add \(captureSourceIsPiano ? "piano" : studio.captureSource.lowercased()) layer":"Record \(captureSourceIsPiano ? "piano" : studio.captureSource.lowercased())"));if studio.checkingInput || studio.recording{ProgressView(value:min(1,studio.level)).tint(accent).frame(width:82)}}.font(.system(size:12,weight:.medium)).foregroundStyle(studio.recording ? accent:muted)
 }.frame(maxWidth:.infinity).padding(.vertical,18).background(surface).overlay(alignment:.top){Rectangle().fill(ink.opacity(0.08)).frame(height:1)}
 }
 var player:some View {
 VStack(spacing:15){HStack(spacing:2){ForEach(0..<65,id:\.self){i in Capsule().fill(Double(i)/65 < (studio.length>0 ? studio.position/studio.length:0) ? accent:accent.opacity(0.35)).frame(maxWidth:.infinity).frame(height:CGFloat(5+70*studio.wave[i]))}}.frame(height:86).accessibilityLabel("Audio waveform")
 Slider(value:Binding(get:{studio.position},set:studio.seek),in:0...max(0.01,studio.length)).tint(accent).disabled(studio.recording)
 HStack{Text(clock(studio.position));Spacer();Text(clock(studio.length))}.font(.system(size:12,design:.monospaced)).foregroundStyle(muted)
 }.padding(28).background(surface).clipShape(RoundedRectangle(cornerRadius:17))
 }
 var emptyState:some View {VStack(spacing:17){Image(systemName:"waveform").font(.system(size:58,weight:.ultraLight)).foregroundStyle(accent);Text(studio.current==nil ? "Catch an idea":"Ready to record").font(.system(size:22,weight:.semibold));Text("Press R or the red button, then play or sing. Press R again to stop; it saves by itself. Record again to add a layer on top.").font(.system(size:13)).foregroundStyle(muted).multilineTextAlignment(.center)}.frame(maxWidth:.infinity,minHeight:320)}
 var trimEditor:some View {
 VStack(spacing:24){HStack{Text("Trim loop").font(.system(size:23,design:.serif));Spacer();Button("Cancel"){ui.trimming=false}.keyboardShortcut(.cancelAction)}
 HStack(spacing:3){ForEach(0..<65,id:\.self){i in Capsule().fill(Double(i)/65*studio.length>=ui.trimStart && Double(i)/65*studio.length<=ui.trimEnd ? accent:ink.opacity(0.12)).frame(height:CGFloat(3+45*studio.wave[i]))}}.frame(height:52)
 trimControl("Start",value:$ui.trimStart,range:0...max(0,ui.trimEnd-0.02))
 trimControl("End",value:$ui.trimEnd,range:min(studio.length,ui.trimStart+0.02)...max(0.02,studio.length))
 HStack{Text(String(format:"%.3f s",ui.trimEnd-ui.trimStart)).foregroundStyle(muted);Spacer();Button(studio.trimPlaying ? "Stop preview":"Preview loop"){studio.previewTrim(start:ui.trimStart,end:ui.trimEnd)};Button("Save loop"){studio.saveTrim(start:ui.trimStart,end:ui.trimEnd);if studio.error.isEmpty{ui.trimming=false}}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(accent)}
 }.padding(30).frame(width:540).background(paper).foregroundStyle(ink).preferredColorScheme(ui.scheme)
 }
 func trimControl(_ title:String,value:Binding<Double>,range:ClosedRange<Double>)->some View{VStack(spacing:8){HStack{Text(title);Spacer();Button{studio.stopTrimPreview();value.wrappedValue=max(range.lowerBound,value.wrappedValue-0.01)}label:{Image(systemName:"minus")};Text(String(format:"%.3f s",value.wrappedValue)).monospacedDigit().frame(width:80);Button{studio.stopTrimPreview();value.wrappedValue=min(range.upperBound,value.wrappedValue+0.01)}label:{Image(systemName:"plus")}};Slider(value:Binding(get:{value.wrappedValue},set:{studio.stopTrimPreview();value.wrappedValue=$0}),in:range).tint(accent)}.font(.system(size:13))}
 var layers:some View {
 ScrollView{VStack(spacing:8){ForEach(studio.current?.layers ?? []){layer in HStack(spacing:12){Image(systemName:layer.midi != nil ? "pianokeys":layer.source=="Voice" ? "mic":"waveform").foregroundStyle(accent.opacity(layer.muted ? 0.3:0.8));TextField("Layer",text:Binding(get:{studio.current?.layers.first{$0.id==layer.id}?.name ?? layer.name},set:{v in studio.edit{idea in if let i=idea.layers.firstIndex(where:{$0.id==layer.id}){idea.layers[i].name=v}}})).textFieldStyle(.plain).font(.system(size:13));Slider(value:Binding(get:{Double(studio.current?.layers.first{$0.id==layer.id}?.volume ?? 1)},set:{studio.updateLayer(layer.id,volume:Float($0))}),in:0...1).tint(muted).frame(width:80).accessibilityLabel("Volume for \(layer.name)");Text("\(Int((layer.volume*100).rounded()))%").font(.system(size:11,design:.monospaced)).foregroundStyle(muted).frame(width:36,alignment:.trailing).accessibilityLabel("\(Int((layer.volume*100).rounded())) percent volume");Button{studio.updateLayer(layer.id,mute:!layer.muted)}label:{Image(systemName:layer.muted ? "speaker.slash":"speaker.wave.2").foregroundStyle(layer.muted ? muted:ink)}.buttonStyle(.plain).help(layer.muted ? "Unmute":"Mute").accessibilityLabel(layer.muted ? "Unmute \(layer.name)":"Mute \(layer.name)");Button{studio.toggleSolo(layer.id)}label:{Text("S").font(.system(size:11,weight:.semibold)).foregroundStyle(studio.soloLayer==layer.id ? .white:muted).frame(width:23,height:23).background(studio.soloLayer==layer.id ? accent:Color.clear).clipShape(Circle())}.buttonStyle(.plain).help("Solo layer").accessibilityLabel("Solo \(layer.name)");Button{studio.removeLayer(layer.id)}label:{Image(systemName:"trash").foregroundStyle(muted)}.buttonStyle(.plain).help("Delete layer").accessibilityLabel("Delete \(layer.name)").disabled(studio.recording)}.padding(15).background(surface).clipShape(RoundedRectangle(cornerRadius:12))}}}.frame(maxHeight:200)
 }
 var tools:some View {
 VStack(alignment:.leading,spacing:24){HStack{Text("Recording options").font(.system(size:23,weight:.semibold));Spacer();Button("Done"){ui.tools=false}.keyboardShortcut(.cancelAction)}
 if captureSourceIsPiano{PianoSettings(studio:studio,piano:studio.piano);Divider()}
 HStack{TextField("BPM",value:Binding(get:{studio.current?.bpm ?? 90},set:{v in if v.isFinite{studio.edit{$0.bpm=max(30,min(300,v))}}}),format:.number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width:60);Text("BPM").foregroundStyle(muted);Button("Tap tempo",action:studio.tapTempo);Spacer();Picker("Meter",selection:Binding(get:{studio.current?.meter ?? "4/4"},set:{v in studio.edit{$0.meter=v}})){ForEach(["2/4","3/4","4/4","5/4","6/8","7/8","9/8","12/8"],id:\.self){Text($0)}}.frame(width:130)}
 Picker("Record",selection:$studio.recordBars){Text("Free length").tag(0);Text("1 bar").tag(1);Text("2 bars").tag(2);Text("4 bars").tag(4)}.pickerStyle(.segmented)
 HStack{Picker("Count-in",selection:$studio.countInBars){Text("Off").tag(0);Text("1 bar").tag(1);Text("2 bars").tag(2);Text("4 bars").tag(4)}.frame(width:190);Spacer();Toggle("Metronome",isOn:$studio.metronome).toggleStyle(.checkbox)}
 if !captureSourceIsPiano{VStack(alignment:.leading,spacing:4){Toggle("Hear yourself while recording",isOn:$studio.monitorInput).toggleStyle(.checkbox);Text("Plays your input through the output, also during the input check. Use headphones: speakers near a microphone will feed back.").font(.system(size:11)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)}}
 Divider()
 VStack(spacing:12){Picker("Input",selection:$studio.inputUID){Text("System default").tag("");ForEach(studio.devices.filter{$0.input}){Text($0.name).tag($0.id)}};if let device=studio.devices.first(where:{$0.id==studio.inputUID}),device.inputChannels>1{Picker("Input channel",selection:$studio.inputChannel){ForEach(0..<device.inputChannels,id:\.self){Text("Channel \($0+1)").tag($0)}}};Picker("Output",selection:$studio.outputUID){Text("System default").tag("");ForEach(studio.devices.filter{$0.output}){Text($0.name).tag($0.id)}};HStack{Spacer();Button("Refresh devices",action:studio.refreshDevices).font(.system(size:11))}}
 if hasAudio && studio.current?.layers.count==1{Divider();HStack{Picker("Loop",selection:Binding(get:{studio.current?.bars ?? 2},set:{v in studio.edit{$0.bars=v}})){ForEach([1,2,4,8],id:\.self){Text("\($0) \($0==1 ? "bar":"bars")").tag($0)}}.frame(width:150);Spacer();Text(String(format:"%.2f s",studio.barSeconds*Double(studio.current?.bars ?? 2))).foregroundStyle(muted)}
 HStack{Text("Start");TextField("Seconds",value:$ui.loopStart,format:.number.precision(.fractionLength(2))).textFieldStyle(.roundedBorder).frame(width:65);Text("sec").foregroundStyle(muted);Spacer();Button("Use playhead"){ui.loopStart=studio.position}}
 Button("Make loop"){studio.makeLoop(start:max(0,ui.loopStart),end:max(0,ui.loopStart)+studio.barSeconds*Double(studio.current?.bars ?? 2));if studio.error.isEmpty{ui.tools=false}}.buttonStyle(.borderedProminent).tint(accent).frame(maxWidth:.infinity)
 }
 }.font(.system(size:13)).padding(30).frame(width:520).background(paper).foregroundStyle(ink).preferredColorScheme(ui.scheme)
 }
 let seeds=["Play two familiar chords. Keep one rhythm you like.","Make a short guitar phrase with just three notes.","Mute the strings. Record a rhythm, then hum over it.","Hum a melody first. Find two chords underneath it.","Pick a feeling. Play one chord three different ways.","Play familiar chords with a new rhythm.","Open an older sketch. Add long notes and silence."]
 let steps=["", "Loop a short guitar phrase. Tap its tempo if you need to.", "Loop your guitar. Put on headphones and record a humming layer.", "Keep your favourite melody. Repeat it with a different ending.", "Record a second section with a different rhythm or energy.", "Record a rough beginning, main part, contrast, and return.", "Export your layers. Build the production in Logic."]
 var guide:some View{VStack(alignment:.leading,spacing:12){HStack{Image(systemName:"sparkles").foregroundStyle(accent);Text(ui.step==0 ? seeds[ui.seed]:steps[ui.step]).font(.system(size:14,design:.serif)).fixedSize(horizontal:false,vertical:true);Spacer();Button{ui.guided=false}label:{Image(systemName:"xmark")}.buttonStyle(.plain).foregroundStyle(muted)};HStack{if ui.step==0{Button("Another idea"){ui.seed=(ui.seed+1)%seeds.count}}else{Button("Back"){ui.step-=1}};Spacer();Button(ui.step==6 ? "Start again":"Next"){ui.step=(ui.step+1)%steps.count}}.buttonStyle(.plain).font(.system(size:11)).foregroundStyle(accent)}.padding(18).background(surface).clipShape(RoundedRectangle(cornerRadius:14))}
}
struct PrivacyHelp:View {
 @ObservedObject var studio:Studio
 // The published policy's address comes from Info.plist (BouncePrivacyPolicyURL); no link is shown until one is set.
 static var policy:URL?{(Bundle.main.object(forInfoDictionaryKey:"BouncePrivacyPolicyURL") as? String).flatMap{URL(string:$0)}.flatMap{$0.scheme=="https" && $0.host != nil ? $0:nil}}
 let sections=[
  ("Recording","LoopStudio uses the microphone or audio input only while you record a Guitar or Voice layer, or while the microphone button checks the input level. macOS asks first; you can change this in System Settings → Privacy & Security → Microphone. \"Hear yourself while recording\", when turned on in Options, plays the input to your output as it happens and is never stored. There is no background recording: closing the last Bounce window stops and saves a recording in progress. While a take records, a small note in the library's \"Takes in progress\" folder lets Bounce recover it if LoopStudio quits unexpectedly; it is removed when the take is saved."),
  ("MIDI","When MIDI is selected, LoopStudio listens to connected MIDI keyboards (all of them, or the one chosen in Options), the on-screen keys, and the A–K computer keys, and plays notes locally. A recorded take keeps its notes, velocity, sustain, pitch bend, and controller messages in the library and in a .mid file. MIDI recording does not use the microphone."),
  ("Stored on this Mac","Recordings (WAV), MIDI files, sketch titles, notes, tempo and layer settings (library.json), device, sound and reverb choices, and the appearance setting stay on this Mac. LoopStudio has no account, analytics, or advertising, \(EditionPrivacy.network) Your Mac's own backups, such as Time Machine, may include the library folder."),
  ("What deleting keeps","To allow undo and recovery, Delete sketch moves the sketch's details to the \"Deleted sketches\" folder and keeps its audio; deleting a layer keeps its audio for Undo; trimming and Make loop keep the original take and a \"before-trim\" copy of the sketch details. Imported audio is copied into the library and your original file is not changed. To remove everything permanently, quit LoopStudio and delete the library folder."),
  ("Exports","Export writes numbered WAV files named after each layer, matching .mid files for MIDI layers, \"Read me.txt\", and \"Sound Credits.md\" for instrument layers into a new folder in the location you choose, then shows it in Finder. Exported files are yours; LoopStudio does not track them."),
  ("Permissions","Microphone, and access to the files and folders you choose in Import Audio and Export. Nothing else."),
  ("Sound credits","Grand Piano: Salamander Grand Piano by Alexander Holm, CC BY 3.0 (creativecommons.org/licenses/by/3.0), SF2 edition by FreePats (freepats.zenvoid.org). Warm Upright: Upright Piano KW by FreePats, CC0 1.0. Electric Piano, guitars, bass, strings and pad: MuseScore General, MIT License. The complete notices are included in the app and in exports. These sound banks are not part of LoopStudio's license: each is provided under its own license, and nothing in the App Store license agreement limits your rights under those licenses."),
  ("Shortcuts","R records or stops, Space plays or pauses, Command-N starts a new sketch, and A W S E D F T G Y H U J K play the MIDI instrument.")
 ]
 var body:some View{
  VStack(alignment:.leading,spacing:16){
   HStack{Text("Privacy & Help").font(.system(size:23,weight:.semibold));Spacer();Button("Done"){studio.showingPrivacy=false}.keyboardShortcut(.defaultAction)}
   ScrollView{VStack(alignment:.leading,spacing:14){ForEach(sections,id:\.0){section in VStack(alignment:.leading,spacing:4){Text(section.0).font(.system(size:13,weight:.semibold));Text(section.1).fixedSize(horizontal:false,vertical:true).foregroundStyle(muted)}}
    VStack(alignment:.leading,spacing:4){Text("Library folder").font(.system(size:13,weight:.semibold));Text(studio.root.path).textSelection(.enabled).foregroundStyle(muted)}
   }.frame(maxWidth:.infinity,alignment:.leading)}
   HStack{if let url=PrivacyHelp.policy{Link("Privacy Policy",destination:url)};Spacer();Button("Show Library in Finder",action:studio.reveal)}
  }.font(.system(size:12)).padding(30).frame(width:560,height:620).background(paper).foregroundStyle(ink)
 }
}
struct PianoPanel:View {
 @ObservedObject var studio:Studio
 @ObservedObject var piano:MIDIPiano
 @FocusState private var performanceFocused:Bool
 var body:some View{
  VStack(alignment:.leading,spacing:14){
   HStack(spacing:12){
    Image(systemName:"pianokeys").foregroundStyle(accent)
    Picker("Sound",selection:Binding(get:{piano.soundID},set:{value in
     let previous=piano.soundID;piano.soundID=value
     do{try piano.loadSound();studio.savePreferences();performanceFocused=true}catch{piano.soundID=previous;studio.error="Could not load sound: \(error.localizedDescription)"}
    })){ForEach(SoundLibrary.available){sound in Text(sound.name).tag(sound.id)}}.labelsHidden().frame(maxWidth:200).disabled(studio.recording)
    Spacer(minLength:0)
    Button{piano.showKeys.toggle();performanceFocused=true}label:{Image(systemName:"keyboard")}.buttonStyle(.plain).foregroundStyle(muted).help("Show or hide piano keys")
   }
   HStack(spacing:6){Circle().fill(piano.running ? Color.green:muted).frame(width:6,height:6);Text(piano.connectedInputCount>0 ? "MIDI input ready":"Play below or use your computer keyboard").lineLimit(1);Spacer(minLength:0)}.font(.system(size:11)).foregroundStyle(muted)
   if piano.sources.isEmpty || piano.showKeys{
    pianoKeys
    HStack(spacing:8){
   Button{piano.releaseTypingKeys();piano.octave=max(1,piano.octave-1);performanceFocused=true}label:{Image(systemName:"minus")}.help("Lower octave")
     Text("C\(piano.octave)").monospacedDigit().frame(width:25)
   Button{piano.releaseTypingKeys();piano.octave=min(6,piano.octave+1);performanceFocused=true}label:{Image(systemName:"plus")}.help("Higher octave")
     Spacer();Button("Play A–K · R to record · Space to listen"){performanceFocused=true}.font(.system(size:10)).help("Focus the piano for musical typing")
    }.buttonStyle(.plain).font(.system(size:11)).foregroundStyle(muted)
   }
   if !piano.running{Button("Enable piano"){studio.configureSource()}.foregroundStyle(accent)}
  }.padding(18).background(surface).clipShape(RoundedRectangle(cornerRadius:14)).focusable().focused($performanceFocused).focusEffectDisabled().onAppear{performanceFocused=true}
 }
 var pianoKeys:some View{
  GeometryReader{geometry in
   let width=geometry.size.width/14
   let white=[0,2,4,5,7,9,11,12,14,16,17,19,21,23]
   let black=[(1,0),(3,1),(6,3),(8,4),(10,5),(13,7),(15,8),(18,10),(20,11),(22,12)]
   ZStack(alignment:.topLeading){
    HStack(spacing:1){ForEach(white,id:\.self){offset in PianoKey(piano:piano,number:UInt8((piano.octave+1)*12+offset),black:false,label:keyLabel(offset),focus:{performanceFocused=true}).frame(maxWidth:.infinity)}}
    ForEach(0..<black.count,id:\.self){index in
     let item=black[index]
     PianoKey(piano:piano,number:UInt8((piano.octave+1)*12+item.0),black:true,label:keyLabel(item.0),focus:{performanceFocused=true}).frame(width:width*0.60,height:51).offset(x:width*CGFloat(item.1+1)-width*0.30)
    }
   }
  }.frame(height:83).disabled(!piano.running)
 }
 func keyLabel(_ offset:Int)->String{offset<MIDIPiano.typingKeys.count ? MIDIPiano.typingKeys[offset].uppercased():""}
}
struct PianoKey:View {
 @ObservedObject var piano:MIDIPiano
 let number:UInt8
 let black:Bool
 let label:String
 let focus:()->Void
 var body:some View{
  RoundedRectangle(cornerRadius:4).fill(piano.pressed.contains(number) ? accent:black ? Color(white:0.15):Color(white:0.97))
   .overlay{RoundedRectangle(cornerRadius:4).stroke(Color.black.opacity(0.13),lineWidth:1)}
   .overlay(alignment:.bottom){Text(label).font(.system(size:9,weight:.medium)).foregroundStyle(black ? Color.white.opacity(0.65):Color.black.opacity(0.4)).padding(.bottom,7)}
   .onLongPressGesture(minimumDuration:.infinity,maximumDistance:.infinity,pressing:{if $0{focus()};piano.note(number,down:$0)},perform:{})
   .accessibilityLabel("Piano note \(number)")
   .accessibilityAddTraits(.isButton)
   .accessibilityAction{focus();piano.note(number,down:true);DispatchQueue.main.asyncAfter(deadline:.now()+0.3){piano.note(number,down:false)}}
 }
}
struct PianoSettings:View {
 @ObservedObject var studio:Studio
 @ObservedObject var piano:MIDIPiano
 var body:some View{
  VStack(alignment:.leading,spacing:13){
   Picker("MIDI input",selection:$piano.selectedInput){Text("All connected keyboards").tag(Int32(0));ForEach(piano.sources){Text($0.name).tag($0.id)};if piano.selectedInput != 0 && !piano.sources.contains(where:{$0.id==piano.selectedInput}){Text("Disconnected keyboard").tag(piano.selectedInput)}}
   HStack{Text("Reverb");Slider(value:$piano.reverbAmount,in:0...60).tint(accent);Text("\(Int(piano.reverbAmount))%").monospacedDigit().frame(width:34)}
   HStack{Text(piano.sound.credit).font(.system(size:10)).foregroundStyle(muted);Spacer();Button("Refresh MIDI",action:piano.refreshSources).font(.system(size:11))}
  }.onChange(of:piano.selectedInput){studio.savePreferences()}.onChange(of:piano.reverbAmount){studio.savePreferences()}
 }
}
@MainActor class Lifecycle:NSObject,NSApplicationDelegate {
 var studio:Studio?;var keyMonitor:Any?;var closeObserver:Any?;var inactiveObserver:Any?
 func installShortcuts(){
  guard keyMonitor==nil else{return}
  keyMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]){[weak self] event in
   guard let self,let studio=self.studio else{return event}
   let key=event.charactersIgnoringModifiers?.lowercased() ?? ""
   if event.type == .keyUp{
    if studio.captureSource=="Piano MIDI",studio.piano.typing(key,down:false){return nil}
    return event
   }
   guard let window=NSApp.keyWindow else{return event}
   let blocked = !event.modifierFlags.intersection([.command,.control,.option]).isEmpty || window.attachedSheet != nil || window.sheetParent != nil || NSApp.modalWindow != nil
   let typing=window.firstResponder is NSTextView || window.firstResponder is NSTextField
   if !blocked && !typing && studio.captureSource=="Piano MIDI",studio.piano.typing(key,down:true){return nil}
   guard let action=TransportShortcut.action(key,blocked:blocked,isTyping:typing,isRepeat:event.isARepeat)else{return event}
   if action=="play"{studio.togglePlay()}else{studio.record()};return nil
  }
  closeObserver=WindowClose.observe{[weak self] last in self?.studio?.windowClosed(last:last)}
  inactiveObserver=NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.studio?.piano.releaseTypingKeys()}}
 }
 func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
  studio?.stopTrimPreview();studio?.stopInputCheck()
  if studio?.recording == true{studio?.stopRecording()}
  studio?.piano.shutdown();studio?.save()
  if let keyMonitor{NSEvent.removeMonitor(keyMonitor)}
  if let closeObserver{NotificationCenter.default.removeObserver(closeObserver)}
  if let inactiveObserver{NotificationCenter.default.removeObserver(inactiveObserver)}
  return .terminateNow
 }
 func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
}
@main struct BounceApp:App {@NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle;@StateObject var studio=Studio();var body:some Scene{WindowGroup("LoopStudio"){EditionGate{Content(studio:studio).onAppear{lifecycle.studio=studio;lifecycle.installShortcuts()}}}.commands{EditionCommands();CommandGroup(replacing:.newItem){Button("New Sketch",action:studio.startNewIdea).keyboardShortcut("n").disabled(Edition.isLocked);Button("Record an idea",action:studio.record).keyboardShortcut("r",modifiers:[.command,.shift]).disabled(Edition.isLocked);Button("Import audio",action:studio.importAudio).keyboardShortcut("o").disabled(Edition.isLocked)};CommandGroup(replacing:.help){Button("LoopStudio Privacy & Help"){studio.showingPrivacy=true}}}}
}
// No license gate: these are no-op hooks kept from a planned paid edition, which is not part of this repository.
#if !CHANNEL_DIRECT
@MainActor enum Edition{static var isLocked:Bool{false}}
enum EditionPrivacy{static let network="makes no network connections, and sends nothing to the developer or anyone else."}
struct EditionGate<C:View>:View{@ViewBuilder var content:()->C;var body:some View{content()}}
struct EditionCommands:Commands{var body:some Commands{EmptyCommands()}}
#endif
