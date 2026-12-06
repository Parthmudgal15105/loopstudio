import Foundation
import AVFoundation

enum ExportScenario {
 static func prepare(root:URL)throws -> Idea {
  func audio(_ name:String,_ rate:Double,_ frames:Int)throws {
   let format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)!
   let file=try AVAudioFile(forWriting:root.appendingPathComponent(name),settings:format.settings)
   let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!
   buffer.frameLength=AVAudioFrameCount(frames)
   for i in 0..<frames{buffer.floatChannelData![0][i]=Float((i%101)-50)/500}
   try file.write(from:buffer)
  }
  try audio("long.wav",48000,24000)
  try audio("short.wav",44100,11025)
  // This 0.2 second source represents audio saved after a trim.
  try audio("trimmed.wav",32000,6400)
  let midi=MIDITake(events:[MIDIMessage(seconds:0.05,status:0x90,data1:60,data2:95),MIDIMessage(seconds:0.20,status:0x80,data1:60,data2:0)],duration:0.25,bpm:120,meter:"4/4",program:0)
  var idea=Idea(title:"Export: Golden/Sketch",file:"long.wav")
  idea.layers=[Layer(name:"Long/Audio",file:"long.wav"),Layer(name:"Short Audio",file:"short.wav",muted:true),Layer(name:"MIDI",file:"short.wav",midi:midi),Layer(name:"Trimmed",file:"trimmed.wav")]
  return idea
 }
}
