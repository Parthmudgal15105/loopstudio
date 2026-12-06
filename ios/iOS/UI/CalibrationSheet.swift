import SwiftUI

struct CalibrationSheet: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let recordSketchID: UUID?
    private var click: Int { min(20, max(1, Int(library.calibrationProgress * 20) + 1)) }
    var body: some View {
        NavigationStack {
            ScrollView { VStack(spacing: 20) {
                Image(systemName: "waveform").font(.title).foregroundStyle(.white)
                    .frame(width: 60, height: 60).background(.red, in: Circle())
                Text("Sync your recording").font(.title2.bold())
                Text("We’ll play 20 clicks through your iPhone speaker. Tap in time with the clicks to calibrate and keep your layers in sync.")
                    .multilineTextAlignment(.center).foregroundStyle(StudioTheme.secondary(scheme)).fixedSize(horizontal: false, vertical: true)
                if library.calibrating {
                    HStack(spacing: 4) { ForEach(0..<20, id: \.self) { index in Capsule().fill(index < click ? Color.red : Color.gray.opacity(0.25)).frame(height: 10) } }
                    Text("Click \(click) of 20").font(.subheadline.monospacedDigit())
                    Circle().fill(.red).frame(width: 38, height: 38).padding(28)
                        .background(Color.red.opacity(0.15), in: Circle())
                        .overlay { Circle().stroke(.red.opacity(0.12), lineWidth: 12) }
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                } else if let result = library.calibrationResult {
                    Label("In sync on \(library.outputRouteName) · \(result.formatted(.number.precision(.fractionLength(1)))) ms", systemImage: "checkmark.circle.fill")
                    if let id = recordSketchID { Button("Record Now") { dismiss(); library.record(id, source: UserDefaults.standard.string(forKey: "recordingSource") ?? "Voice") }.buttonStyle(.borderedProminent).tint(StudioTheme.red).foregroundStyle(.white).accessibilityIdentifier("calibration.recordNow") }
                    Button("Done") { dismiss() }.accessibilityIdentifier("calibration.done")
                } else if let failure = library.calibrationFailure {
                    Text(failure).foregroundStyle(StudioTheme.accent(scheme))
                    Button("Try Again") { library.calibrate() }.buttonStyle(.borderedProminent).tint(StudioTheme.red).foregroundStyle(.white)
                } else { Button("Start Calibration") { library.calibrate() }.buttonStyle(.borderedProminent).tint(StudioTheme.red).foregroundStyle(.white).accessibilityIdentifier("calibration.start") }
                Label(library.outputRouteName, systemImage: "speaker.wave.2.fill")
                    .font(.subheadline).frame(maxWidth: .infinity).padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                if !library.calibrating { Button("Close") { dismiss() }.buttonStyle(.bordered).frame(maxWidth: .infinity).accessibilityIdentifier("calibration.close") }
            }.padding(24) }
                .navigationTitle("Calibrate Timing").navigationBarTitleDisplayMode(.inline)
                .interactiveDismissDisabled(library.calibrating)
        }
    }
}
