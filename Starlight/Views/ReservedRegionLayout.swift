import SwiftUI

struct ReservedRegionInsets {
    var topExtra: CGFloat = 0
    var bottomExtra: CGFloat = 0
    var leadingExtra: CGFloat = 0
    var trailingExtra: CGFloat = 0
    var horizontalFoldMidY: CGFloat?
    var verticalFoldMidX: CGFloat?

    static func compute(from proxy: GeometryProxy) -> ReservedRegionInsets {
        var result = ReservedRegionInsets()
        #if !targetEnvironment(macCatalyst)
        let size = proxy.size
        guard size.width > 0, size.height > 0 else { return result }

        let divisions = proxy.reservedRegions(kind: .division)
        for region in divisions where region.isActive {
            let rect = region.frame
            guard rect.width > 0, rect.height > 0 else { continue }
            if rect.width >= rect.height {
                result.horizontalFoldMidY = rect.midY
            } else {
                result.verticalFoldMidX = rect.midX
            }
        }

        let occlusions = proxy.reservedRegions(kind: .occlusion)
        for region in occlusions where region.isActive {
            let rect = region.frame
            guard rect.width > 0, rect.height > 0 else { continue }
            let margin: CGFloat = 12
            if rect.maxY <= size.height * 0.3 {
                result.topExtra = max(result.topExtra, rect.maxY + margin)
            }
            if rect.minY >= size.height * 0.7 {
                result.bottomExtra = max(result.bottomExtra, (size.height - rect.minY) + margin)
            }
            if rect.maxX <= size.width * 0.3 {
                result.leadingExtra = max(result.leadingExtra, rect.maxX + margin)
            }
            if rect.minX >= size.width * 0.7 {
                result.trailingExtra = max(result.trailingExtra, (size.width - rect.minX) + margin)
            }
        }
        #endif

        return result
    }
}
