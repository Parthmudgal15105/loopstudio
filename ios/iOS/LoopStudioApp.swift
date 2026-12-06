import SwiftUI
import AVFoundation

@main struct LoopStudioApp: App {
    @UIApplicationDelegateAdaptor(StudioOrientationDelegate.self) private var orientation
    @AppStorage("appearance") private var appearance = "dark"
    @StateObject private var library = LibraryModel()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        #if DEBUG
        if UITestMode.enabled, let value = UITestMode.option("-uiTestingAppearance") {
            if value == "default" { UserDefaults.standard.removeObject(forKey: "appearance") }
            else { UserDefaults.standard.set(value, forKey: "appearance") }
        }
        #endif
    }
    var body: some Scene {
        WindowGroup {
            LibraryView().environmentObject(library)
                .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { library.stop(reason: "the app moved to the background"); library.stopPlayback() }
                    if phase == .active { library.refresh(); library.refreshCalibration() }
                }
                .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { _ in library.refreshCalibration() }
        }
    }
}
