import SwiftUI

struct LayerRow: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let layer: Layer
    let sketchID: UUID
    let index: Int
    let timelineDuration: Double
    let open: () -> Void
    private var symbol: String { layer.midi != nil ? "pianokeys" : layer.source == "Guitar" ? "guitars" : "mic" }
    private var color: Color { LanePalette.color(index, scheme: scheme) }
    private var solo: Bool { library.soloLayer == layer.id }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button(action: open) {
                    HStack(spacing: 9) {
                        Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(scheme == .dark ? color : StudioTheme.red)
                            .frame(width: 34, height: 34).background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(layer.name).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Text(layer.midi != nil ? "Piano (MIDI)" : "\(StudioTheme.decibels(layer.volume)) dB").font(.caption2.monospacedDigit()).foregroundStyle(StudioTheme.secondary(scheme))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).accessibilityIdentifier("lane.\(index)")
                    .accessibilityLabel("\(layer.name), \(timeText(library.layerDuration(layer)))\(layer.muted ? ", muted" : "")\(solo ? ", solo" : "")")
                HStack(spacing: 4) {
                    Button { library.toggleMute(layer.id, in: sketchID) } label: {
                        Text("M").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .accessibilityLabel("Mute").accessibilityValue(layer.muted ? "On" : "Off")
                        .accessibilityIdentifier("lane.\(index).mute")
                        .foregroundStyle(layer.muted ? StudioTheme.accent(scheme) : Color.primary)
                        .background(StudioTheme.control(scheme), in: Capsule())
                    Button { library.toggleSolo(layer.id, in: sketchID) } label: {
                        Text("S").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .accessibilityLabel("Solo").accessibilityValue(solo ? "On" : "Off")
                        .accessibilityIdentifier("lane.\(index).solo")
                        .foregroundStyle(solo ? StudioTheme.accent(scheme) : Color.primary)
                        .background(StudioTheme.control(scheme), in: Capsule())
                    Button { library.toggleLayerLoop(layer.id, in: sketchID) } label: {
                        Image(systemName: "repeat").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.frame(width: 44, height: 44).contentShape(Rectangle())
                        .accessibilityLabel("Loop layer").accessibilityValue(layer.looping ? "On" : "Off")
                        .accessibilityIdentifier("lane.\(index).loop")
                        .foregroundStyle(layer.looping ? StudioTheme.accent(scheme) : Color.primary)
                        .background(StudioTheme.control(scheme), in: Capsule())
                }
            }.font(.caption2.weight(.bold)).buttonStyle(.plain)
            Button(action: open) {
                GeometryReader { geometry in
                    let fraction = min(1, max(0.03, Double(library.layerDuration(layer)) / max(1, timelineDuration)))
                    CachedWaveform(file: layer.file, root: library.waveformRoot, color: layer.muted ? .secondary : color)
                        .frame(width: max(8, geometry.size.width * fraction), height: geometry.size.height)
                }.frame(height: typeSize.isAccessibilitySize ? 62 : 48)
            }.buttonStyle(.plain).accessibilityLabel("Open \(layer.name) settings")
        }
        .padding(12).background(StudioTheme.surface(scheme, highContrast: false, reduceTransparency: true), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.border(scheme)))
        .padding(.vertical, 4)
    }
}
