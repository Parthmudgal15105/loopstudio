@main struct LibraryChecks {
 @MainActor static func main()throws {
 let root=URL(fileURLWithPath:ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!,isDirectory:true)
 let library=root.appendingPathComponent("library.json")
 func files(_ prefix:String)throws->[URL]{try FileManager.default.contentsOfDirectory(atPath:root.path).filter{$0.hasPrefix(prefix)}.map{root.appendingPathComponent($0)}}
 // Ordinary first launch and saving still create and reload library.json.
 let fresh=Studio();check(fresh.error.isEmpty && fresh.ideas.isEmpty,"first launch");fresh.newIdea();fresh.edit{$0.title="Kept"}
 let sessionFiles=try files("library-session-");check(Studio().ideas.map(\.title)==["Kept"] && sessionFiles.isEmpty,"ordinary save reloads library.json")
 // Unreadable libraries: valid JSON with the wrong shape, truncated JSON, and an empty file.
 for original in [Data(#"{"ideas":[{"title":"Older format"}]}"#.utf8),Data(#"[{"id":"B5A0E0D4-3C1F-4E8A-9A40-1D2E3F4A5B6C","title":"Half"#.utf8),Data()]{
  try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).forEach{try FileManager.default.removeItem(at:$0)}
  try original.write(to:library)
  let removed=Data("not removed-layers json".utf8);try removed.write(to:root.appendingPathComponent("removed-layers.json"))
  // Normal editing, saving, and the quit path (save on terminate) must leave the original bytes alone.
  let s=Studio();s.newIdea();s.edit{$0.title="Made after the failure"};s.save()
  let quit=Studio();quit.save()
  let after=try Data(contentsOf:library)
  check(after==original,"library.json bytes preserved (\(original.count) bytes before, \(after.count) after)")
  check(s.ideas.count==1 && s.error.contains("could not read your library"),"unreadable library is reported")
  let copies=try files("library-unreadable-").map{try Data(contentsOf:$0)}
  check(copies.count==2 && copies.allSatisfy{$0==original},"recovery copies match original")
  let sessions=try files("library-session-").map{try JSONDecoder().decode([Idea].self,from:Data(contentsOf:$0)).map(\.title)}
  check(sessions.contains(["Made after the failure"]),"new work kept in a separate session file")
  let removedCopies=try files("removed-layers-unreadable-").map{try Data(contentsOf:$0)}
  check(!removedCopies.isEmpty && removedCopies.allSatisfy{$0==removed},"unreadable removed-layers.json copied before replacement")
 }
 print("PASS: first launch and ordinary saving; unreadable library.json (wrong shape, truncated, empty) is reported, preserved byte-for-byte through save and quit, copied for recovery, and new work is saved separately.")
 }
 static func check(_ condition:Bool,_ message:String){if !condition{print("FAIL: \(message)");exit(1)}}
}
