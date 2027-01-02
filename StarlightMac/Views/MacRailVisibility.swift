import AppKit
import Observation
import StarlightCore
import SwiftUI

/// Decides when the stream controls show. Auto-hide tucks them away until the pointer comes back to their corner.
@MainActor
@Observable
final class MacRailVisibility {
    private(set) var isShown = true
    private(set) var mode: StreamRailMode = .autoHide

    @ObservationIgnored private let revealTime: Duration
    @ObservationIgnored private let leaveTime: Duration
    @ObservationIgnored private var isHovering = false
    @ObservationIgnored private var openMenus = 0
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    init(revealTime: Duration = .seconds(4), leaveTime: Duration = .seconds(1.5)) {
        self.revealTime = revealTime
        self.leaveTime = leaveTime
    }

    func setMode(_ newMode: StreamRailMode) {
        mode = newMode
        revealBriefly()
    }

    func revealBriefly() {
        update(hideAfter: revealTime)
    }

    func setHovering(_ hovering: Bool) {
        isHovering = hovering
        update(hideAfter: leaveTime)
    }

    func menuDidOpen() {
        guard isShown else { return }
        openMenus += 1
        update(hideAfter: leaveTime)
    }

    func menuDidClose() {
        guard openMenus > 0 else { return }
        openMenus -= 1
        update(hideAfter: leaveTime)
    }

    private func update(hideAfter delay: Duration) {
        hideTask?.cancel()
        hideTask = nil
        guard mode == .autoHide else {
            isShown = mode == .always
            return
        }
        // Leaving the corner must not bring back controls that are already hidden.
        if isHovering || openMenus > 0 || delay == revealTime { isShown = true }
        guard isShown, !isHovering, openMenus == 0 else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.isShown = false
        }
    }
}

/// Reports the pointer entering and leaving without taking clicks away from the game underneath.
struct MacHoverZone: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> ZoneView {
        let view = ZoneView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ nsView: ZoneView, context: Context) {
        nsView.onHover = onHover
    }

    final class ZoneView: NSView {
        var onHover: ((Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
    }
}
