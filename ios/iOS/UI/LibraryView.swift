import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var settings = false
    @State private var deleting: UUID?
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var query = ""
    @State private var expanded: UUID?
    @State private var sourceToStart: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ordered: [Idea] { library.sketches.sorted { changed($0) > changed($1) } }
    private var filtered: [Idea] { query.isEmpty ? ordered : ordered.filter { $0.title.localizedCaseInsensitiveContains(query) } }
    private func changed(_ sketch: Idea) -> Date {
        sketch.layers.compactMap { layer in
            (try? FileManager.default.attributesOfItem(atPath: library.waveformRoot.appendingPathComponent(layer.file).path))?[.modificationDate] as? Date
        }.max() ?? sketch.created
    }
    private var totalLayers: Int { library.sketches.reduce(0) { $0 + $1.layers.count } }
    private var surface: Color { StudioTheme.surface(scheme, highContrast: contrast == .increased, reduceTransparency: reduceTransparency) }
    @State private var column = NavigationSplitViewColumn.sidebar
    @State private var newIdeaSource = false
    @AppStorage("recordingSource") private var recordingSource = "Voice"
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    var body: some View {
        // The Library uses cards rather than a selection List, so on iPhone the split view must be told to show the sketch column.
        NavigationSplitView(preferredCompactColumn: $column) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("LoopStudio").font(.largeTitle.bold())
                        Text(library.sketches.isEmpty ? "A place for your next sound." : "\(library.sketches.count) \(library.sketches.count == 1 ? "sketch" : "sketches") · \(totalLayers) \(totalLayers == 1 ? "layer" : "layers")")
                            .font(.subheadline).foregroundStyle(StudioTheme.secondary(scheme))
                    }.padding(.top, 14)
                    if !filtered.isEmpty {
                        Text("Sketches").font(.headline)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { index, sketch in
                                sketchRow(sketch, index: index)
                                if index < filtered.count - 1 { Divider().padding(.horizontal, 16) }
                            }
                        }.background(surface, in: RoundedRectangle(cornerRadius: 22))
                            .overlay(RoundedRectangle(cornerRadius: 22).stroke(StudioTheme.border(scheme)))
                    } else if library.sketches.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Image(systemName: "waveform").font(.largeTitle).foregroundStyle(StudioTheme.red)
                            Text("Capture your first idea").font(.title2.bold())
                            Text("Start with voice, guitar or piano. Add layers whenever inspiration strikes.")
                                .foregroundStyle(StudioTheme.secondary(scheme))
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(24).background(surface, in: RoundedRectangle(cornerRadius: 24))
                    } else { ContentUnavailableView.search(text: query) }
                }.padding(20).frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
            }
            .background(StudioTheme.background(scheme, highContrast: contrast == .increased, reduceTransparency: reduceTransparency))
            .safeAreaInset(edge: .bottom) {
                Button { newIdeaSource = true } label: {
                    Label("Record New Idea", systemImage: "mic.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                .buttonStyle(.plain).foregroundStyle(.white)
                .background(StudioTheme.red, in: Capsule())
                .accessibilityHint("Creates a sketch and asks what to record")
                .accessibilityIdentifier("library.recordNewIdea")
                .shadow(color: scheme == .dark && contrast != .increased ? StudioTheme.red.opacity(0.35) : .clear, radius: 18)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(StudioTheme.background(scheme, highContrast: contrast == .increased, reduceTransparency: reduceTransparency))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("New Sketch", systemImage: "plus") { library.newSketch() }.tint(StudioTheme.accent(scheme)).accessibilityIdentifier("library.newSketch") }
                ToolbarItem(placement: .topBarTrailing) { Button("Settings", systemImage: "gear") { settings = true }.accessibilityIdentifier("library.settings") }
            }
            .modifier(LibrarySearch(query: $query, enabled: library.sketches.count > 4))
        } detail: {
            if let id = library.selectedSketch, library.sketches.contains(where: { $0.id == id }) { SketchView(sketchID: id) }
            else { ContentUnavailableView("Select a sketch", systemImage: "music.note") }
        }
        .tint(StudioTheme.accent(scheme))
        .labeledContentStyle(StudioLabeledContentStyle())
        .onReceive(Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()) { _ in if library.playingSketch != nil { library.tick() } }
        .onChange(of: library.selectedSketch) { _, id in column = id == nil ? .sidebar : .detail; library.updateReadiness() }
        // Going back on iPhone shows the Library again; clear the selection so the same sketch can be reopened.
        .onChange(of: column) { _, value in if value == .sidebar, horizontalSizeClass == .compact, !library.instrumentPresented, library.selectedSketch != nil { library.select(nil) } }
        .onChange(of: library.instrumentPresented) { _, value in if !value, library.selectedSketch != nil { column = .detail } }
        .sheet(isPresented: $newIdeaSource, onDismiss: {
            if let source = sourceToStart { sourceToStart = nil; library.newSketch(recordWith: source) }
        }) {
            SourcePicker(onCancel: { newIdeaSource = false }) { source in
                recordingSource = source; newIdeaSource = false
                sourceToStart = source
            }
        }
        .sheet(isPresented: $settings) { NavigationStack { SettingsView() } }
        .alert("Rename Sketch", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Sketch name", text: $name)
            Button("Save") { if let id = renaming { library.renameSketch(id, name: name) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete this sketch?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete Sketch", role: .destructive) { if let id = deleting { library.deleteSketch(id) }; deleting = nil }
        }
        .alert("LoopStudio Notice", isPresented: Binding(get: { !library.instrumentPresented && !library.messages.isEmpty }, set: { if !$0 { library.dismissMessage() } })) {
            Button("OK") { library.dismissMessage() }
        } message: { Text(library.messages.first ?? "") }
        .overlay(alignment: .top) {
            if let banner = library.banner, banner != "Layer removed — Undo" {
                Text(banner).padding(10).background(.regularMaterial, in: Capsule()).padding(.top, 8)
            }
        }
    }
    private func sketchRow(_ sketch: Idea, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded = expanded == sketch.id ? nil : sketch.id }
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sketch.title).font(.headline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        Text(changed(sketch), format: .relative(presentation: .named)).font(.subheadline).foregroundStyle(StudioTheme.secondary(scheme))
                        Text(summary(for: sketch)).font(.caption).foregroundStyle(StudioTheme.secondary(scheme))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded == sketch.id ? "chevron.up" : "chevron.down").foregroundStyle(StudioTheme.secondary(scheme))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("library.sketch.\(index)")
                .accessibilityLabel("\(sketch.title), \(summary(for: sketch))")
                .accessibilityValue(expanded == sketch.id ? "Expanded" : "Collapsed")
                .accessibilityHint("Tap to show or hide layers and actions")
            if expanded == sketch.id {
                VStack(alignment: .leading, spacing: 12) {
                    if sketch.layers.isEmpty { Text("No layers yet").foregroundStyle(StudioTheme.secondary(scheme)) }
                    ForEach(sketch.layers) { layer in
                        Label(layer.name, systemImage: layer.midi != nil ? "pianokeys" : layer.source == "Guitar" ? "guitars" : "mic")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { sketchActions(sketch, index: index) }
                        VStack(spacing: 12) { sketchActions(sketch, index: index) }
                    }
                }.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }.padding(18).accessibilityElement(children: .contain)
            .accessibilityIdentifier(index == 0 ? "library.continueCard" : "library.sketchRow.\(index)")
            .contextMenu {
                Button("Rename", systemImage: "pencil") { renaming = sketch.id; name = sketch.title }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = sketch.id }
            }
    }
    @ViewBuilder private func sketchActions(_ sketch: Idea, index: Int) -> some View {
        Button { library.play(sketch.id) } label: {
            Label(library.playingSketch == sketch.id ? "Stop" : "Play", systemImage: library.playingSketch == sketch.id ? "stop.fill" : "play.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.bordered).disabled(sketch.layers.isEmpty || library.recordingPhase != .idle)
            .accessibilityIdentifier("library.sketch.\(index).play")
        Button { library.stopPlayback(); library.select(sketch.id) } label: {
            Label("Open", systemImage: "arrow.right").frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.borderedProminent).accessibilityIdentifier("library.sketch.\(index).open")
    }
    private func summary(for sketch: Idea) -> String { "\(sketch.layers.count) \(sketch.layers.count == 1 ? "layer" : "layers") · \(timeText(library.sketchDuration(sketch)))" }
}

func timeText(_ seconds: Int) -> String { "\(seconds / 60):\(String(format: "%02d", seconds % 60))" }

private struct LibrarySearch: ViewModifier {
    @Binding var query: String
    let enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.searchable(text: $query, prompt: "Search sketches") }
        else { content }
    }
}
