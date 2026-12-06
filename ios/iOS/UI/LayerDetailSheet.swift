import SwiftUI

struct LayerDetailSheet: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let sketchID: UUID
    let layerID: UUID
    @State private var name = ""
    @State private var level = 1.0
    @State private var confirmRemove = false
    private var sketch: Idea? { library.sketches.first { $0.id == sketchID } }
    private var layer: Layer? { sketch?.layers.first { $0.id == layerID } }
    private var laneColor: Color { LanePalette.color(sketch?.layers.firstIndex(where: { $0.id == layerID }) ?? 0, scheme: scheme) }
    private var muted: Bool { layer?.muted == true }
    private var solo: Bool { library.soloLayer == layerID }
    private var surface: Color { StudioTheme.surface(scheme, highContrast: contrast == .increased, reduceTransparency: reduceTransparency) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: layer?.midi != nil ? "pianokeys" : layer?.source == "Guitar" ? "guitars" : "mic.fill")
                            .font(.title2).foregroundStyle(scheme == .dark ? Color.black : Color.white).frame(width: 54, height: 54)
                            .background(laneColor, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 7) {
                            TextField("Layer name", text: $name).font(.title2.bold()).submitLabel(.done)
                                .onSubmit(saveName).accessibilityLabel("Layer name").accessibilityIdentifier("layer.name")
                            Text("\(layer?.source ?? "Audio") · \(recordedDate) · \(timeText(layer.map(library.layerDuration) ?? 0))")
                                .font(.subheadline).foregroundStyle(StudioTheme.secondary(scheme))
                        }
                    }
                    if let midi = layer?.midi { LabeledContent("Notes", value: "\(midi.noteCount)").accessibilityIdentifier("layer.midi.noteCount") }
                    VStack(alignment: .leading, spacing: 8) {
                        StudioTheme.micro("Waveform")
                        if let layer { CachedWaveform(file: layer.file, root: library.waveformRoot, color: laneColor).frame(height: 64) }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(surface, in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StudioTheme.border(scheme)))
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        toggle("Mute", symbol: "speaker.slash.fill", on: muted) { library.toggleMute(layerID, in: sketchID) }.accessibilityIdentifier("layer.mute")
                        toggle("Solo", symbol: "s.circle.fill", on: solo) { library.toggleSolo(layerID, in: sketchID) }.accessibilityIdentifier("layer.solo")
                    }
                    Toggle("Loop Layer", isOn: Binding(get: { layer?.looping == true }, set: { _ in library.toggleLayerLoop(layerID, in: sketchID) }))
                        .padding(16).background(surface, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityIdentifier("layer.loop")
                    VStack(alignment: .leading, spacing: 14) {
                        HStack { StudioTheme.micro("Fader Volume"); Spacer(); Text("\(StudioTheme.decibels(Float(level))) dB").font(.caption.monospacedDigit()).padding(7).background(StudioTheme.control(scheme), in: Capsule()) }
                        Slider(value: $level, in: 0...1, onEditingChanged: { editing in
                            if !editing { library.volume(layerID, in: sketchID, value: Float(level)) }
                        }).tint(laneColor)
                            .onChange(of: level) { _, value in library.previewVolume(layerID, in: sketchID, value: Float(value)) }
                            .accessibilityLabel("Volume for \(name)").accessibilityValue("\(Int(level * 100)) percent").accessibilityIdentifier("layer.volume")
                        HStack { Text("-inf"); Spacer(); Text("0 dB") }.font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.secondary(scheme))
                    }.padding(18).background(surface, in: RoundedRectangle(cornerRadius: 18))
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StudioTheme.border(scheme)))
                    Button(role: .destructive) { confirmRemove = true } label: {
                        Label("Remove Layer", systemImage: "trash").font(.headline).frame(maxWidth: .infinity).padding(16)
                    }.buttonStyle(.plain).foregroundStyle(StudioTheme.accent(scheme))
                        .accessibilityIdentifier("layer.remove")
                        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                }.padding(20)
            }
            .background(StudioTheme.background(scheme, highContrast: contrast == .increased, reduceTransparency: reduceTransparency))
            .navigationTitle("Layer Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { saveName(); dismiss() } }
            .presentationDetents(horizontalSizeClass == .compact || verticalSizeClass == .compact ? [.large] : [.medium, .large]).presentationDragIndicator(.visible)
            .onAppear { name = layer?.name ?? ""; level = Double(layer?.volume ?? 1) }
            .onDisappear(perform: saveName)
        }
        // Keep confirmation owned by the sheet, without an adaptive popover
        // anchored to scroll content that can move as the iPad detent changes.
        .alert("Remove this layer?", isPresented: $confirmRemove) {
            Button("Remove Layer", role: .destructive) { library.removeLayer(layerID, from: sketchID); dismiss() }
            Button("Cancel", role: .cancel) {}
        }
    }
    private func toggle(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) { Label(title, systemImage: symbol).font(.headline); Text(on ? "ON" : "OFF").font(.caption2.bold()) }.frame(maxWidth: .infinity).padding(.vertical, 14)
        }.buttonStyle(.plain).foregroundStyle(on ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
            .background(on ? laneColor : surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StudioTheme.border(scheme)))
            .accessibilityLabel(title).accessibilityValue(on ? "On" : "Off")
    }
    private var recordedDate: String {
        guard let file = layer?.file,
              let date = (try? FileManager.default.attributesOfItem(atPath: library.waveformRoot.appendingPathComponent(file).path))?[.modificationDate] as? Date else { return "Recorded date unavailable" }
        return "Recorded " + date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
    private func saveName() { if layer != nil { library.rename(layerID, in: sketchID, name: name) } }
}
#Preview { LayerDetailSheet(sketchID: UUID(), layerID: UUID()).environmentObject(LibraryModel()) }
