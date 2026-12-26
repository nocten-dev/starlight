import CoreGraphics
import Foundation

struct StreamSummary: Equatable, Sendable {
    let windowID: UUID?
    let hostID: UUID
    let hostName: String
    let appID: Int
    let appTitle: String
}

enum StreamStartDecision: Equatable, Sendable {
    case start
    case askToEndCurrent(StreamSummary)
}

/// moonlight-common-c holds one process-wide session, so only one window may stream at a time.
enum StreamConcurrencyPolicy {
    static func decision(
        active: StreamSummary?,
        requestedFromWindowID: UUID?,
        hostID: UUID,
        appID: Int
    ) -> StreamStartDecision {
        guard let active else { return .start }
        return .askToEndCurrent(active)
    }
}

struct ExternalDisplayDescriptor: Equatable, Sendable {
    let isExternalNonInteractiveRole: Bool
    let isMirroring: Bool
    let pixelSize: CGSize
    let scale: CGFloat
    let maxFPS: Int
    let supportsHDR: Bool
}

enum StreamDisplayTarget: Equatable, Sendable {
    case window(UUID?)
    case externalDisplay
}

enum StreamUnplugAction: Equatable, Sendable {
    case none
    case moveToWindow(UUID?)
    case endWithMessage
}

/// Routes a stream to an iPad's non-interactive external display; iPhone and Duo stay in-window.
enum ExternalDisplayRoutingPolicy {
    static func target(
        isPad: Bool,
        hasHinge: Bool,
        originWindowID: UUID?,
        externalDisplay: ExternalDisplayDescriptor?
    ) -> StreamDisplayTarget {
        guard isPad,
              !hasHinge,
              let display = externalDisplay,
              display.isExternalNonInteractiveRole,
              !display.isMirroring,
              display.pixelSize.width > 0,
              display.pixelSize.height > 0 else {
            return .window(originWindowID)
        }
        return .externalDisplay
    }

    static func onExternalDisplayDisconnected(
        currentTarget: StreamDisplayTarget,
        originWindowID: UUID?,
        openWindowIDs: [UUID],
        sessionActive: Bool
    ) -> StreamUnplugAction {
        guard sessionActive, currentTarget == .externalDisplay else { return .none }
        if let originWindowID, openWindowIDs.contains(originWindowID) {
            return .moveToWindow(originWindowID)
        }
        if let fallback = openWindowIDs.first {
            return .moveToWindow(fallback)
        }
        return .endWithMessage
    }

    static func onExternalDisplayConnected(
        isPad: Bool,
        hasHinge: Bool,
        currentTarget: StreamDisplayTarget,
        externalDisplay: ExternalDisplayDescriptor?,
        sessionActive: Bool
    ) -> StreamDisplayTarget {
        guard sessionActive else { return currentTarget }
        switch currentTarget {
        case .window(let originWindowID):
            return target(
                isPad: isPad,
                hasHinge: hasHinge,
                originWindowID: originWindowID,
                externalDisplay: externalDisplay
            )
        case .externalDisplay:
            return .externalDisplay
        }
    }

    static func showsInWindow(target: StreamDisplayTarget, windowID: UUID) -> Bool {
        switch target {
        case .window(let owner):
            return owner == nil || owner == windowID
        case .externalDisplay:
            return false
        }
    }

    static func showsExternalPanel(
        isPad: Bool,
        hasHinge: Bool,
        sessionActive: Bool,
        target: StreamDisplayTarget
    ) -> Bool {
        isPad && !hasHinge && sessionActive && target == .externalDisplay
    }
}
