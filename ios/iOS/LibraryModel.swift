import SwiftUI
import AVFoundation

enum RecordingPhase: Equatable { case idle, preparing, recording, finalizing }
enum OverdubReadiness: Equatable { case noLayers, ready(ms: Double, routeName: String), calibrationRequired, calibrating, unsupportedRoute }

@MainActor final class LibraryModel: ObservableObject {
    private let store = LibraryStore()
    var waveformRoot: URL { store.root }
    private var calibrationStore: CalibrationStore { CalibrationStore(root: store.root) }
    private var recorder: TakeRecorder?
    let instrument = InstrumentEngine()
    private var midiFile: URL?
    private var midiJournal: URL?
    private var midiSketch: UUID?
    private let player = LayerPlayer()
    private var overdub: OverdubInput?
    private var overdubLayers: [Layer] = []
    @Published var playingSketch: UUID?
    @Published var playbackSeconds = 0
    @Published var looping = false
    @Published var instrumentPresented = false
    @Published var soloLayer: UUID?

    private var pendingRecord: UUID?
    private var started: Date?
    @Published var sketches: [Idea] = []
    @Published var messages: [String] = []
    @Published var recordingSketch: UUID?
    @Published var elapsedSeconds = 0
    @Published var timelineSeconds = 0.0
    @Published var inputLevel: Float = 0
    @Published var liveLevels: [Float] = []
    @Published var calibrationStatus = "Overdub timing: not calibrated for this audio route"
    @Published var calibrating = false
    @Published var showCalibrationGuide = false
    @Published var recordingPhase: RecordingPhase = .idle
    @Published var overdubReadiness: OverdubReadiness = .noLayers
    @Published var calibrationProgress = 0.0
    @Published var calibrationFailure: String?
    @Published var calibrationResult: Double?
    @Published var banner: String?
    @Published var startRecordingSketch: UUID?
    var startRecordingSource = "Voice"
    @Published var selectedSketch: UUID?
    @Published var layerDurations: [UUID: Int] = [:]
    /// Count-in length in bars: 0 (off), 1, 2 or 4, as on the Mac. An earlier on/off setting reads as 1 bar.
    @Published var countInBars = LibraryModel.storedCountInBars { didSet { UserDefaults.standard.set(countInBars, forKey: "countInBars") } }
    private static var storedCountInBars: Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "countInBars") != nil else { return defaults.bool(forKey: "countIn") ? 1 : 0 }
        return max(0, min(4, defaults.integer(forKey: "countInBars")))
    }
    /// "Hear yourself while recording" for Voice and Guitar takes; plays only on headphones or an external output.
    @Published var monitorInput = UserDefaults.standard.bool(forKey: "monitorInput") { didSet { UserDefaults.standard.set(monitorInput, forKey: "monitorInput") } }
    @Published var monitoring = false
    @Published var metronome = UserDefaults.standard.bool(forKey: "metronome") { didSet { UserDefaults.standard.set(metronome, forKey: "metronome") } }
    /// Count-in beats left before the take starts; 0 once it is recording.
    @Published var countInBeat = 0
    private var activeClick: ClickPlan?
    func clickPlan(for id: UUID) -> ClickPlan? {
        guard let idea = store.ideas.first(where: { $0.id == id }) else { return nil }
        return ClickPlan(bpm: idea.bpm, meter: idea.meter, countInBars: countInBars, metronome: metronome)
    }
    func setTempo(_ id: UUID, bpm: Double? = nil, meter: String? = nil) {
        guard recordingSketch == nil, let idea = store.ideas.first(where: { $0.id == id }) else { return }
        store.setTempo(id, bpm: bpm ?? idea.bpm, meter: meter ?? idea.meter); refresh()
    }
    private var durationTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    var outputRouteName: String {
        #if DEBUG
        if UITestMode.enabled { return "Test Speaker" }
        #endif
        return AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "No output"
    }
    var inputRouteName: String {
        #if DEBUG
        if UITestMode.enabled { return "Test Mic" }
        #endif
        return AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "No input"
    }
    func readiness(for idea: Idea) -> OverdubReadiness {
        guard !idea.layers.isEmpty else { return .noLayers }
        if calibrating { return .calibrating }
        // As in refreshCalibration: read the route under the app's session setup, or it reports no input and never matches a calibration.
        #if DEBUG
        if !UITestMode.enabled { StudioSession.configureIfNeeded() }
        #else
        StudioSession.configureIfNeeded()
        #endif
        let route = CalibrationRunner.signature()
        if CalibrationRunner.isBluetooth(route) { return .unsupportedRoute }
        if let value = calibrationStore.lookup(route) { return .ready(ms: value.offsetMs, routeName: outputRouteName) }
        return .calibrationRequired
    }
    func updateReadiness() {
        if let id = selectedSketch, let idea = sketches.first(where: { $0.id == id }) { overdubReadiness = readiness(for: idea) }
        else { overdubReadiness = .noLayers }
    }
    func select(_ id: UUID?) { selectedSketch = id; updateReadiness() }
    func renameSketch(_ id: UUID, name: String) { _ = store.renameIdea(id, name: name); refresh() }
    func forgetCalibrations() { do { try calibrationStore.removeAll(); refreshCalibration() } catch { messages.append("Could not forget calibrations: \(error.localizedDescription)") } }
    func showBanner(_ value: String, seconds: Double = 3) {
        bannerTask?.cancel(); banner = value
        bannerTask = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { banner = nil } }
    }
    func clearUndo() { if banner == "Layer removed — Undo" { banner = nil } }
    func sketchDuration(_ idea: Idea) -> Int { Int(LayerMix.cycleDuration(idea.layers, durations: layerDurations.mapValues(Double.init))) }
    func layerDuration(_ layer: Layer) -> Int { layerDurations[layer.id] ?? 0 }
    private func refreshDurations() {
        durationTask?.cancel()
        let snapshot = sketches.flatMap(\.layers).map { ($0.id, store.root.appendingPathComponent($0.file)) }
        durationTask = Task {
            let values = await Task.detached(priority: .utility) { () -> [UUID: Int] in
                var result: [UUID: Int] = [:]
                for (id, url) in snapshot {
                    if let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 {
                        result[id] = Int(Double(file.length) / file.processingFormat.sampleRate)
                    }
                }
                return result
            }.value
            if !Task.isCancelled { layerDurations = values }
        }
    }

    init() {
        player.onFinish = { [weak self] in self?.playingSketch = nil; self?.playbackSeconds = 0 }
        refresh(); refreshCalibration()
        #if DEBUG
        if (ProcessInfo.processInfo.arguments.contains("-seedDemoLibrary") || (UITestMode.enabled && UITestMode.option("-uiTestingSeed") == "demo")) && sketches.isEmpty { seedDemoLibrary() }
        if ProcessInfo.processInfo.arguments.contains("-overdubSelfTest") { let root = store.root; Task { await OverdubSelfTest.run(calibrationRoot: root) } }
        #endif
    }
    #if DEBUG
    private func seedDemoLibrary() {
        for (index, title) in ["Morning melody", "Guitar sketch"].enumerated() {
            let idea = store.newIdea()
            _ = store.renameIdea(idea.id, name: title)
            for take in 0..<(index == 0 ? 2 : 1) {
                let filename = "demo-\(idea.id)-\(take).wav"
                let url = store.root.appendingPathComponent(filename)
                do {
                    let format = AVAudioFormat(commonFormat: .pcmFormatInt32, sampleRate: 48000, channels: 1, interleaved: false)!
                    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
                    let seconds = 4 + index * 2 + take * 2
                    let frames = 48000 * seconds
                    var position = 0
                    while position < frames {
                        let count = min(4096, frames - position)
                        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
                        buffer.frameLength = AVAudioFrameCount(count)
                        let samples = buffer.int32ChannelData![0]
                        for sample in 0..<count {
                            let time = Double(position + sample) / 48000
                            samples[sample] = Int32(sin(time * .pi * 2 * Double(220 + take * 110)) * Double(Int32.max) * 0.12)
                        }
                        try file.write(from: buffer)
                        position += count
                    }
                    _ = store.addRecordedLayer(file: filename, source: take == 0 ? "Voice" : "Guitar", to: idea.id)
                } catch { messages.append("Could not create demo audio: \(error.localizedDescription)") }
            }
        }
        refresh()
    }
    #endif
    func refreshCalibration() {
        // Read the route under the same category calibration used; the default category reports no input and never matches.
        // Leave the session alone while audio is running; its route changes are handled by the running input.
        #if DEBUG
        if !UITestMode.enabled { StudioSession.configureIfNeeded() }
        #else
        StudioSession.configureIfNeeded()
        #endif
        let route = CalibrationRunner.signature()
        if !CalibrationRunner.isBluetooth(route), let value = calibrationStore.lookup(route) {
            calibrationStatus = String(format: "Overdub timing: calibrated (%.1f ms)", value.offsetMs)
        } else { calibrationStatus = "Overdub timing: not calibrated for this audio route" }
        updateReadiness()
    }
    func calibrate() {
        guard !calibrating, recorder == nil, pendingRecord == nil else { return }
        stopPlayback()
        calibrating = true; calibrationProgress = 0; calibrationFailure = nil; calibrationResult = nil; updateReadiness()
        #if DEBUG
        if UITestMode.enabled {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                guard calibrating else { return }
                if UITestMode.option("-uiTestingCalibration") == "fail" {
                    calibrationFailure = "Simulated calibration failed. Try Again."
                } else {
                    let value = Calibration(offsetMs: 16.7, measuredAt: Date(), clicksAccepted: 20, spreadMs: 0)
                    do { try calibrationStore.save(value, for: UITestMode.route); calibrationResult = 16.7; refreshCalibration() }
                    catch { calibrationFailure = "Simulated calibration could not be saved: \(error.localizedDescription)" }
                }
                calibrating = false; calibrationProgress = 1; updateReadiness()
            }
            return
        }
        #endif
        let progressTask = Task { [weak self] in
            for step in 1...48 {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.calibrating else { return }
                self.calibrationProgress = min(0.95, Double(step) / 48)
            }
        }
        AudioSessionInput.requestPermission { [weak self] allowed in
            Task { @MainActor in
                guard let self else { return }
                guard allowed else {
                    self.calibrating = false; progressTask.cancel(); self.calibrationFailure = "Microphone access is required."; self.updateReadiness()
                    self.messages.append("Microphone access is required. Open Settings to enable LoopStudio microphone access.")
                    return
                }
                do {
                    let value = try await CalibrationRunner.run(store: self.calibrationStore)
                    self.refreshCalibration()
                    self.calibrationResult = value.offsetMs; self.showBanner("Calibration saved")
                } catch {
                    self.refreshCalibration()
                    self.calibrationFailure = Self.audioReason(error)
                }
                self.calibrating = false; progressTask.cancel(); self.calibrationProgress = 1; self.updateReadiness()
            }
        }
    }
    /// Plain-language reason for audio errors. On a phone call iOS refuses to start the app's audio ("Session activation failed").
    nonisolated static func audioReason(_ error: Error) -> String {
        let code = AVAudioSession.ErrorCode(rawValue: (error as NSError).code)
        switch code {
        case .insufficientPriority, .cannotInterruptOthers, .cannotStartPlaying, .cannotStartRecording:
            return "another app or a phone call is using audio. Try again when it has finished."
        case .siriIsRecording: return "Siri is using the microphone. Try again in a moment."
        default: return error.localizedDescription
        }
    }
    func refresh() { sketches = store.ideas; messages += store.takeMessages(); refreshDurations(); updateReadiness() }
    // The source is chosen on the Library before navigating: a sheet presented while the sketch is still sliding in can be dropped.
    func newSketch(recordWith source: String? = nil) { let idea = store.newIdea(); refresh(); if let source { startRecordingSource = source; startRecordingSketch = idea.id }; select(idea.id) }
    func deleteSketch(_ id: UUID) { if playingSketch == id { stopPlayback() }; store.deleteSketch(id); if selectedSketch == id { select(nil) }; refresh() }
    func play(_ id: UUID) {
        if playingSketch == id { stopPlayback(); return }
        guard recorder == nil, pendingRecord == nil, !calibrating,
              let idea = store.ideas.first(where: { $0.id == id }) else { return }
        stopPlayback()
        if let soloLayer, !idea.layers.contains(where: { $0.id == soloLayer }) { self.soloLayer = nil }
        do {
            try player.play(layers: idea.layers, root: store.root, loop: looping, solo: soloLayer)
            if player.isPlaying { playingSketch = id; playbackSeconds = 0 }
            else { messages.append("No playable WAV layers in this sketch.") }
        } catch { messages.append("Playback failed: \(Self.audioReason(error))") }
    }
    func stopPlayback() { player.stop(); playingSketch = nil; playbackSeconds = 0 }
    func setLoop(_ value: Bool) {
        do { try player.setLoop(value); looping = value }
        catch { stopPlayback(); messages.append("Could not loop: \(Self.audioReason(error))") }
    }
    func toggleSolo(_ id: UUID, in projectID: UUID) {
        soloLayer = soloLayer == id ? nil : id
        applyGains(projectID)
    }
    private func applyGains(_ projectID: UUID) {
        guard let layers = store.ideas.first(where: { $0.id == projectID })?.layers else { return }
        for layer in layers { player.setGain(layer.id, gain: LayerMix.gain(for: layer, solo: soloLayer)) }
        overdub?.setGains(overdubLayers.map { old in layers.first(where: { $0.id == old.id }) ?? old }, solo: soloLayer)
    }
    func toggleLayerLoop(_ id: UUID, in projectID: UUID) {
        _ = store.updateLayer(id, in: projectID) { $0.looping.toggle() }
        let restart = playingSketch == projectID
        refresh()
        if restart { stopPlayback(); play(projectID) }
    }
    func toggleMute(_ id: UUID, in projectID: UUID) {
        _ = store.updateLayer(id, in: projectID) { $0.muted.toggle() }
        refresh(); applyGains(projectID)
    }
    func volume(_ id: UUID, in projectID: UUID, value: Float) {
        _ = store.updateLayer(id, in: projectID) { $0.volume = min(1, max(0, value)) }
        refresh(); applyGains(projectID)
    }
    func previewVolume(_ id: UUID, in projectID: UUID, value: Float) {
        guard let layer = store.ideas.first(where: { $0.id == projectID })?.layers.first(where: { $0.id == id }) else { return }
        var changed = layer; changed.volume = value
        player.setGain(id, gain: LayerMix.gain(for: changed, solo: soloLayer))
    }
    func rename(_ id: UUID, in projectID: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.updateLayer(id, in: projectID) { $0.name = trimmed }
        refresh()
    }
    func removeLayer(_ id: UUID, from projectID: UUID) {
        if playingSketch == projectID { stopPlayback() }
        store.removeLayer(id, from: projectID); refresh(); showBanner("Layer removed — Undo", seconds: 8)
    }
    func undoRemoveLayer() { store.undoRemoveLayer(); refresh(); banner = nil }
    /// Undo restores the most recent removal, so offer it only on the sketch that removal came from.
    func canUndoLayer(in sketchID: UUID) -> Bool { store.removedLayers.last?.projectID == sketchID }

    /// Stages the sketch's stems for Files. The banner appears only after Files reports the copy succeeded.
    func prepareExport(_ id: UUID) -> URL? {
        guard recordingSketch == nil, let idea = store.ideas.first(where: { $0.id == id }) else { return nil }
        stopPlayback()
        let license = Bundle.main.url(forResource: "MuseScore_General_License", withExtension: "md", subdirectory: "Sounds").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        do { return try SketchTransfer.stage(idea, root: store.root, looping: looping, credits: SketchTransfer.credits(museScoreLicense: license)) }
        catch { messages.append("Export failed: \(error.localizedDescription)"); return nil }
    }
    /// `nil` means the person cancelled in Files.
    func finishExport(_ result: Result<URL, Error>?) {
        SketchTransfer.discardStaging()
        switch result {
        case .success: showBanner("Exported to Files", seconds: 4)
        case .failure(let error): messages.append("Export failed: \(error.localizedDescription)")
        case nil: break
        }
    }
    func importAudio(_ urls: [URL], into id: UUID) {
        guard recordingSketch == nil else { return }
        var added = 0
        for url in urls {
            do {
                let item = try SketchTransfer.importAudio(from: url, into: store.root)
                if store.addImportedLayer(file: item.file, name: item.name, to: id) { added += 1 }
                else { try? FileManager.default.removeItem(at: store.root.appendingPathComponent(item.file)) }
            } catch { messages.append(error.localizedDescription) }
        }
        refresh()
        if added > 0 { showBanner(added == 1 ? "Audio added" : "\(added) audio files added") }
    }

    func dismissMessage() { if !messages.isEmpty { messages.removeFirst() } }

    func record(_ sketchID: UUID, source: String = "Voice") {
        if recordingSketch == sketchID { stop(); return }
        guard pendingRecord == nil, recorder == nil, midiSketch == nil, !calibrating else { return }
        if source == "Piano MIDI" { beginMIDI(sketchID); return }
        stopPlayback()
        recordingPhase = .preparing
        let token = UUID(); pendingRecord = token
        #if DEBUG
        if UITestMode.enabled {
            Task { @MainActor in self.beginUITestRecording(sketchID, source: source, token: token) }
            return
        }
        #endif
        AudioSessionInput.requestPermission { [weak self] allowed in
            Task { @MainActor in
                guard let self, self.pendingRecord == token else { return }
                self.pendingRecord = nil
                guard allowed else {
                    self.recordingPhase = .idle
                    self.messages.append("Microphone access is required. Open Settings to enable LoopStudio microphone access.")
                    return
                }
                do {
                guard let idea = self.store.ideas.first(where: { $0.id == sketchID }) else { return }
                let layers = OverdubInput.playableLayers(in: idea, root: self.store.root)
                let input: AudioInputSource
                let click = self.clickPlan(for: sketchID)
                if layers.isEmpty {
                    // A first take with a click is placed on the click's grid: use this route's calibration, else the reported latency.
                    let session = AVAudioSession.sharedInstance()
                    let calibrated = click?.active == true ? self.calibrationStore.lookup(CalibrationRunner.signature(session))?.offsetMs : nil
                    input = try AudioSessionInput(click: click, offsetMs: calibrated, monitor: self.monitorInput)
                } else {
                    try StudioSession.configure()
                    let session = AVAudioSession.sharedInstance()
                    try session.setActive(true)
                    let route = CalibrationRunner.signature(session)
                    let calibration = self.calibrationStore.lookup(route)
                    try session.setActive(false)
                    guard !CalibrationRunner.isBluetooth(route), let calibration else {
                        self.messages.append("Calibrate overdub timing for this audio route before recording over existing layers.")
                        return
                    }
                    input = try OverdubInput(layers: layers, root: self.store.root, offsetMs: calibration.offsetMs, click: click, monitor: self.monitorInput)
                    guard CalibrationRunner.signature() == route else {
                        input.stop()
                        self.messages.append("Calibrate overdub timing for this audio route before recording over existing layers.")
                        return
                    }
                }
                let recorder = TakeRecorder(store: self.store, sketchID: sketchID, source: source, input: input)
                recorder.onMessage = { [weak self] message in
                    Task { @MainActor in self?.messages.append(message); self?.refresh() }
                }
                recorder.onLevel = { [weak self] level in
                    Task { @MainActor in
                        guard let self, self.recordingSketch == sketchID else { return }
                        self.inputLevel = self.inputLevel * 0.55 + level * 0.45
                        self.liveLevels.append(self.inputLevel)
                        if self.liveLevels.count > 900 { self.liveLevels.removeFirst() }
                    }
                }
                let interruption: (String) -> Void = { [weak self] reason in
                    Task { @MainActor in self?.stop(reason: reason) }
                }
                if let input = input as? AudioSessionInput { input.onInterruption = interruption }
                if let input = input as? OverdubInput {
                    input.onInterruption = interruption
                    input.setGains(layers, solo: self.soloLayer)
                    self.overdub = input; self.overdubLayers = layers
                }
                do {
                    try recorder.start()
                    self.activeClick = click?.active == true ? click : nil
                    self.monitoring = input.monitoring
                    self.recorder = recorder; self.recordingSketch = sketchID; self.recordingPhase = .recording; self.started = Date().addingTimeInterval(input.leadSeconds); self.elapsedSeconds = 0; self.timelineSeconds = 0; self.inputLevel = 0; self.liveLevels = []
                } catch { self.messages.append("Recording failed: \(Self.audioReason(error))") }
                } catch { self.messages.append("Input unavailable: \(Self.audioReason(error))") }
                if self.recordingSketch == nil { self.recordingPhase = .idle }
            }
        }
    }

    #if DEBUG
    private func beginUITestRecording(_ sketchID: UUID, source: String, token: UUID) {
        guard pendingRecord == token, let idea = store.ideas.first(where: { $0.id == sketchID }) else { return }
        pendingRecord = nil
        if !idea.layers.isEmpty && calibrationStore.lookup(UITestMode.route) == nil {
            recordingPhase = .idle
            messages.append("Calibrate overdub timing before recording over existing layers.")
            return
        }
        let input = UITestAudioInput()
        let recorder = TakeRecorder(store: store, sketchID: sketchID, source: source, input: input)
        recorder.onMessage = { [weak self] message in Task { @MainActor in self?.messages.append(message); self?.refresh() } }
        recorder.onLevel = { [weak self] level in Task { @MainActor in
            guard let self, self.recordingSketch == sketchID else { return }
            self.inputLevel = level; self.liveLevels.append(level)
        } }
        do {
            try recorder.start()
            self.recorder = recorder; recordingSketch = sketchID; recordingPhase = .recording
            started = Date(); elapsedSeconds = 0; timelineSeconds = 0; inputLevel = 0; liveLevels = []
        } catch { recordingPhase = .idle; messages.append("Recording failed: \(Self.audioReason(error))") }
    }
    #endif

    func cancelPendingRecord() { pendingRecord = nil; if recorder == nil { recordingPhase = .idle } }
    func tick() {
        if let started {
            let seconds = Date().timeIntervalSince(started)
            timelineSeconds = max(0, seconds); elapsedSeconds = Int(timelineSeconds)
            let beat = seconds < 0 ? (activeClick?.countInBeats(remaining: -seconds) ?? 0) : 0
            if beat != countInBeat { countInBeat = beat }
        }
        if playingSketch != nil { timelineSeconds = player.position; playbackSeconds = Int(timelineSeconds); player.finishIfNeeded() }
    }
    func stop(reason: String? = nil) {
        pendingRecord = nil
        if midiSketch != nil { finishMIDI(reason: reason); return }
        guard let recorder else { return }
        recordingPhase = .finalizing
        self.recorder = nil; recordingSketch = nil; started = nil; overdub = nil; overdubLayers = []; activeClick = nil; countInBeat = 0; monitoring = false
        inputLevel = 0; liveLevels = []
        let result = recorder.stop(reason: reason)
        refresh(); recordingPhase = .idle
        if result == nil { showBanner("Take saved") }
    }
    private func beginMIDI(_ id: UUID) {
        guard instrument.loaded, let idea = store.ideas.first(where: { $0.id == id }) else { messages.append("Instrument is still loading."); return }
        stopPlayback()
        let url = store.root.appendingPathComponent(UUID().uuidString + ".wav")
        let journal = TakeJournal(file: url.lastPathComponent, project: id, source: "Piano MIDI", name: instrument.sound.name, started: Date())
        do {
            try store.writeJournal(journal)
            let click = clickPlan(for: id)
            let lead = try instrument.beginCapture(url: url, layers: LayerMix.audible(idea.layers, solo: soloLayer, root: store.root), root: store.root, click: click)
            activeClick = click?.active == true ? click : nil
            midiFile = url; midiJournal = store.journalURL(journal.file); midiSketch = id
            recordingSketch = id; recordingPhase = .recording; started = Date().addingTimeInterval(lead); timelineSeconds = 0; inputLevel = 0; liveLevels = []
            instrument.onInterruption = { [weak self] reason in Task { @MainActor in self?.stop(reason: reason) } }
        } catch {
            try? FileManager.default.removeItem(at: store.journalURL(journal.file))
            try? FileManager.default.removeItem(at: url)
            messages.append("MIDI recording failed: \(Self.audioReason(error))")
            recordingPhase = .idle
        }
    }
    private func finishMIDI(reason: String?) {
        guard let id = midiSketch, let url = midiFile else { return }
        recordingPhase = .finalizing
        let result = instrument.finishCapture()
        midiSketch = nil; midiFile = nil; recordingSketch = nil; started = nil; activeClick = nil; countInBeat = 0
        inputLevel = 0; liveLevels = []
        if let result, result.0.noteCount > 0, result.1 > 0 {
            if store.addMIDILayer(file: url.lastPathComponent, name: instrument.sound.name, take: result.0, to: id) {
                if let midiJournal { try? FileManager.default.removeItem(at: midiJournal) }
                showBanner("Take saved")
            } else { messages.append("Audio was saved, but the MIDI layer could not be added. It will be recovered next time LoopStudio opens.") }
        } else {
            try? FileManager.default.removeItem(at: url)
            if let midiJournal { try? FileManager.default.removeItem(at: midiJournal) }
            messages.append("The MIDI take was empty. Try recording again.")
        }
        midiJournal = nil; refresh(); recordingPhase = .idle
        if let reason { messages.append("Recording stopped: \(reason).") }
    }

}
