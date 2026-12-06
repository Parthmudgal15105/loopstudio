@main struct CoreChecks {
 @MainActor static func main()throws {
 let s=Studio();let permissions=try FileManager.default.attributesOfItem(atPath:s.root.path)[.posixPermissions] as? NSNumber;assert(permissions?.intValue==0o700);s.newIdea();let id=s.selected!;let title=s.current!.title
 let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
 let url=s.root.appendingPathComponent("fixture.wav")
 do{let f=try AVAudioFile(forWriting:url,settings:format.settings);let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:96000)!;b.frameLength=96000;for i in 0..<96000{b.floatChannelData![0][i]=Float(sin(Double(i)*0.04))*0.1};try f.write(from:b)}
 let layer=Layer(name:"Guitar",file:url.lastPathComponent);s.edit{$0.layers=[layer];$0.file=layer.file};s.select(id)
 s.recordBars=4;assert(s.takeDuration==2);s.recordBars=0;assert(s.takeDuration==2)
 s.saveTrim(start:0.125,end:1.375);s.stopPlayers();assert(s.selected==id && s.ideas.count==1 && s.current!.title==title);assert(abs(s.length-1.25)<0.00001);assert(FileManager.default.fileExists(atPath:url.path));assert(s.current!.layers[0].name=="Guitar")
 s.makeLoop(start:0.1,end:1.1);s.stopPlayers();assert(s.selected==id && s.ideas.count==1 && s.current!.title==title);assert(abs(s.length-1)<0.00001)
 let removed=s.current!.layers[0];s.removeLayer(removed.id);assert(s.current!.layers.isEmpty && s.selected==id && s.ideas.count==1)
 // Simulate the saved result of a new take after deleting the only layer.
 s.recordingURL=url;s.recordStarted=Date().addingTimeInterval(-3);s.recording=true;s.stopRecording();assert(s.selected==id && s.ideas.count==1 && s.current!.layers.count==1);assert(s.current!.layers[0].name=="Guitar")
 s.undoRemoveLayer();assert(s.current!.layers.count==2);let second=s.current!.layers[1];s.toggleSolo(second.id);assert(s.players[s.current!.layers[0].id]!.volume==0);s.toggleSolo(second.id);s.updateLayer(second.id,volume:0.3);assert(abs(s.players[second.id]!.volume-0.3)<0.001)
 let folder=s.root.appendingPathComponent("export");try s.exportTo(folder);assert(tryLength(folder.appendingPathComponent("01 Guitar.wav"))==96000);let readme=try String(contentsOf:folder.appendingPathComponent("Read me.txt"),encoding:.utf8);assert(readme.contains("1. Guitar: 01 Guitar.wav (48 kHz, mono)") && !readme.contains("different sample rates"),readme)
 assert(Studio.safeName(" ../Verse: A/B\n",fallback:"x")=="Verse- A-B" && Studio.safeName(" . ",fallback:"Layer")=="Layer" && Studio.safeName(String(repeating:"a",count:90),fallback:"x").count==60)
 let fit=s.root.appendingPathComponent("fit.wav");try FileManager.default.copyItem(at:url,to:fit);try s.fitTake(fit,to:3);assert(tryLength(fit)==144000);try s.fitTake(fit,to:1);assert(tryLength(fit)==48000)
 assert(TransportShortcut.action("r",blocked:false,isTyping:true,isRepeat:false)==nil);assert(TransportShortcut.action(" ",blocked:false,isTyping:false,isRepeat:false)=="play")
 let reloaded=Studio();assert(reloaded.ideas.count==1 && reloaded.ideas[0].id==id);assert(s.error.isEmpty)
 // New Sketch opens a blank page without adding an empty sketch to the list, and never while recording.
 do{let kept=s.selected!,count=s.ideas.count;s.recording=true;s.startNewIdea();assert(s.selected==kept);s.recording=false;s.startNewIdea();assert(s.selected==nil && s.current==nil && s.ideas.count==count && s.players.isEmpty && s.length==0);s.select(kept);assert(s.selected==kept)}
 let original=s.selected!;s.newIdea();let other=s.selected!;s.deleteSketch(original);assert(s.selected==other && s.ideas.count==1);s.recording=true;s.deleteSketch(other);assert(s.ideas.count==1);s.recording=false;s.deleteSketch(other);assert(s.ideas.isEmpty && s.selected==nil && s.players.isEmpty && s.length==0);assert(Studio().ideas.isEmpty);assert(FileManager.default.fileExists(atPath:s.root.appendingPathComponent("Deleted sketches/"+other.uuidString+".json").path));assert(FileManager.default.fileExists(atPath:url.path))
 // Closing the final window must not leave an invisible recording running; it is stopped and saved.
 s.newIdea();s.recordingURL=url;s.recordStarted=Date().addingTimeInterval(-3);s.recording=true;s.windowClosed(last:false);assert(s.recording);s.windowClosed(last:true);assert(!s.recording && s.recordingURL==nil && s.current!.layers.count==1 && Studio().ideas[0].layers.count==1)
 // Real window closes, classified as they are delivered: like SwiftUI's, these windows stop reporting canBecomeMain once closed,
 // which made the old deferred check decide that no close was ever the last one.
 _ = NSApplication.shared;var closes:[Bool]=[];let observer=WindowClose.observe{closes.append($0);s.windowClosed(last:$0)};defer{NotificationCenter.default.removeObserver(observer)}
 let front=ClosingWindow(),back=ClosingWindow(),panel=NSPanel(contentRect:NSRect(x:0,y:0,width:200,height:100),styleMask:[.titled,.closable],backing:.buffered,defer:false);panel.isReleasedWhenClosed=false
 [front,back].forEach{$0.orderFront(nil)};panel.orderFront(nil)
 s.newIdea();s.recordingURL=url;s.recordStarted=Date().addingTimeInterval(-3);s.recording=true
 panel.close();front.performClose(nil);assert(closes==[false,false] && s.recording,"\(closes)")
 back.performClose(nil);assert(closes==[false,false,true] && !s.recording && s.current!.layers.count==1,"\(closes)")
 assert(!WindowClose.isLast(back,among:[back]),"a closed window no longer looks like a main window, so classification must happen during the close")
 // The take journal is removed once a take is saved, and with it nothing is left to recover.
 s.newIdea();let journal=s.journalURL(url.lastPathComponent);try Data("{}".utf8).write(to:journal);s.recordingURL=url;s.recordStarted=Date().addingTimeInterval(-3);s.recording=true;s.stopRecording();assert(!FileManager.default.fileExists(atPath:journal.path) && s.current!.layers.count==1)
 // During the count-in nothing has been recorded: closing the last window discards the empty take and its journal.
 s.newIdea();let early=s.root.appendingPathComponent("count-in-take.wav");try FileManager.default.copyItem(at:url,to:early);try Data("{}".utf8).write(to:s.journalURL(early.lastPathComponent));s.recordingURL=early;s.recordStarted=Date().addingTimeInterval(2);s.recording=true;s.windowClosed(last:true);assert(!s.recording && s.current!.layers.isEmpty && !FileManager.default.fileExists(atPath:early.path) && !FileManager.default.fileExists(atPath:s.journalURL(early.lastPathComponent).path))
 // Count-in shows beats, not seconds, and only when count-in is on.
 s.edit{$0.bpm=120;$0.meter="4/4"};s.countIn=true;assert(s.countInBeats(remaining:2.15)==4 && s.countInBeats(remaining:0.4)==1 && s.countInBeats(remaining:0)==0);s.edit{$0.meter="6/8"};assert(s.countInBeats(remaining:1.4)==6 && s.countInBeats(remaining:0.2)==1);s.edit{$0.meter="4/4"};s.countInBars=2;assert(s.countInBeats(remaining:3.9)==4 && s.countInBeats(remaining:2.1)==1 && s.countInBeats(remaining:1.9)==4 && s.countInBeats(remaining:9)==4);s.countIn=true;assert(s.countInBars==2);s.countIn=false;assert(s.countInBeats(remaining:1)==0)
 print("PASS: named stems and Read me formats; safe export names; count-in beats; final window close stops and saves an active recording; real window closes (including windows that stop reporting canBecomeMain once closed, panels, and non-final windows) are classified as delivered; take journal removed on save and on count-in discard; sketch deletion, selection fallback, empty state, recording guard, persistence;  trim/make-loop preserve sketch identity and title; delete then record reuses sketch; original audio preserved; loop duration; undo; solo/volume; export; padding/trimming; shortcuts; persistence.")
 }
 static func tryLength(_ url:URL)->Int64{(try! AVAudioFile(forReading:url)).length}
}
// Behaves like SwiftUI's window: canBecomeMain is true until the window has closed.
final class ClosingWindow:NSWindow {
 var closed=false
 convenience init(){self.init(contentRect:NSRect(x:0,y:0,width:300,height:200),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);isReleasedWhenClosed=false}
 override var canBecomeMain:Bool{!closed && super.canBecomeMain}
 override func close(){super.close();closed=true}
}
