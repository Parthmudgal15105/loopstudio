import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreAudio
import AudioUnit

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

struct AudioInputRoute:Codable {var input="";var channel=0}
struct RecordingSettings:Codable {var input="";var output="";var bars=0;var metronome=false;var countIn=false;var channel:Int?=nil;var source:String?=nil;var midiInput:Int32?=nil;var pianoProgram:UInt8?=nil;var reverb:Double?=nil;var sound:String?=nil;var audioRoutes:[String:AudioInputRoute]?=nil}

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
 @Published var checkingInput=false;var inputMonitor:CaptureRecorder?; @Published var devices:[AudioDevice]=[]; @Published var soloLayer:UUID?; var preferencesReady=false; @Published var inputChannel=0{didSet{stopInputCheck();savePreferences()}}; @Published var inputUID=""{didSet{stopInputCheck();inputChannel=0;savePreferences()}}; @Published var outputUID=""{didSet{savePreferences();routeOutput()}}; @Published var recordBars=0{didSet{savePreferences()}}; @Published var metronome=false{didSet{savePreferences()}}; @Published var removedLayers:[RemovedLayer]=[]; @Published var countIn=false{didSet{savePreferences()}}; @Published var countdown=0; @Published var tapMessage="Tap along to your phrase"; var taps:[Double]=[]; var countPlayer:AVAudioPlayer?; @Published var wave:[Double]=Array(repeating:0.02,count:65); @Published var level=0.0; @Published var ideas:[Idea]=[]; @Published var selected:UUID?; @Published var recording=false; @Published var playing=false; @Published var looping=false; @Published var position=0.0; @Published var length=0.0; @Published var error=""; @Published var recordSeconds=0
 var players:[UUID:AVAudioPlayer]=[:]; var overdubbing=false; var recorder:CaptureRecorder?; var player:AVAudioPlayer?; var recordingURL:URL?; var ticker:Timer?; var recordStarted=Date()
 let root=ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"].map{URL(fileURLWithPath:$0,isDirectory:true)} ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Bounce",isDirectory:true)
 override init(){super.init();piano.failed={[weak self] message in self?.error=message};do {try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]);try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:root.path)}catch{self.error="Could not load library: \(error.localizedDescription)"};loadLibrary();recoverInterruptedTakes();refreshDevices();if let data=try? Data(contentsOf:root.appendingPathComponent("recording-settings.json")),let settings=try? JSONDecoder().decode(RecordingSettings.self,from:data){inputUID=settings.input;outputUID=settings.output;recordBars=settings.bars;metronome=settings.metronome;countIn=settings.countIn;inputChannel=settings.channel ?? 0;captureSource=["Guitar","Voice","Piano MIDI"].contains(settings.source ?? "") ? settings.source! : "Guitar";piano.selectedInput=settings.midiInput ?? 0;piano.soundID=settings.sound ?? (settings.pianoProgram==4 ? "electric":"grand");piano.reverbAmount=max(0,min(60,settings.reverb ?? 18));audioRoutes=settings.audioRoutes ?? [captureSource=="Voice" ? "Voice":"Guitar":AudioInputRoute(input:inputUID,channel:inputChannel)]};preferencesReady=true;ticker=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){[weak self] _ in Task{@MainActor in guard let s=self else{return};if s.playing{s.position=s.player?.currentTime ?? 0;if !s.recording && !s.looping && !s.players.values.contains(where:{$0.isPlaying}){s.playing=false;s.position=s.length}};if s.checkingInput{s.level=pow(10,Double(s.inputMonitor?.averagePower(forChannel:0) ?? -80)/20)};if s.recording{s.recorder?.updateMeters();s.level=s.piano.capture?.level ?? pow(10,Double(s.recorder?.averagePower(forChannel:0) ?? -80)/20);s.countdown=s.countInBeats(remaining:s.recordStarted.timeIntervalSinceNow);s.recordSeconds=max(0,Int(Date().timeIntervalSince(s.recordStarted)))}}}}
 var anchorDuration:Double?{guard let first=current?.layers.first,let duration=players[first.id]?.duration,duration>0 else{return nil};return duration}
 var takeDuration:Double?{anchorDuration ?? fixedDuration}
 var fixedDuration:Double?{[1,2,4].contains(recordBars) ? barSeconds*Double(recordBars):nil}
 var current:Idea?{ideas.first{$0.id==selected}}
 // A library that exists but cannot be read is never replaced; this session saves to a separate file instead.
 var libraryFile="library.json"
 @Published var showingPrivacy=false
 var beatSeconds:Double{MusicMath.beatSeconds(bpm:current?.bpm ?? 90)}
 var meterParts:[Int]{MusicMath.meterParts(meter:current?.meter ?? "4/4")}
 var barSeconds:Double{MusicMath.barSeconds(beatSeconds:beatSeconds,meterParts:meterParts)}
 // Microphone prompts answer later. Only one start waits at a time, and changing the source, stopping the check, or closing the last window cancels it.
 var pendingRecord:UUID?;var pendingInputCheck:UUID?
 var microphoneStatus:()->AVAuthorizationStatus={AVCaptureDevice.authorizationStatus(for:.audio)}
 var requestMicrophone:(@escaping @Sendable (Bool)->Void)->Void={AVCaptureDevice.requestAccess(for:.audio,completionHandler:$0)}
 var trimPlayers:[AVAudioPlayer]=[];var trimFolder:URL?;@Published var trimPlaying=false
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
 .confirmationDialog("Delete “\(ui.deleting?.title ?? "")”?",isPresented:Binding(get:{ui.deleting != nil},set:{if !$0{ui.deleting=nil}}),presenting:ui.deleting){idea in Button("Delete Recording",role:.destructive){studio.deleteSketch(idea.id)}}message:{_ in Text("It leaves the list. Its audio files stay in the library folder, shown in Help → LoopStudio Privacy & Help.")}
 .onChange(of:studio.selected){ui.loopStart=0}
 .onAppear{if studio.selected==nil,let first=studio.ideas.first{studio.select(first.id)};studio.configureSource()}
 }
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
 HStack{Text("Recordings").font(.system(size:27,weight:.bold));Spacer();Button(action:studio.newIdea){Image(systemName:"plus").font(.system(size:17,weight:.medium)).foregroundStyle(accent)}.help("New recording").accessibilityLabel("New recording").disabled(studio.recording)}.padding(.horizontal,20).padding(.top,28).padding(.bottom,18)
 HStack(spacing:8){Image(systemName:"magnifyingglass").foregroundStyle(muted);TextField("Search",text:$ui.search).textFieldStyle(.plain)}.font(.system(size:13)).padding(.horizontal,11).padding(.vertical,9).background(surface).clipShape(RoundedRectangle(cornerRadius:9)).padding(.horizontal,16).padding(.bottom,18)
 ScrollView{LazyVStack(spacing:2){ForEach(visibleIdeas){idea in HStack(spacing:0){Button{studio.select(idea.id)}label:{VStack(alignment:.leading,spacing:6){Text(idea.title).font(.system(size:14,weight:.semibold)).lineLimit(1);HStack(spacing:7){Text(idea.created.formatted(.dateTime.month(.abbreviated).day().hour().minute()));Text("·");Text(idea.layers.count==1 ? "1 layer":"\(idea.layers.count) layers")}.font(.system(size:11)).foregroundStyle(muted)}.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,13).padding(.leading,13)}.buttonStyle(.plain);Menu{Button("Delete recording…",role:.destructive){ui.deleting=idea}}label:{Image(systemName:"ellipsis").foregroundStyle(muted).frame(width:32,height:32)}.accessibilityLabel("More for \(idea.title)").menuStyle(.borderlessButton).frame(width:32).padding(.trailing,7).disabled(studio.recording)}.background(studio.selected==idea.id ? surface : Color.clear).clipShape(RoundedRectangle(cornerRadius:10)).padding(.horizontal,9).disabled(studio.recording)}}.padding(.bottom,12)}
 Divider();HStack{Button(action:studio.importAudio){Label("Import Audio",systemImage:"square.and.arrow.down")}.disabled(studio.recording);Spacer();Text("\(studio.ideas.count)").foregroundStyle(muted)}.font(.system(size:12)).padding(17)
 }.buttonStyle(.plain).frame(width:270).background(sidebarSurface)
 }
 var header:some View {
 HStack(spacing:14){VStack(alignment:.leading,spacing:4){if studio.current != nil{TextField("Untitled recording",text:Binding(get:{studio.current?.title ?? ""},set:{v in studio.edit{$0.title=v}})).textFieldStyle(.plain).font(.system(size:25,weight:.semibold))}else{Text("All Recordings").font(.system(size:25,weight:.semibold))};if let date=studio.current?.created{Text(date.formatted(.dateTime.month(.wide).day().year().hour().minute())).font(.system(size:12)).foregroundStyle(muted)}};Spacer();if !studio.removedLayers.isEmpty{Button("Undo",action:studio.undoRemoveLayer).help("Restore the last deleted layer").disabled(studio.recording)};if hasAudio{Button(action:studio.export){Image(systemName:"square.and.arrow.up")}.help("Export for Logic").accessibilityLabel("Export layers").disabled(studio.recording)};Button{if studio.current==nil{studio.newIdea()};ui.tools=true}label:{Image(systemName:"slider.horizontal.3")}.help("Recording Options").accessibilityLabel("Recording options").disabled(studio.recording);Button{ui.guided.toggle()}label:{Image(systemName:"sparkles")}.help("Need a spark?").accessibilityLabel("Need a spark?");Button{ui.darkMode=colorScheme != .dark}label:{Image(systemName:colorScheme == .dark ? "sun.max.fill":"moon.fill")}.help(colorScheme == .dark ? "Use light appearance":"Use dark appearance").accessibilityLabel(colorScheme == .dark ? "Use light appearance":"Use dark appearance")}.buttonStyle(.plain).font(.system(size:16)).foregroundStyle(accent).padding(.horizontal,36).padding(.vertical,23).background(surface)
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
 var emptyState:some View {VStack(spacing:17){Image(systemName:"waveform").font(.system(size:58,weight:.ultraLight)).foregroundStyle(accent);Text(studio.current==nil ? "Your recordings will appear here":"Ready to record").font(.system(size:22,weight:.semibold));Text("Press R or the red button to record. Space plays it back, and the next recording adds a layer on top.").font(.system(size:13)).foregroundStyle(muted).multilineTextAlignment(.center)}.frame(maxWidth:.infinity,minHeight:320)}
 var trimEditor:some View {
 VStack(spacing:24){HStack{Text("Trim loop").font(.system(size:23,design:.serif));Spacer();Button("Cancel"){ui.trimming=false}}
 HStack(spacing:3){ForEach(0..<65,id:\.self){i in Capsule().fill(Double(i)/65*studio.length>=ui.trimStart && Double(i)/65*studio.length<=ui.trimEnd ? accent:ink.opacity(0.12)).frame(height:CGFloat(3+45*studio.wave[i]))}}.frame(height:52)
 trimControl("Start",value:$ui.trimStart,range:0...max(0,ui.trimEnd-0.02))
 trimControl("End",value:$ui.trimEnd,range:min(studio.length,ui.trimStart+0.02)...max(0.02,studio.length))
 HStack{Text(String(format:"%.3f s",ui.trimEnd-ui.trimStart)).foregroundStyle(muted);Spacer();Button(studio.trimPlaying ? "Stop preview":"Preview loop"){studio.previewTrim(start:ui.trimStart,end:ui.trimEnd)};Button("Save loop"){studio.saveTrim(start:ui.trimStart,end:ui.trimEnd);if studio.error.isEmpty{ui.trimming=false}}.buttonStyle(.borderedProminent).tint(accent)}
 }.padding(30).frame(width:540).background(paper).foregroundStyle(ink).preferredColorScheme(ui.scheme)
 }
 func trimControl(_ title:String,value:Binding<Double>,range:ClosedRange<Double>)->some View{VStack(spacing:8){HStack{Text(title);Spacer();Button{studio.stopTrimPreview();value.wrappedValue=max(range.lowerBound,value.wrappedValue-0.01)}label:{Image(systemName:"minus")};Text(String(format:"%.3f s",value.wrappedValue)).monospacedDigit().frame(width:80);Button{studio.stopTrimPreview();value.wrappedValue=min(range.upperBound,value.wrappedValue+0.01)}label:{Image(systemName:"plus")}};Slider(value:Binding(get:{value.wrappedValue},set:{studio.stopTrimPreview();value.wrappedValue=$0}),in:range).tint(accent)}.font(.system(size:13))}
 var layers:some View {
 ScrollView{VStack(spacing:8){ForEach(studio.current?.layers ?? []){layer in HStack(spacing:12){Image(systemName:layer.midi != nil ? "pianokeys":layer.source=="Voice" ? "mic":"waveform").foregroundStyle(accent.opacity(layer.muted ? 0.3:0.8));TextField("Layer",text:Binding(get:{studio.current?.layers.first{$0.id==layer.id}?.name ?? layer.name},set:{v in studio.edit{idea in if let i=idea.layers.firstIndex(where:{$0.id==layer.id}){idea.layers[i].name=v}}})).textFieldStyle(.plain).font(.system(size:13));Slider(value:Binding(get:{Double(studio.current?.layers.first{$0.id==layer.id}?.volume ?? 1)},set:{studio.updateLayer(layer.id,volume:Float($0))}),in:0...1).tint(muted).frame(width:80).accessibilityLabel("Volume for \(layer.name)");Text("\(Int((layer.volume*100).rounded()))%").font(.system(size:11,design:.monospaced)).foregroundStyle(muted).frame(width:36,alignment:.trailing).accessibilityLabel("\(Int((layer.volume*100).rounded())) percent volume");Button{studio.updateLayer(layer.id,mute:!layer.muted)}label:{Image(systemName:layer.muted ? "speaker.slash":"speaker.wave.2").foregroundStyle(layer.muted ? muted:ink)}.buttonStyle(.plain).help(layer.muted ? "Unmute":"Mute").accessibilityLabel(layer.muted ? "Unmute \(layer.name)":"Mute \(layer.name)");Button{studio.toggleSolo(layer.id)}label:{Text("S").font(.system(size:11,weight:.semibold)).foregroundStyle(studio.soloLayer==layer.id ? .white:muted).frame(width:23,height:23).background(studio.soloLayer==layer.id ? accent:Color.clear).clipShape(Circle())}.buttonStyle(.plain).help("Solo layer").accessibilityLabel("Solo \(layer.name)");Button{studio.removeLayer(layer.id)}label:{Image(systemName:"trash").foregroundStyle(muted)}.buttonStyle(.plain).help("Delete layer").accessibilityLabel("Delete \(layer.name)").disabled(studio.recording)}.padding(15).background(surface).clipShape(RoundedRectangle(cornerRadius:12))}}}.frame(maxHeight:200)
 }
 var tools:some View {
 VStack(alignment:.leading,spacing:24){HStack{Text("Recording options").font(.system(size:23,weight:.semibold));Spacer();Button("Done"){ui.tools=false}}
 if captureSourceIsPiano{PianoSettings(studio:studio,piano:studio.piano);Divider()}
 HStack{TextField("BPM",value:Binding(get:{studio.current?.bpm ?? 90},set:{v in if v.isFinite{studio.edit{$0.bpm=max(30,min(300,v))}}}),format:.number.precision(.fractionLength(0))).textFieldStyle(.roundedBorder).frame(width:60);Text("BPM").foregroundStyle(muted);Button("Tap tempo",action:studio.tapTempo);Spacer();Picker("Meter",selection:Binding(get:{studio.current?.meter ?? "4/4"},set:{v in studio.edit{$0.meter=v}})){ForEach(["2/4","3/4","4/4","5/4","6/8","7/8","9/8","12/8"],id:\.self){Text($0)}}.frame(width:130)}
 Picker("Record",selection:$studio.recordBars){Text("Free length").tag(0);Text("1 bar").tag(1);Text("2 bars").tag(2);Text("4 bars").tag(4)}.pickerStyle(.segmented)
 HStack{Toggle("Count-in",isOn:$studio.countIn);Spacer();Toggle("Metronome",isOn:$studio.metronome)}.toggleStyle(.checkbox)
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
  ("Recording","LoopStudio uses the microphone or audio input only while you record a Guitar or Voice layer, or while the microphone button checks the input level. macOS asks first; you can change this in System Settings → Privacy & Security → Microphone. There is no live monitoring and no background recording: closing the last Bounce window stops and saves a recording in progress. While a take records, a small note in the library's \"Takes in progress\" folder lets Bounce recover it if LoopStudio quits unexpectedly; it is removed when the take is saved."),
  ("MIDI","When MIDI is selected, LoopStudio listens to connected MIDI keyboards (all of them, or the one chosen in Options), the on-screen keys, and the A–K computer keys, and plays notes locally. A recorded take keeps its notes, velocity, sustain, pitch bend, and controller messages in the library and in a .mid file. MIDI recording does not use the microphone."),
  ("Stored on this Mac","Recordings (WAV), MIDI files, sketch titles, notes, tempo and layer settings (library.json), device, sound and reverb choices, and the appearance setting stay on this Mac. LoopStudio has no account, analytics, or advertising, makes no network connections, and sends nothing to the developer or anyone else. Your Mac's own backups, such as Time Machine, may include the library folder."),
  ("What deleting keeps","To allow undo and recovery, Delete recording moves the sketch's details to the \"Deleted sketches\" folder and keeps its audio; deleting a layer keeps its audio for Undo; trimming and Make loop keep the original take and a \"before-trim\" copy of the sketch details. Imported audio is copied into the library and your original file is not changed. To remove everything permanently, quit LoopStudio and delete the library folder."),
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
@main struct BounceApp:App {@NSApplicationDelegateAdaptor(Lifecycle.self) var lifecycle;@StateObject var studio=Studio();var body:some Scene{WindowGroup("LoopStudio"){Content(studio:studio).onAppear{lifecycle.studio=studio;lifecycle.installShortcuts()}}.commands{CommandGroup(replacing:.newItem){Button("New Sketch",action:studio.newIdea).keyboardShortcut("n");Button("Record an idea",action:studio.record).keyboardShortcut("r",modifiers:[.command,.shift]);Button("Import audio",action:studio.importAudio).keyboardShortcut("o")};CommandGroup(replacing:.help){Button("LoopStudio Privacy & Help"){studio.showingPrivacy=true}}}}
}
