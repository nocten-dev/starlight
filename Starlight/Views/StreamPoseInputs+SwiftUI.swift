import SwiftUI

#if targetEnvironment(macCatalyst)
struct StreamHingeSnapshot {
    var status: StreamHingeStatus { .unknown }
}

extension StreamHingeStatus {
    init(_ status: StreamHingeStatus?) {
        self = status ?? .unknown
    }
}

extension StreamPoseInputs {
    init(proxy: GeometryProxy, hinge: StreamHingeSnapshot?, camera: StreamCameraInputs? = nil) {
        self.init(size: proxy.size, camera: camera)
    }

    static func hasDivisionRegion(in proxy: GeometryProxy) -> Bool {
        false
    }
}

extension View {
    func onStreamHingeChange(_ action: @escaping (StreamHingeSnapshot?) -> Void) -> some View {
        self
    }
}
#else
typealias StreamHingeSnapshot = DeviceHinge

extension StreamHingeStatus {
    init(_ status: DeviceHinge.Status?) {
        switch status {
        case .some(.closed): self = .closed
        case .some(.partiallyOpen): self = .partiallyOpen
        case .some(.fullyOpen): self = .fullyOpen
        default: self = .unknown
        }
    }
}

extension StreamPoseInputs {
    init(proxy: GeometryProxy, hinge: DeviceHinge?, camera: StreamCameraInputs? = nil) {
        let regions = proxy
            .reservedRegions(kind: .division, options: .includeInactive)
            .filter { $0.frame.width > 0 && $0.frame.height > 0 }
        let region = regions.first(where: \.isActive) ?? regions.first
        self.init(
            size: proxy.size,
            hingeStatus: StreamHingeStatus(hinge?.status),
            hingeAngle: hinge?.angle.radians ?? 0,
            fold: region.map { StreamFold(frame: $0.frame, isActive: $0.isActive) },
            camera: camera
        )
    }

    static func hasDivisionRegion(in proxy: GeometryProxy) -> Bool {
        !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
    }
}

extension View {
    func onStreamHingeChange(_ action: @escaping (DeviceHinge?) -> Void) -> some View {
        onHingeChange { _, new in
            action(new.hinge)
        }
    }
}
#endif
