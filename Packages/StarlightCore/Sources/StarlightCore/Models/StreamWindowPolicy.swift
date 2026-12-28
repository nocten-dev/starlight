import CoreGraphics
import Foundation

public struct StreamSummary: Equatable, Sendable {
    public let windowID: UUID?
    public let hostID: UUID
    public let hostName: String
    public let appID: Int
    public let appTitle: String

    public init(
        windowID: UUID?,
        hostID: UUID,
        hostName: String,
        appID: Int,
        appTitle: String
    ) {
        self.windowID = windowID
        self.hostID = hostID
        self.hostName = hostName
        self.appID = appID
        self.appTitle = appTitle
    }
}

public enum StreamStartDecision: Equatable, Sendable {
    case start
    case askToEndCurrent(StreamSummary)
}

/// moonlight-common-c holds one process-wide session, so only one window may stream at a time.
public enum StreamConcurrencyPolicy {
    public static func decision(
        active: StreamSummary?,
        requestedFromWindowID: UUID?,
        hostID: UUID,
        appID: Int
    ) -> StreamStartDecision {
        guard let active else { return .start }
        return .askToEndCurrent(active)
    }
}

public struct ExternalDisplayDescriptor: Equatable, Sendable {
    public let isExternalNonInteractiveRole: Bool
    public let isMirroring: Bool
    public let pixelSize: CGSize
    public let scale: CGFloat
    public let maxFPS: Int
    public let supportsHDR: Bool

    public init(
        isExternalNonInteractiveRole: Bool,
        isMirroring: Bool,
        pixelSize: CGSize,
        scale: CGFloat,
        maxFPS: Int,
        supportsHDR: Bool
    ) {
        self.isExternalNonInteractiveRole = isExternalNonInteractiveRole
        self.isMirroring = isMirroring
        self.pixelSize = pixelSize
        self.scale = scale
        self.maxFPS = maxFPS
        self.supportsHDR = supportsHDR
    }
}

public enum StreamDisplayTarget: Equatable, Sendable {
    case window(UUID?)
    case externalDisplay
}

public enum StreamUnplugAction: Equatable, Sendable {
    case none
    case moveToWindow(UUID?)
    case endWithMessage
}

/// Routes a stream to an iPad's non-interactive external display; iPhone and Duo stay in-window.
public enum ExternalDisplayRoutingPolicy {
    public static func target(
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

    public static func onExternalDisplayDisconnected(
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

    public static func onExternalDisplayConnected(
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

    public static func showsInWindow(target: StreamDisplayTarget, windowID: UUID) -> Bool {
        switch target {
        case .window(let owner):
            return owner == nil || owner == windowID
        case .externalDisplay:
            return false
        }
    }

    public static func showsExternalPanel(
        isPad: Bool,
        hasHinge: Bool,
        sessionActive: Bool,
        target: StreamDisplayTarget
    ) -> Bool {
        isPad && !hasHinge && sessionActive && target == .externalDisplay
    }
}
