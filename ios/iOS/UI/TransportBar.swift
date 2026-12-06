import SwiftUI

struct TransportBar: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    let sketchID: UUID
    let requestSource: () -> Void
    let selectedSource: String
    private var recording: Bool { library.recordingSketch == sketchID }
    var body: some View {
        VStack(spacing: 8) {
            Text(String(format: "%d:%02d.%d", Int(library.timelineSeconds) / 60, Int(library.timelineSeconds) % 60, Int(library.timelineSeconds * 10) % 10))
                .font(.caption.monospacedDigit()).foregroundStyle(StudioTheme.secondary(scheme)).accessibilityIdentifier("transport.time")
            if !recording { Button(action: requestSource) { Label(selectedSource, systemImage: "chevron.down").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).font(.caption2.weight(.semibold)).foregroundStyle(StudioTheme.accent(scheme)).accessibilityIdentifier("transport.source") }
            if recording {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 8) { record; discardButton }
                } else {
                    HStack(spacing: 12) { discardButton; Spacer(minLength: 0); record }
                }
            } else if typeSize.isAccessibilitySize {
                VStack(spacing: 12) { HStack { rewind; loop; play }; record }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { rewind; loop; play; Spacer(minLength: 0); record }
                    VStack(spacing: 12) { HStack { rewind; loop; play }; record }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain)
        .padding(10)
        .background(StudioTheme.surface(scheme, highContrast: false, reduceTransparency: true), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(StudioTheme.border(scheme)))
        .padding(.horizontal, 20).padding(.vertical, 10)
        .sensoryFeedback(.success, trigger: library.recordingPhase)
    }
    private var discardButton: some View {
        Button { discard() } label: {
            Label("Discard", systemImage: "xmark").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).accessibilityIdentifier("transport.discard")
    }
    private var rewind: some View {
        Button { let playing = library.playingSketch == sketchID; library.stopPlayback(); if playing { library.play(sketchID) } } label: {
            Image(systemName: "backward.end.fill").frame(width: 44, height: 44).contentShape(Rectangle())
        }.frame(width: 44, height: 44).contentShape(Rectangle())
            .accessibilityLabel("Return to start").accessibilityIdentifier("transport.rewind")
    }
    private var play: some View {
        Button { library.clearUndo(); library.play(sketchID) } label: {
            Image(systemName: library.playingSketch == sketchID ? "stop.fill" : "play.fill").frame(width: 44, height: 44).contentShape(Rectangle())
        }.frame(width: 44, height: 44).contentShape(Rectangle())
            .disabled(library.recordingPhase != .idle || library.calibrating)
            .accessibilityLabel(library.playingSketch == sketchID ? "Stop" : "Play")
            .accessibilityIdentifier("transport.play")
    }
    private var record: some View {
        Button {
            if recording { library.stop() } else { library.clearUndo(); requestSource() }
        } label: {
            Label(recording ? "Stop & Keep" : "Record", systemImage: recording ? "stop.fill" : "record.circle.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(.white).fixedSize()
                .padding(.horizontal, 22).frame(minHeight: 46)
                .contentShape(Rectangle())
                .background(StudioTheme.red, in: Capsule())
                .shadow(color: StudioTheme.red.opacity(0.28), radius: 12)
        }
        .frame(minWidth: 44, minHeight: 46).contentShape(Rectangle())
        .disabled(library.calibrating || library.recordingPhase == .preparing || library.recordingPhase == .finalizing)
        .accessibilityHint(library.overdubReadiness == .unsupportedRoute ? "Use speaker or wired headphones for overdubs" : "")
        .accessibilityIdentifier("transport.record")
    }
    private var loop: some View {
        Button { library.clearUndo(); library.setLoop(!library.looping) } label: {
            Image(systemName: "repeat").foregroundStyle(library.looping ? StudioTheme.accent(scheme) : StudioTheme.secondary(scheme)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.frame(width: 44, height: 44).contentShape(Rectangle())
            .accessibilityLabel("Loop").accessibilityValue(library.looping ? "On" : "Off").accessibilityIdentifier("transport.loop")
    }
    private func discard() {
        let previous = library.sketches.first(where: { $0.id == sketchID })?.layers.map(\.id) ?? []
        library.stop()
        if let fresh = library.sketches.first(where: { $0.id == sketchID })?.layers.first(where: { !previous.contains($0.id) }) {
            library.removeLayer(fresh.id, from: sketchID)
        }
    }
}
