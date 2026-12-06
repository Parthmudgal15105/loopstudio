import Foundation
import AVFoundation

// File generation has no dependency on Studio or presentation state.
enum StemWriter {
 static func writeStem(layer:Layer,root:URL,to url:URL,seconds:Double,repeatAudio:Bool)throws{let source=try AVAudioFile(forReading:root.appendingPathComponent(layer.file));guard source.length>0 else{return};let output=try AVAudioFile(forWriting:url,settings:source.processingFormat.settings);var remaining=AVAudioFramePosition(ceil(seconds*source.processingFormat.sampleRate));while remaining>0{if source.framePosition>=source.length && repeatAudio{source.framePosition=0};let available=source.length-source.framePosition;let n=AVAudioFrameCount(min(65536,remaining,available>0 ? available:remaining));guard let buffer=AVAudioPCMBuffer(pcmFormat:source.processingFormat,frameCapacity:n)else{return};if available>0{try source.read(into:buffer,frameCount:n)}else{buffer.frameLength=n;if let channels=buffer.floatChannelData{for c in 0..<Int(buffer.format.channelCount){channels[c].initialize(repeating:0,count:Int(n))}}};try output.write(from:buffer);remaining-=AVAudioFramePosition(buffer.frameLength);if buffer.frameLength==0{break}}}
 // Exported names carry the layer and sketch titles so DAW tracks arrive labelled; the number keeps stems unique and in order.
 static func safeName(_ text:String,fallback:String)->String{let cleaned=text.components(separatedBy:CharacterSet(charactersIn:"/:\\").union(.controlCharacters)).joined(separator:"-").trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:".-")));return cleaned.isEmpty ? fallback:String(cleaned.prefix(60))}
 static func stemName(_ index:Int,_ layer:Layer)->String{String(format:"%02d ",index+1)+safeName(layer.name,fallback:"Layer")}
 static func describe(_ format:AVAudioFormat)->String{"\(String(format:"%g",format.sampleRate/1000)) kHz, \(format.channelCount==1 ? "mono":format.channelCount==2 ? "stereo":"\(format.channelCount) channels")"}
 static func exportTo(_ folder:URL,idea c:Idea,root:URL,seconds length:Double,looping:Bool,credits:()->URL?)throws{
  try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
  var files:[String]=[];var rates:Set<Double>=[]
  for (i,layer) in c.layers.enumerated(){
   let name=stemName(i,layer);let stem=folder.appendingPathComponent(name+".wav")
   try writeStem(layer:layer,root:root,to:stem,seconds:length,repeatAudio:looping || layer.looping)
   if let midi=layer.midi{try midi.window(start:0,end:length,repeating:looping || layer.looping).write(to:folder.appendingPathComponent(name+".mid"))}
   let format=(try? AVAudioFile(forReading:stem))?.fileFormat;if let format{rates.insert(format.sampleRate)}
   files.append("\(i+1). \(layer.name): \(name).wav\(format.map{" (\(describe($0)))"} ?? "")\(layer.midi != nil ? " and \(name).mid":"")")
  }
  if c.layers.contains(where:{$0.midi?.soundID != nil}),let credits=credits(){
   try FileManager.default.copyItem(at:credits,to:folder.appendingPathComponent("Sound Credits.md"))
  }
  let readme="""
  Drag the WAV files into Logic or another DAW at the same starting position. Each file begins at zero and has the same duration. WAV files are 32-bit float.
  MIDI layers also include a .mid file with tempo, meter, velocity, sustain, and note timing. Import it onto a software instrument track and choose any instrument. The matching WAV contains the LoopStudio sound and reverb; use one version of that layer in your mix to avoid doubling it.
  Loop playback at export: \(looping ? "on (short layers repeated)":"off (short layers padded with silence)"). Volume and mute controls are for sketch playback; exported files retain their original levels.

  \(rates.count>1 ? "These layers use different sample rates. Make sure your DAW converts them to the project sample rate on import, or they will play at the wrong speed.\n":"")
  """+(c.layers.contains(where:{$0.looping}) ? "Layers with Loop Layer enabled repeat to the export length.\n":"")+files.joined(separator:"\n")+"\n"
  try readme.write(to:folder.appendingPathComponent("Read me.txt"),atomically:true,encoding:.utf8)
 }
}
