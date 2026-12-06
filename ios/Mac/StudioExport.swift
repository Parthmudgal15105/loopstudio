import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreAudio
import AudioUnit

extension Studio {
 func savePreferences(){guard preferencesReady else{return};if captureSource != "Piano MIDI"{audioRoutes[captureSource]=AudioInputRoute(input:inputUID,channel:inputChannel)};do{try JSONEncoder().encode(RecordingSettings(input:inputUID,output:outputUID,bars:recordBars,metronome:metronome,countIn:countIn,channel:inputChannel,source:captureSource,midiInput:piano.selectedInput,pianoProgram:piano.program,reverb:piano.reverbAmount,sound:piano.soundID,audioRoutes:audioRoutes)).write(to:root.appendingPathComponent("recording-settings.json"),options:.atomic)}catch{self.error="Could not save recording options: \(error.localizedDescription)"}}
 func writeStem(layer:Layer,to url:URL,seconds:Double,repeatAudio:Bool)throws{try StemWriter.writeStem(layer:layer,root:root,to:url,seconds:seconds,repeatAudio:repeatAudio)}
 static func safeName(_ text:String,fallback:String)->String{StemWriter.safeName(text,fallback:fallback)}
 func stemName(_ index:Int,_ layer:Layer)->String{StemWriter.stemName(index,layer)}
 static func describe(_ format:AVAudioFormat)->String{StemWriter.describe(format)}
 func exportTo(_ folder:URL)throws{guard let c=current else{return};try StemWriter.exportTo(folder,idea:c,root:root,seconds:length,looping:looping,credits:{SoundLibrary.locate("README.md")})}
 func export(){guard let c=current,!c.layers.isEmpty else{return};let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.prompt="Export layers";guard panel.runModal() == .OK,let destination=panel.url else{return};let base=Studio.safeName(c.title,fallback:"LoopStudio sketch")+" (LoopStudio "+Date().formatted(.iso8601.year().month().day())+")";var folder=destination.appendingPathComponent(base);var copy=2;while FileManager.default.fileExists(atPath:folder.path){folder=destination.appendingPathComponent(base+" \(copy)");copy+=1};do{try exportTo(folder);NSWorkspace.shared.open(folder)}catch{self.error="Export failed: \(error.localizedDescription)"}}
 func openMicrophoneSettings(){if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"){NSWorkspace.shared.open(url)}}
 func importAudio(){guard !recording else{return};let panel=NSOpenPanel();panel.allowedContentTypes=[.audio];panel.allowsMultipleSelection=true;guard panel.runModal() == .OK else{return};for url in panel.urls{do{_ = try AVAudioPlayer(contentsOf:url);let filename=UUID().uuidString+"."+url.pathExtension;try FileManager.default.copyItem(at:url,to:root.appendingPathComponent(filename));if current == nil{newIdea()};edit{$0.layers.append(Layer(name:url.deletingPathExtension().lastPathComponent,file:filename));if $0.file.isEmpty{$0.file=filename}}}catch{self.error="Could not import \(url.lastPathComponent): \(error.localizedDescription)"}};save();if let id=selected{select(id)}}
 func reveal(){NSWorkspace.shared.open(root)}
}
