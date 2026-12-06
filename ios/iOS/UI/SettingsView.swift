import SwiftUI
import AVFoundation

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var calibration = false
    @State private var forget = false
    @State private var credits = false
    @AppStorage("appearance") private var appearance = "dark"
    private var permission: AVAudioApplication.recordPermission { AVAudioApplication.shared.recordPermission }
    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                    Text("System").tag("system")
                }.foregroundStyle(StudioTheme.secondary(scheme)).accessibilityIdentifier("settings.appearance")
            }
            Section("Audio") {
                LabeledContent("Output", value: library.outputRouteName).accessibilityIdentifier("settings.output")
                LabeledContent("Input", value: library.inputRouteName).accessibilityIdentifier("settings.input")
                LabeledContent("Calibration", value: library.calibrationStatus).accessibilityIdentifier("settings.calibration")
                Button("Recalibrate") { calibration = true }.accessibilityIdentifier("settings.recalibrate")
                Button("Forget all calibrations", role: .destructive) { forget = true }.foregroundStyle(StudioTheme.accent(scheme)).accessibilityIdentifier("settings.forgetCalibrations")
            }
            Section("Microphone") {
                LabeledContent("Permission", value: permission == .granted ? "Allowed" : permission == .denied ? "Denied" : "Not requested").accessibilityIdentifier("settings.permission")
                if permission == .denied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            Section("About") {
                Button("Sound credits") { credits = true }.accessibilityIdentifier("settings.soundCredits")
                LabeledContent("Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"))").accessibilityIdentifier("settings.version")
                Link("Privacy Policy", destination: URL(string: "https://github.com/Parthmudgal15105/loopstudio#privacy")!).accessibilityIdentifier("settings.privacy")
                Link("Support", destination: URL(string: "https://github.com/Parthmudgal15105/loopstudio/issues")!).accessibilityIdentifier("settings.support")
            }
        }
        .labeledContentStyle(StudioLabeledContentStyle())
        .tint(StudioTheme.accent(scheme))
        .navigationTitle("Settings & Help")
        .toolbar { Button("Done") { dismiss() }.accessibilityIdentifier("settings.done") }
        .sheet(isPresented: $credits) { NavigationStack { ScrollView { VStack(alignment: .leading, spacing: 12) { Text("Upright Piano KW · FreePats · CC0"); Text("MuseScore General · MIT"); Text((Bundle.main.url(forResource: "MuseScore_General_License", withExtension: "md", subdirectory: "Sounds").flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "License text unavailable").font(.caption) }.padding() }.navigationTitle("Sound credits").toolbar { Button("Done") { credits = false } } } }
        .sheet(isPresented: $calibration) { CalibrationSheet(recordSketchID: nil) }
        .confirmationDialog("Forget all saved calibrations?", isPresented: $forget, titleVisibility: .visible) {
            Button("Forget all calibrations", role: .destructive) { library.forgetCalibrations() }
        }
    }
}
#Preview { NavigationStack { SettingsView() }.environmentObject(LibraryModel()) }
