import SwiftUI
import UIKit

struct InstrumentRecordingView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var instrument: InstrumentEngine
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("appearance") private var appearance = "dark"
    @State private var closing = false
    let sketchID: UUID
    let done: () -> Void
    private var recording: Bool { library.recordingSketch == sketchID }
    var body: some View {
        GeometryReader { geometry in
            let notes = InstrumentKeyboard.fittedNotes(baseOctave: instrument.octave, whiteKeyCount: max(1, Int(geometry.size.width / 44)))
            VStack(spacing: 12) {
                ScrollView {
                    VStack(spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) { doneButton; sound; Spacer(minLength: 0); status; record }
                            VStack(spacing: 8) {
                                HStack { doneButton; Spacer(); record }
                                HStack { sound; Spacer(); status }
                            }
                        }
                        HStack(spacing: 12) {
                            Button { shift(-1) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                                .accessibilityLabel("Octave down").accessibilityIdentifier("instrument.octaveDown")
                            Text("\(InstrumentKeyboard.noteName(notes.lowerBound))–\(InstrumentKeyboard.noteName(notes.upperBound))")
                                .font(.caption.monospacedDigit()).fixedSize()
                            Button { shift(1) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                                .accessibilityLabel("Octave up").accessibilityIdentifier("instrument.octaveUp")
                            Spacer(minLength: 0)
                            Toggle(isOn: $instrument.sustain) { Text("Sustain").frame(minHeight: 44) }.toggleStyle(.button)
                                .accessibilityIdentifier("instrument.sustain")
                        }
                        if instrument.loading { ProgressView("Loading sound…") }
                        if let error = instrument.error {
                            Text(error).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Button("Retry") { instrument.load(instrument.requested) }.frame(minHeight: 44)
                        }
                    }
                }.accessibilityIdentifier("instrument.controls").frame(maxHeight: typeSize.isAccessibilitySize ? geometry.size.height * 0.56 : 140)
                InstrumentKeyboardView(notes: notes, pressed: instrument.pressed, color: UIColor(StudioTheme.primary), noteOn: { instrument.noteOn($0, velocity: $1) }, noteOff: { instrument.noteOff($0) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("instrument.keyboard")
            }.padding(.vertical, 12)
        }
        .padding(.horizontal, 16)
        .background(StudioTheme.background(scheme, highContrast: false, reduceTransparency: true))
        .tint(StudioTheme.accent(scheme))
        .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
        .onAppear { library.stopPlayback(); instrument.load(instrument.sound) }
        .onReceive(Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()) { _ in if recording { library.tick() } }
        .onDisappear { if recording { library.stop() }; instrument.shutdown() }
        .alert("LoopStudio Notice", isPresented: Binding(get: { !closing && !library.messages.isEmpty }, set: { if !$0 { library.dismissMessage() } })) {
            Button("OK") { library.dismissMessage() }
        } message: { Text(library.messages.first ?? "") }
    }
    private var doneButton: some View {
        Button { closing = true; if recording { library.stop() }; instrument.shutdown(); done() } label: { Text("Done").frame(minWidth: 44, minHeight: 44) }
            .accessibilityIdentifier("instrument.done")
    }
    private var sound: some View {
        Menu {
            ForEach(IOSInstrumentSound.sounds) { sound in Button(sound.name) { instrument.load(sound) } }
        } label: { Label(instrument.sound.name, systemImage: "pianokeys").fixedSize(horizontal: false, vertical: true).frame(minHeight: 44) }
            .disabled(instrument.capturing || instrument.loading)
            .accessibilityLabel("Sound").accessibilityValue(instrument.sound.name).accessibilityIdentifier("instrument.sound")
    }
    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(recording ? "Recording" : "Ready to play").font(.subheadline.weight(.semibold)).accessibilityIdentifier("instrument.status")
            Text(String(format: "%d:%02d.%d", Int(recording ? library.timelineSeconds : 0) / 60, Int(recording ? library.timelineSeconds : 0) % 60, Int(recording ? library.timelineSeconds * 10 : 0) % 10))
                .font(.caption.monospacedDigit()).accessibilityIdentifier("instrument.time")
        }.foregroundStyle(recording ? StudioTheme.accent(scheme) : Color.primary)
    }
    private var record: some View {
        Button {
            if recording { library.stop() } else { library.record(sketchID, source: "Piano MIDI") }
        } label: {
            Label(recording ? "Stop & Keep" : "Record", systemImage: recording ? "stop.fill" : "record.circle.fill")
                .font(.headline).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18).frame(minHeight: 48)
        }.buttonStyle(.plain).foregroundStyle(.white).background(StudioTheme.red, in: Capsule())
            .disabled(!instrument.loaded || library.recordingPhase == .finalizing)
            .accessibilityIdentifier("instrument.record")
    }
    private func shift(_ amount: Int) { for note in instrument.pressed { instrument.noteOff(note) }; instrument.octave = InstrumentKeyboard.clampedOctave(instrument.octave + amount) }
}

@MainActor final class StudioOrientationDelegate: NSObject, UIApplicationDelegate {
    private static var instrumentScenes: Set<String> = []
    static func instrument(_ open: Bool, in scene: UIWindowScene) {
        if open { instrumentScenes.insert(scene.session.persistentIdentifier) }
        else { instrumentScenes.remove(scene.session.persistentIdentifier) }
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard (window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom) != .pad else { return .all }
        return window?.windowScene.map { Self.instrumentScenes.contains($0.session.persistentIdentifier) } == true ? .landscape : .portrait
    }
}

private final class InstrumentHostingController: UIHostingController<AnyView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { traitCollection.userInterfaceIdiom == .pad ? .all : .landscape }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { traitCollection.userInterfaceIdiom == .pad ? super.preferredInterfaceOrientationForPresentation : .landscapeRight }
}

struct InstrumentPresentation: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let library: LibraryModel
    let sketchID: UUID
    func makeUIViewController(context: Context) -> InstrumentPresenter {
        let controller = InstrumentPresenter()
        controller.view.backgroundColor = .clear
        return controller
    }
    func updateUIViewController(_ controller: InstrumentPresenter, context: Context) {
        // Read the binding during the representable update so SwiftUI tracks
        // changes made after this controller is already on screen.
        let shouldPresent = isPresented
        controller.update = { [weak controller] in
            guard let controller else { return }
            // A source sheet can mark this child controller as disappeared without
            // another appearance callback. Its window is the presentation anchor.
            if shouldPresent, controller.instrumentHost == nil, controller.view.window != nil, !controller.transitioning {
                // onDismiss can run while an ancestor is finishing its sheet
                // transition. Keep the request until that presenter is free.
                var presenter: UIViewController = controller
                while let parent = presenter.parent { presenter = parent }
                if let transition = presenter.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { _ in
                        DispatchQueue.main.async { controller.update?() }
                    }
                    return
                }
                if presenter.presentedViewController != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak controller] in controller?.update?() }
                    return
                }
                let content = InstrumentRecordingView(library: library, instrument: library.instrument, sketchID: sketchID) {
                    // SwiftUI can defer updates of the covered sketch until the
                    // full-screen host closes, so dismiss UIKit directly on Done.
                    controller.closeInstrument(library: library) { isPresented = false }
                }
                let host = InstrumentHostingController(rootView: AnyView(content))
                host.modalPresentationStyle = .fullScreen
                host.isModalInPresentation = true
                controller.instrumentHost = host
                controller.instrumentScene = controller.view.window?.windowScene
                if let scene = controller.instrumentScene { StudioOrientationDelegate.instrument(true, in: scene) }
                controller.transitioning = true
                library.instrumentPresented = true
                controller.present(host, animated: true) {
                    controller.transitioning = false
                    host.setNeedsUpdateOfSupportedInterfaceOrientations()
                    if host.traitCollection.userInterfaceIdiom != .pad { host.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) }
                    controller.update?()
                }
            } else if !shouldPresent, controller.instrumentHost != nil, !controller.transitioning {
                controller.closeInstrument(library: library) {}
            }
        }
        DispatchQueue.main.async { controller.update?() }
    }
}

final class InstrumentPresenter: UIViewController {
    var update: (() -> Void)?
    var instrumentHost: UIViewController?
    weak var instrumentScene: UIWindowScene?
    var transitioning = false
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); update?() }
    func closeInstrument(library: LibraryModel, completion: @escaping () -> Void) {
        guard let host = instrumentHost, !transitioning else { return }
        let scene = instrumentScene
        transitioning = true
        host.dismiss(animated: true) {
            self.instrumentHost = nil
            self.instrumentScene = nil
            if let scene { StudioOrientationDelegate.instrument(false, in: scene) }
            completion()
            self.transitioning = false
            library.instrumentPresented = false
            scene?.windows.first(where: \.isKeyWindow)?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if self.traitCollection.userInterfaceIdiom != .pad { scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        }
    }
}
