import Foundation

enum MusicMath {
 static func beatSeconds(bpm:Double)->Double{60/max(30,min(300,bpm))}
 static func meterParts(meter:String)->[Int]{meter.split(separator:"/").map{Int($0) ?? 4}}
 static func barSeconds(beatSeconds:Double,meterParts:[Int])->Double{beatSeconds*Double(meterParts[0])*4/Double(meterParts[1])}
 static func tapMedian(taps:[Double])->Double{let intervals=zip(taps.dropFirst(),taps).map{$0-$1}.sorted();return intervals[intervals.count/2]}
 static func countInBeats(countIn:Bool,remaining:Double,beatSeconds:Double,meterParts:[Int])->Int{guard countIn,remaining>0 else{return 0};return min(meterParts[0],Int(ceil(remaining/(beatSeconds*4/Double(meterParts[1])))))}
}

/// Tempo settings for one take: count-in plays 1, 2 or 4 bars before the take starts (as on the Mac); metronome keeps clicking through it.
struct ClickPlan: Equatable {
    var bpm: Double
    var meter: String
    var countInBars: Int
    var metronome: Bool
    var active: Bool { countInBars > 0 || metronome }
    var parts: [Int] {
        let parts = MusicMath.meterParts(meter: meter)
        return parts.count == 2 && parts[0] > 0 && parts[1] > 0 ? parts : [4, 4]
    }
    var beatSeconds: Double { MusicMath.beatSeconds(bpm: bpm) * 4 / Double(parts[1]) }
    var barSeconds: Double { MusicMath.barSeconds(beatSeconds: MusicMath.beatSeconds(bpm: bpm), meterParts: parts) }
    /// Seconds of count-in before the take's first sample.
    var leadSeconds: Double { Double(countInBars) * barSeconds }
    /// The beat number to show while counting in (1…beats per bar, repeating each bar), as the Mac app shows it; 0 once the take starts.
    func countInBeats(remaining: Double) -> Int {
        guard countInBars > 0, remaining > 0 else { return 0 }
        let beats = min(parts[0] * countInBars, Int(ceil(remaining / beatSeconds)))
        return beats <= 0 ? 0 : (beats - 1) % parts[0] + 1
    }
}
