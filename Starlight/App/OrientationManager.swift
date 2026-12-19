import SwiftUI
import UIKit

@MainActor
final class StarlightAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask = [.portrait, .landscapeLeft, .landscapeRight]

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }

    static func lockLandscape(_ locked: Bool) {
        let target: UIInterfaceOrientationMask = locked
            ? [.landscapeLeft, .landscapeRight]
            : [.portrait, .landscapeLeft, .landscapeRight]
        orientationMask = target

        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: target)
            windowScene.requestGeometryUpdate(preferences) { _ in }
        }
    }
}

/// Applies full-screen game presentation traits (hidden status bar, auto-hidden home indicator,
/// deferred screen-edge system gestures) to the hosting window's view controller hierarchy.
struct StreamSystemChromeModifier: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> StreamChromeViewController {
        StreamChromeViewController()
    }

    func updateUIViewController(_ uiViewController: StreamChromeViewController, context: Context) {
        uiViewController.refreshSystemChrome()
    }
}

final class StreamChromeViewController: UIViewController {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var prefersPointerLocked: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshSystemChrome()
    }

    func refreshSystemChrome() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setNeedsUpdateOfPrefersPointerLocked()
    }
}
