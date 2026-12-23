#if os(iOS) && canImport(VisionKit)
import UIKit
import VisionKit

/// Async wrapper around VisionKit's document camera, for photographing a workout on a whiteboard or a sheet:
/// the system camera finds the board's edges, straightens and crops it, which makes its text far easier
/// to read than a plain photo. Presents from the active window and returns the scanned pages (empty if
/// cancelled). Mirrors `DocumentPicker`'s presentation plumbing.
enum DocumentScanner {

    /// False on devices without a camera (and in the Simulator).
    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    @MainActor
    static func scan() async -> [UIImage] {
        guard isSupported, let root = topViewController() else { return [] }
        return await withCheckedContinuation { (continuation: CheckedContinuation<[UIImage], Never>) in
            let coordinator = Coordinator(continuation: continuation)
            let camera = VNDocumentCameraViewController()
            camera.delegate = coordinator
            // Keep the coordinator alive for the lifetime of the camera.
            objc_setAssociatedObject(camera, &Coordinator.assocKey, coordinator, .OBJC_ASSOCIATION_RETAIN)
            root.present(camera, animated: true)
        }
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        static var assocKey = 0
        private let continuation: CheckedContinuation<[UIImage], Never>
        private var resumed = false

        init(continuation: CheckedContinuation<[UIImage], Never>) {
            self.continuation = continuation
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            let pages = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            controller.dismiss(animated: true)
            finish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            controller.dismiss(animated: true)
            finish([])
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) {
            controller.dismiss(animated: true)
            finish([])
        }

        private func finish(_ pages: [UIImage]) {
            guard !resumed else { return }
            resumed = true
            continuation.resume(returning: pages)
        }
    }
}
#endif
