import UIKit
import os

/// Presents the Files picker for a staged export. Presented from UIKit after any running transition (such as a closing menu)
/// finishes, because a SwiftUI presentation started while the menu closes can be dropped.
@MainActor final class FilesExporter: NSObject, UIDocumentPickerDelegate {
    private static var current: FilesExporter?
    private let completion: (Result<URL, Error>?) -> Void

    private init(completion: @escaping (Result<URL, Error>?) -> Void) { self.completion = completion }

    /// `completion` gets the saved location, an error, or `nil` when the person cancels.
    static func present(_ folder: URL, completion: @escaping (Result<URL, Error>?) -> Void) {
        let exporter = FilesExporter(completion: completion)
        current = exporter
        exporter.show(folder, attempts: 20)
    }

    private func show(_ folder: URL, attempts: Int) {
        guard let top = Self.topController() else { finish(.failure(CocoaError(.fileWriteUnknown))); return }
        if top.transitionCoordinator != nil || top.isBeingDismissed || top.isBeingPresented, attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.show(folder, attempts: attempts - 1) }
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [folder], asCopy: true)
        picker.delegate = self
        top.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        afterDismissal(of: controller) { self.finish(urls.first.map { .success($0) }) }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { afterDismissal(of: controller) { self.finish(nil) } }

    /// On a device the picker reports success while its sheet is still closing; a confirmation shown then is hidden behind it.
    private func afterDismissal(of controller: UIViewController, _ action: @escaping () -> Void) {
        if let coordinator = controller.transitionCoordinator { coordinator.animate(alongsideTransition: nil) { _ in action() } }
        else if controller.presentingViewController != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { action() } }
        else { action() }
    }

    private func finish(_ result: Result<URL, Error>?) {
        Logger(subsystem: "com.parth.bounce", category: "export").notice("Files export finished: \(String(describing: result), privacy: .private)")
        completion(result)
        Self.current = nil
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap(\.windows).first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
