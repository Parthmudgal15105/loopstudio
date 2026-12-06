import Foundation

struct Note: Codable, Identifiable { var id=UUID(); var seconds:Double; var text:String }
struct RemovedLayer: Codable { var projectID:UUID; var index:Int; var layer:Layer }
struct Layer: Codable, Identifiable { var id=UUID(); var name:String; var file:String; var muted=false; var volume:Float=1; var source:String?=nil; var midi:MIDITake?=nil; var looping=false }
extension Layer {
 enum CodingKeys:String,CodingKey{case id,name,file,muted,volume,source,midi,looping}
 init(from decoder:Decoder)throws{let c=try decoder.container(keyedBy:CodingKeys.self);id=try c.decode(UUID.self,forKey:.id);name=try c.decode(String.self,forKey:.name);file=try c.decode(String.self,forKey:.file);muted=try c.decodeIfPresent(Bool.self,forKey:.muted) ?? false;volume=try c.decodeIfPresent(Float.self,forKey:.volume) ?? 1;source=try c.decodeIfPresent(String.self,forKey:.source);midi=try c.decodeIfPresent(MIDITake.self,forKey:.midi);looping=try c.decodeIfPresent(Bool.self,forKey:.looping) ?? false}
 func encode(to encoder:Encoder)throws{var c=encoder.container(keyedBy:CodingKeys.self);try c.encode(id,forKey:.id);try c.encode(name,forKey:.name);try c.encode(file,forKey:.file);try c.encode(muted,forKey:.muted);try c.encode(volume,forKey:.volume);try c.encodeIfPresent(source,forKey:.source);try c.encodeIfPresent(midi,forKey:.midi);if looping{try c.encode(true,forKey:.looping)}}
}
struct Idea: Codable, Identifiable {
 var id=UUID(); var title:String; var file:String; var kind="Idea"; var stage="Sketch"; var created=Date(); var notes:[Note]=[]; var fixes:[String]=[]; var layers:[Layer]=[]; var bpm:Double=90; var meter="4/4"; var bars=2
}
extension Idea {
 enum CodingKeys:String,CodingKey{case id,title,file,kind,stage,created,notes,fixes,layers,bpm,meter,bars}
 init(from decoder:Decoder)throws{let c=try decoder.container(keyedBy:CodingKeys.self);id=try c.decode(UUID.self,forKey:.id);title=try c.decode(String.self,forKey:.title);file=try c.decode(String.self,forKey:.file);kind=try c.decodeIfPresent(String.self,forKey:.kind) ?? "Idea";stage=try c.decodeIfPresent(String.self,forKey:.stage) ?? "Sketch";created=try c.decodeIfPresent(Date.self,forKey:.created) ?? Date();notes=try c.decodeIfPresent([Note].self,forKey:.notes) ?? [];fixes=try c.decodeIfPresent([String].self,forKey:.fixes) ?? [];layers=try c.decodeIfPresent([Layer].self,forKey:.layers) ?? [];bpm=try c.decodeIfPresent(Double.self,forKey:.bpm) ?? 90;meter=try c.decodeIfPresent(String.self,forKey:.meter) ?? "4/4";bars=try c.decodeIfPresent(Int.self,forKey:.bars) ?? 2}
}
