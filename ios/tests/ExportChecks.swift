import Foundation

@main struct ExportChecks {
 static func main()throws {
  let root=URL(fileURLWithPath:ProcessInfo.processInfo.environment["BOUNCE_DATA_DIR"]!,isDirectory:true)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  let idea=try ExportScenario.prepare(root:root)
  let golden=URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("fixtures/export-golden")
  for looping in [false,true] {
   let name=looping ? "loop-on":"loop-off"
   let actual=root.appendingPathComponent(name)
   try StemWriter.exportTo(actual,idea:idea,root:root,seconds:0.5,looping:looping,credits:{nil})
   let expected=golden.appendingPathComponent(name)
   let files=try FileManager.default.contentsOfDirectory(atPath:expected.path).sorted()
   let actualFiles=try FileManager.default.contentsOfDirectory(atPath:actual.path).sorted()
   precondition(files == actualFiles,"Export file list changed")
   for file in files {let output=try Data(contentsOf:actual.appendingPathComponent(file));let reference=try Data(contentsOf:expected.appendingPathComponent(file));precondition(output == reference,"Export changed: \(name)/\(file)")}
  }
  var looped=idea;looped.layers[2].looping=true
  let flagged=root.appendingPathComponent("layer-loop")
  try StemWriter.exportTo(flagged,idea:looped,root:root,seconds:0.5,looping:false,credits:{nil})
  for (index,layer) in idea.layers.enumerated(){
   let name=StemWriter.stemName(index,layer)
   for ext in layer.midi == nil ? ["wav"]:["wav","mid"]{
    let output=try Data(contentsOf:flagged.appendingPathComponent(name+"."+ext))
    let expected=try Data(contentsOf:root.appendingPathComponent(index==2 ? "loop-on":"loop-off").appendingPathComponent(name+"."+ext))
    precondition(output==expected,"Per-layer loop export must repeat only the flagged stem")
   }
  }
  print("PASS: shared stem writer matches loop-on and loop-off golden WAV, MIDI and Read me bytes.")
 }
}
