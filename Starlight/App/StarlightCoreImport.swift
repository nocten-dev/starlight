@_exported import StarlightCore
import UIKit

extension AppModel {
    func boxArtImage(hostID: UUID, appID: Int) -> UIImage? {
        boxArtCGImage(hostID: hostID, appID: appID).map(UIImage.init(cgImage:))
    }
}
