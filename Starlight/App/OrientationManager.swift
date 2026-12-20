import SwiftUI
import UIKit

@MainActor
final class StarlightAppDelegate: NSObject, UIApplicationDelegate {
    private static var allowsAllOrientations: Bool {
        UIDevice.current.userInterfaceIdiom != .phone
    }

    static var orientationMask: UIInterfaceOrientationMask = StreamOrientationPolicy.unlockedMask(
        isPad: allowsAllOrientations
    )

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }

    static func lockLandscape(_ locked: Bool) {
        let target = StreamOrientationPolicy.streamMask(locked: locked, isPad: allowsAllOrientations)
        orientationMask = target
        guard !allowsAllOrientations else { return }

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                window.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: target)
            windowScene.requestGeometryUpdate(preferences) { _ in }
        }
    }
}

enum StreamOrientationPolicy {
    static func unlockedMask(isPad: Bool) -> UIInterfaceOrientationMask {
        isPad ? .all : [.portrait, .landscapeLeft, .landscapeRight]
    }

    static func streamMask(locked: Bool, isPad: Bool) -> UIInterfaceOrientationMask {
        guard locked, !isPad else { return unlockedMask(isPad: isPad) }
        return mask(foldPresent: false)
    }

    static func foldPresent(hingeReported: Bool, hingeStatus: StreamHingeStatus, regionPresent: Bool) -> Bool {
        guard hingeReported else { return regionPresent }
        switch hingeStatus {
        case .partiallyOpen, .fullyOpen: return true
        case .closed, .unknown: return false
        }
    }

    static func mask(foldPresent: Bool) -> UIInterfaceOrientationMask {
        foldPresent ? [.portrait, .landscapeLeft, .landscapeRight] : [.landscapeLeft, .landscapeRight]
    }
}

/// Top-level presented hosting controller for full-screen game streaming so UIKit
/// directly queries status bar, home indicator, screen-edge deferral, and pointer lock.
final class StreamHostingController<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var prefersPointerLocked: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { StarlightAppDelegate.orientationMask }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setNeedsUpdateOfPrefersPointerLocked()
    }
}

struct StreamFullScreenPresenter<Item: Identifiable & Equatable, Content: View>: UIViewControllerRepresentable {
    @Binding var item: Item?
    let content: (Item, @escaping () -> Void) -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let vc = UIViewController()
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        return vc
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        let coordinator = context.coordinator
        if let active = item {
            if coordinator.presentedID == active.id {
                return
            }
            if let existing = coordinator.presentedController {
                existing.dismiss(animated: false)
                coordinator.presentedController = nil
                coordinator.presentedID = nil
            }
            let onClose: () -> Void = {
                item = nil
            }
            let hosting = StreamHostingController(rootView: content(active, onClose))
            hosting.modalPresentationStyle = .fullScreen
            hosting.modalTransitionStyle = .crossDissolve
            hosting.view.backgroundColor = .black
            coordinator.presentedID = active.id
            coordinator.presentedController = hosting

            DispatchQueue.main.async {
                guard uiViewController.presentedViewController == nil else { return }
                uiViewController.present(hosting, animated: true)
            }
        } else if let existing = coordinator.presentedController {
            coordinator.presentedController = nil
            coordinator.presentedID = nil
            DispatchQueue.main.async {
                existing.dismiss(animated: true)
            }
        }
    }

    @MainActor
    final class Coordinator {
        var presentedID: Item.ID?
        weak var presentedController: UIViewController?
    }
}
