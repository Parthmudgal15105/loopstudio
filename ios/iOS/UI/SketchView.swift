import SwiftUI
import AVFoundation

struct SketchView: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    let sketchID: UUID
    @AppStorage("recordingSource") private var recordingSource = "Voice"
    @State private var sourcePicker = false
    @State private var instrumentOpen = false
    @State private var pendingInstrument = false
    @State private var detailLayer: UUID?
    @State private var calibration = false
    @State private var recordAfterCalibration = false
    @State private var deleting = false
    @State private var renaming = false
    @State private var name = ""
    @State private var importing = false
    @State private var tempoOpen = false
    @State private var headphones = false
    private var sketch: Idea? { library.sketches.first { $0.id == sketchID } }
    private var recording: Bool { library.recordingSketch == sketchID }
    private var active: Bool { recording || library.playingSketch == sketchID }
    private var duration: Double { max(1, max(Double(sketch.map(library.sketchDuration) ?? 0), recording ? library.timelineSeconds : 0)) }
    private var position: Double { active ? library.timelineSeconds : 0 }
    var body: some View {
        Group {
            if let sketch {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(sketch.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("sketch.title")
                        tempoStrip(sketch)
                        header
                        if recording { recordingDashboard(layerNumber: sketch.layers.count + 1) }
                        StudioTheme.micro("Tracks (\(sketch.layers.count + (recording ? 1 : 0)))")
                        if !sketch.layers.isEmpty || recording { ruler }
                        if sketch.layers.isEmpty && !recording {
                            ContentUnavailableView("No layers yet", systemImage: "waveform", description: Text("Tap Record to capture your first take."))
                        }
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(sketch.layers.indices, id: \.self) { index in
                                    let layer = sketch.layers[index]
                                    LayerRow(layer: layer, sketchID: sketchID, index: index, timelineDuration: duration, open: { detailLayer = layer.id })
                                    Divider()
                                }
                                if recording { recordingLane }
                                if !recording { Button("+ Add Layer") { sourcePicker = true }.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).padding(20).background(StudioTheme.control(scheme).opacity(0.4), in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.border(scheme), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))).accessibilityIdentifier("sketch.addLayer") }
                            }
                            if !typeSize.isAccessibilitySize && (!sketch.layers.isEmpty || recording) {
                                GeometryReader { geo in
                                    let lead: CGFloat = 0
                                    Rectangle().fill(Color.red).frame(width: 1.5)
                                        .offset(x: lead + (geo.size.width - lead) * min(1, position / duration))
                                }.allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    }.padding(.horizontal, 14).padding(.top, 10)
                }
            }
        }
        .navigationTitle("Sketch")
        .background(StudioTheme.background(scheme, highContrast: false, reduceTransparency: true))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { HStack(spacing: 6) { Text("Sketch").font(.headline); Button { name = sketch?.title ?? ""; renaming = true } label: { Image(systemName: "pencil").font(.caption).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Rename sketch") } }
            ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Export to Files", systemImage: "square.and.arrow.up") {
                    if let folder = library.prepareExport(sketchID) { FilesExporter.present(folder) { library.finishExport($0) } }
                }
                    .disabled(sketch?.layers.isEmpty != false || recording).accessibilityIdentifier("sketch.export")
                Button("Add Audio from Files", systemImage: "square.and.arrow.down") { importing = true }
                    .disabled(recording).accessibilityIdentifier("sketch.import")
                Button("Rename Sketch", systemImage: "pencil") { name = sketch?.title ?? ""; renaming = true }
                Button("Delete Sketch", systemImage: "trash", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Sketch actions") }.accessibilityIdentifier("sketch.menu")
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if library.banner == "Layer removed — Undo", library.canUndoLayer(in: sketchID) {
                    HStack { Text("Layer removed"); Spacer(); Button("Undo") { library.undoRemoveLayer() }.accessibilityIdentifier("undo.button") }.padding(.horizontal).padding(.vertical, 6)
                }
                TransportBar(sketchID: sketchID, requestSource: { sourcePicker = true }, selectedSource: recordingSource)
            }.background(StudioTheme.background(scheme, highContrast: false, reduceTransparency: true))
        }
        .onAppear { library.select(sketchID); library.refreshCalibration(); if library.startRecordingSketch == sketchID { library.startRecordingSketch = nil; if library.startRecordingSource == "Piano MIDI" { instrumentOpen = true } else { library.record(sketchID, source: library.startRecordingSource) } } }
        .onDisappear { guard !instrumentOpen else { return }; library.cancelPendingRecord(); library.stopPlayback(); if recording { library.stop(reason: "the sketch was closed") }; library.instrument.shutdown() }
        .onReceive(Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()) { _ in if active { library.tick() } }
        .background(InstrumentPresentation(isPresented: $instrumentOpen, library: library, sketchID: sketchID))
        .sheet(isPresented: $sourcePicker, onDismiss: { if pendingInstrument { pendingInstrument = false; instrumentOpen = true } }) {
            SourcePicker(onCancel: { sourcePicker = false }) { source in
                recordingSource = source; sourcePicker = false
                if source == "Piano MIDI" { pendingInstrument = true }
                else if library.overdubReadiness == .calibrationRequired { recordAfterCalibration = true; calibration = true }
                else if library.overdubReadiness != .unsupportedRoute { library.record(sketchID, source: source) }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): library.importAudio(urls, into: sketchID)
            case .failure(let error): library.messages.append("Could not open Files: \(error.localizedDescription)")
            }
        }
        .sheet(item: $detailLayer) { id in LayerDetailSheet(sketchID: sketchID, layerID: id) }
        .sheet(isPresented: $calibration) { CalibrationSheet(recordSketchID: recordAfterCalibration ? sketchID : nil) }
        .alert("Rename Sketch", isPresented: $renaming) { TextField("Sketch name", text: $name); Button("Save") { library.renameSketch(sketchID, name: name) }; Button("Cancel", role: .cancel) {} }
        .confirmationDialog("Delete this sketch?", isPresented: $deleting, titleVisibility: .visible) { Button("Delete Sketch", role: .destructive) { library.deleteSketch(sketchID) } }
    }
    /// Tempo, meter, count-in, metronome and monitoring, one tap each from the sketch (the Mac app's recording options).
    private func tempoStrip(_ sketch: Idea) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { tempoChips(sketch); optionChips }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { tempoChips(sketch); optionChips }
                    VStack(alignment: .leading, spacing: 0) { HStack(spacing: 8) { tempoChips(sketch) }; HStack(spacing: 8) { optionChips } }
                }
            }
            if library.monitorInput && !headphones && !recording {
                Label("Plug in headphones to hear yourself. The speaker would feed back into the mic.", systemImage: "headphones")
                    .font(.caption).foregroundStyle(StudioTheme.secondary(scheme)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sketch.monitorHint")
            }
        }
        .buttonStyle(.plain)
        .disabled(recording)
        .sensoryFeedback(.selection, trigger: library.countInBars)
        .sensoryFeedback(.selection, trigger: library.metronome)
        .sensoryFeedback(.selection, trigger: library.monitorInput)
        .onAppear { headphones = InputMonitoring.outputAllows() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in headphones = InputMonitoring.outputAllows() }
    }
    @ViewBuilder private func tempoChips(_ sketch: Idea) -> some View {
        Button { tempoOpen = true } label: {
            chip("\(Int(sketch.bpm)) BPM", symbol: "music.note", on: false)
        }
        .accessibilityLabel("Tempo, \(Int(sketch.bpm)) beats per minute").accessibilityHint("Opens the tempo editor").accessibilityIdentifier("sketch.tempo")
        .popover(isPresented: $tempoOpen) { TempoEditor(sketchID: sketchID).presentationCompactAdaptation(.popover) }
        Menu {
            Picker("Meter", selection: Binding(get: { sketch.meter }, set: { library.setTempo(sketchID, meter: $0) })) {
                ForEach(["2/4", "3/4", "4/4", "6/8"], id: \.self) { Text($0).tag($0) }
            }
        } label: { chip(sketch.meter, symbol: nil, on: false) }
        .accessibilityLabel("Time signature, \(sketch.meter)").accessibilityIdentifier("sketch.meter")
    }
    @ViewBuilder private var optionChips: some View {
        let bars = library.countInBars
        Menu {
            Picker("Count-in", selection: $library.countInBars) {
                Text("Off").tag(0); Text("1 bar").tag(1); Text("2 bars").tag(2); Text("4 bars").tag(4)
            }
        } label: { chip(bars == 0 ? "Count-in" : "Count-in \(bars)", symbol: "timer", on: bars > 0) }
        .accessibilityLabel("Count-in").accessibilityValue(bars == 0 ? "Off" : bars == 1 ? "1 bar" : "\(bars) bars")
        .accessibilityIdentifier("sketch.countInToggle")
        Button { library.metronome.toggle() } label: { chip("Click", symbol: library.metronome ? "metronome.fill" : "metronome", on: library.metronome) }
            .accessibilityLabel("Metronome").accessibilityValue(library.metronome ? "On" : "Off").accessibilityAddTraits(library.metronome ? .isSelected : [])
            .accessibilityIdentifier("sketch.metronomeToggle")
        Button { library.monitorInput.toggle() } label: { chip("Hear me", symbol: "headphones", on: library.monitorInput) }
            .accessibilityLabel("Hear yourself while recording").accessibilityValue(library.monitorInput ? "On" : "Off")
            .accessibilityHint("Plays your voice or guitar through headphones as you record. Nothing extra is saved.")
            .accessibilityAddTraits(library.monitorInput ? .isSelected : [])
            .accessibilityIdentifier("sketch.monitorToggle")
    }
    private func chip(_ title: String, symbol: String?, on: Bool) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(title).monospacedDigit().lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(on ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
        .padding(.horizontal, 12).frame(minHeight: 36)
        .background(on ? StudioTheme.accent(scheme) : StudioTheme.control(scheme), in: Capsule())
        .contentShape(Capsule())
        .frame(minHeight: 44)
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            if recording {
                Text("Recording layer \(sketch.map { $0.layers.count + 1 } ?? 1): \(recordingSource)")
                    .accessibilityIdentifier("sketch.status")
            } else {
                switch library.overdubReadiness {
                case .ready(let ms, let route): Label("In sync · \(ms.formatted(.number.precision(.fractionLength(1)))) ms · \(route)", systemImage: "checkmark.circle.fill").foregroundStyle(scheme == .dark ? Color.green : Color(red: 0.08, green: 0.35, blue: 0.17)).accessibilityIdentifier("sketch.status")
                case .calibrationRequired: Button("Calibrate for overdubs", systemImage: "waveform.path") { recordAfterCalibration = false; calibration = true }.buttonStyle(.plain).foregroundStyle(scheme == .dark ? StudioTheme.primary : Color.black).padding(.horizontal, 12).padding(.vertical, 7).background(scheme == .dark ? StudioTheme.red.opacity(0.18) : StudioTheme.primary.opacity(0.4), in: Capsule()).accessibilityIdentifier("sketch.calibrate")
                case .calibrating: Text("Calibrating…")
                case .unsupportedRoute: Text("Use speaker or wired headphones for overdubs")
                case .noLayers: EmptyView()
                }
            }
        }.font(.subheadline).foregroundStyle(StudioTheme.secondary(scheme))
    }
    private func recordingDashboard(layerNumber: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                if library.countInBeat > 0 {
                    Text("\(library.countInBeat)")
                        .font(.system(size: typeSize.isAccessibilitySize ? 34 : 48, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true)).animation(.snappy, value: library.countInBeat)
                        .accessibilityLabel("Count-in, \(library.countInBeat)").accessibilityIdentifier("sketch.countIn")
                    Spacer(minLength: 8)
                    Text("COUNT-IN").font(.caption.bold()).foregroundStyle(StudioTheme.amber)
                } else {
                    Text(String(format: "%02d:%02d.%02d", Int(library.timelineSeconds) / 60, Int(library.timelineSeconds) % 60, Int(library.timelineSeconds * 100) % 100))
                        .font(.system(size: typeSize.isAccessibilitySize ? 34 : 48, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    Spacer(minLength: 8)
                    if library.monitoring { Image(systemName: "headphones").font(.caption.bold()).foregroundStyle(StudioTheme.accent(scheme)).accessibilityLabel("Hearing yourself") }
                    Text("LIVE").font(.caption.bold()).foregroundStyle(StudioTheme.accent(scheme))
                }
            }
            StudioTheme.micro("Recording layer \(layerNumber): \(recordingSource)")
            HStack(spacing: 3) {
                ForEach(0..<20, id: \.self) { index in
                    Capsule().fill(Double(index) / 20 < max(0, (20 * log10(max(Double(library.inputLevel), 0.0001)) + 48) / 48) ? StudioTheme.red : StudioTheme.highest)
                        .frame(maxWidth: .infinity).frame(height: 9)
                }
            }.accessibilityLabel("Input level").accessibilityValue("\(Int(20 * log10(max(Double(library.inputLevel), 0.0001)))) decibels")
            HStack { Text("-48"); Spacer(); Text("-24"); Spacer(); Text("-12"); Spacer(); Text("0 dB") }
                .font(.caption2.monospaced()).foregroundStyle(StudioTheme.secondary(scheme))
        }.padding(20).background(StudioTheme.surface(scheme, highContrast: false, reduceTransparency: true), in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(StudioTheme.border(scheme)))
    }
    private var ruler: some View {
        GeometryReader { geo in
            let steps: [Double] = duration < 4 ? [0.5] : [1, 2, 5, 10, 15, 30, 60]
            let step = steps.first(where: { duration / $0 <= 5 && duration / $0 >= 2 }) ?? steps.first(where: { duration / $0 <= 5 }) ?? 60
            let tickCount = Int(floor(duration / step)) + 1
            ZStack(alignment: .topLeading) {
                ForEach(0..<tickCount, id: \.self) { index in
                    let seconds = Double(index) * step
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rulerTime(seconds, fractional: step == 0.5)).font(.caption2).monospacedDigit()
                        Rectangle().fill(.secondary).frame(width: 1, height: 7)
                    }
                    .position(x: min(geo.size.width - 24, max(24, geo.size.width * seconds / duration)), y: typeSize.isAccessibilitySize ? 22 : 13)
                }
            }
        }.frame(height: typeSize.isAccessibilitySize ? 44 : 26).foregroundStyle(StudioTheme.secondary(scheme)).accessibilityHidden(true)
    }
    private func rulerTime(_ seconds: Double, fractional: Bool) -> String {
        let whole = Int(seconds)
        let base = "\(whole / 60):\(String(format: "%02d", whole % 60))"
        return fractional && seconds - Double(whole) > 0.1 ? base + ".5" : base
    }
    private var recordingLane: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recording layer \(sketch.map { $0.layers.count + 1 } ?? 1): \(recordingSource)").font(.caption.weight(.semibold))
                Text(String(format: "%d:%02d.%d", Int(library.timelineSeconds) / 60, Int(library.timelineSeconds) % 60, Int(library.timelineSeconds * 10) % 10))
                    .font(.headline.monospacedDigit()).foregroundStyle(StudioTheme.accent(scheme))
                HStack(spacing: 2) { ForEach(0..<12, id: \.self) { index in Capsule().fill(Float(index) / 12 < library.inputLevel ? Color.red : Color.gray.opacity(0.25)).frame(width: 4, height: 9) } }
            }
            // The take grows along the shared timeline so it lines up with the playhead and the layers above.
            GeometryReader { geo in
                WaveformView(peaks: library.liveLevels, color: .red)
                    .frame(width: geo.size.width * min(1, library.timelineSeconds / duration))
            }
            .frame(height: 74).background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
    }
}

/// BPM editor shown from the sketch's tempo chip: step, drag or tap along.
struct TempoEditor: View {
    @EnvironmentObject private var library: LibraryModel
    @Environment(\.colorScheme) private var scheme
    let sketchID: UUID
    @State private var bpm: Double = 90
    @State private var taps: [Double] = []
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 18) {
                step(-1, symbol: "minus")
                VStack(spacing: 0) {
                    Text("\(Int(bpm))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText()).animation(.snappy, value: bpm).accessibilityIdentifier("tempo.value")
                    Text("BPM").font(.caption.bold()).foregroundStyle(StudioTheme.secondary(scheme))
                }.frame(minWidth: 90)
                step(1, symbol: "plus")
            }
            Slider(value: $bpm, in: 40...240, step: 1) { Text("Tempo") } onEditingChanged: { editing in if !editing { commit() } }
                .accessibilityValue("\(Int(bpm)) beats per minute").accessibilityIdentifier("tempo.slider")
            Button { tap() } label: {
                Text(taps.count > 1 ? "Tap · \(taps.count)" : "Tap tempo").font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(StudioTheme.control(scheme), in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityIdentifier("tempo.tap")
        }
        .padding(18).frame(width: 280)
        .onAppear { bpm = library.sketches.first { $0.id == sketchID }?.bpm ?? 90 }
    }
    private func step(_ delta: Double, symbol: String) -> some View {
        Button { bpm = max(40, min(240, bpm + delta)); commit() } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                .background(StudioTheme.control(scheme), in: Circle())
        }.buttonStyle(.plain).buttonRepeatBehavior(.enabled)
            .accessibilityLabel(delta < 0 ? "Slower" : "Faster")
    }
    private func tap() {
        let now = Date().timeIntervalSinceReferenceDate
        if let last = taps.last, now - last > 2 { taps.removeAll() }
        taps.append(now); if taps.count > 8 { taps.removeFirst() }
        guard taps.count > 1 else { return }
        bpm = max(40, min(240, (60 / MusicMath.tapMedian(taps: taps)).rounded()))
        commit()
    }
    private func commit() { library.setTempo(sketchID, bpm: bpm) }
}

extension UUID: @retroactive Identifiable { public var id: UUID { self } }

/// Recording source, shown before a take starts: from the Library for a new idea and from a sketch for a new layer.
struct SourcePicker: View {
    @Environment(\.colorScheme) private var scheme
    let onCancel: () -> Void
    let onPick: (String) -> Void
    var body: some View {
        NavigationStack {
            ScrollView { VStack(spacing: 12) {
                row("Voice", symbol: "mic.fill", hint: "Sing, speak or hum")
                row("Guitar", symbol: "guitars", hint: "Guitar or any instrument through the mic or an audio interface")
                row("Piano (MIDI)", symbol: "pianokeys", hint: "Play and record the on-screen keys")
                Spacer(minLength: 0)
            }.padding(20) }.navigationTitle("Record a take").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Cancel", action: onCancel) }
        }.presentationDetents([.large]).presentationDragIndicator(.visible)
    }
    private func row(_ source: String, symbol: String, hint: String) -> some View {
        Button { onPick(source == "Piano (MIDI)" ? "Piano MIDI" : source) } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.title3).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(StudioTheme.red, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(source).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(hint).font(.subheadline).foregroundStyle(StudioTheme.secondary(scheme)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(StudioTheme.secondary(scheme))
            }.padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityLabel("Record \(source). \(hint)").accessibilityIdentifier("source.\(source.lowercased())")
    }
}
