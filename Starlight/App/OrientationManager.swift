import SwiftUI
import UIKit

@MainActor
final class StarlightAppDelegate: NSObject, UIApplicationDelegate {
    private static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    static var orientationMask: UIInterfaceOrientationMask = StreamOrientationPolicy.unlockedMask(isPad: isPad)

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }

    static func lockLandscape(_ locked: Bool) {
        let target = StreamOrientationPolicy.streamMask(locked: locked, isPad: isPad)
        orientationMask = target
        guard !isPad else { return }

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

    static func bigCornersOnTop(interfaceOrientation: UIInterfaceOrientation) -> Bool? {
        switch interfaceOrientation {
        case .landscapeRight: true
        case .landscapeLeft: false
        default: nil
        }
    }
}

/// Top-level presented hosting controller for full-screen game streaming so UIKit
/// directly queries status bar, home indicator, screen-edge deferral, and pointer lock.
final class StreamHostingController<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var prefersPointerLocked: Bool { inputCaptured }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { StarlightAppDelegate.orientationMask }
    override var canBecomeFirstResponder: Bool { true }

    private var inputCaptured = true
    private var captureObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?

    /// Only there so the Cmd-hold overlay lists the combo: a combo of modifiers alone cannot be a key command.
    override var keyCommands: [UIKeyCommand]? {
        let title = inputCaptured ? "Release Keyboard and Pointer (Ctrl+Option+Shift)" : "Capture Keyboard and Pointer (Ctrl+Option+Shift)"
        return [UIKeyCommand(title: title, action: #selector(captureComboHint), input: "", modifierFlags: [.control, .alternate, .shift])]
    }

    @objc private func captureComboHint() {}

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        captureObserver = NotificationCenter.default.addObserver(
            forName: .streamInputCaptureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let captured = note.userInfo?["captured"] as? Bool ?? true
            MainActor.assumeIsolated {
                self?.inputCaptured = captured
                self?.setNeedsUpdateOfPrefersPointerLocked()
            }
        }
        lockObserver = NotificationCenter.default.addObserver(
            forName: UIPointerLockState.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let scene = note.object as? UIScene
            MainActor.assumeIsolated {
                guard let self, let scene, scene === self.view.window?.windowScene else { return }
                self.publishPointerLock()
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let captureObserver { NotificationCenter.default.removeObserver(captureObserver) }
        captureObserver = nil
        if let lockObserver { NotificationCenter.default.removeObserver(lockObserver) }
        lockObserver = nil
        StreamPointerState.shared.setLocked(false)
    }

    /// What the system says, not what prefersPointerLocked asked for: slide over and small windows refuse the lock.
    private func publishPointerLock() {
        StreamPointerState.shared.setLocked(view.window?.windowScene?.pointerLockState?.isLocked ?? false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        publishPointerLock()
        becomeFirstResponder()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        setNeedsUpdateOfPrefersPointerLocked()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let scene = self?.view.window?.windowScene else { return }
            self?.publishPointerLock()
            NotificationCenter.default.post(name: .streamSceneDidTransition, object: scene)
        }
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
