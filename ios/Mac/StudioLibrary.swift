import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreAudio
import AudioUnit

extension Studio {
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
 func newIdea(){guard !recording else{return};stopPlayers();let idea=Idea(title:"Untitled sketch",file:"");ideas.insert(idea,at:0);save();select(idea.id)}
 func deleteSketch(_ id:UUID){guard !recording,let index=ideas.firstIndex(where:{$0.id==id})else{return};let idea=ideas[index];do{let folder=root.appendingPathComponent("Deleted sketches",isDirectory:true);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);try JSONEncoder().encode(idea).write(to:folder.appendingPathComponent(id.uuidString+".json"),options:.atomic)}catch{self.error="Could not delete sketch: \(error.localizedDescription)";return};let wasSelected=selected==id;if wasSelected{stopTrimPreview();stopPlayers()};ideas.remove(at:index);removedLayers.removeAll{$0.projectID==id};save();if wasSelected{if let next=ideas.first{select(next.id)}else{selected=nil;players=[:];player=nil;position=0;length=0;soloLayer=nil;wave=Array(repeating:0.025,count:65)}}}
 func removeLayer(_ id:UUID){guard !recording,let project=current,let index=project.layers.firstIndex(where:{$0.id==id})else{return};removedLayers.append(RemovedLayer(projectID:project.id,index:index,layer:project.layers[index]));edit{$0.layers.remove(at:index);$0.file=$0.layers.first?.file ?? ""};select(project.id)}
 func undoRemoveLayer(){guard !recording,let removed=removedLayers.last,let index=ideas.firstIndex(where:{$0.id==removed.projectID})else{return};removedLayers.removeLast();ideas[index].layers.insert(removed.layer,at:min(removed.index,ideas[index].layers.count));ideas[index].file=ideas[index].layers.first?.file ?? "";save();select(removed.projectID)}
 func updateLayer(_ id:UUID,volume:Float?=nil,mute:Bool?=nil){edit{idea in if let i=idea.layers.firstIndex(where:{$0.id==id}){if let v=volume{idea.layers[i].volume=v};if let m=mute{idea.layers[i].muted=m};}};applyVolumes()}
}
