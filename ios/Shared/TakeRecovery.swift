import Foundation
import AVFoundation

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
