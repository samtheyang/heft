import Photos
import UIKit

/// Opens the Photos app on one item. Apple has never published how. These are the links that parts of iOS itself use
/// for it, and Photos reads them the same way from any app.
enum PhotosLink {
    static func url(for asset: PHAsset) -> URL? {
        var link = URLComponents()
        link.scheme = "photos-navigation"
        link.host = "asset"
        link.queryItems = [
            // A local identifier is this and some more behind a slash.
            URLQueryItem(name: "uuid", value: asset.nativeID.components(separatedBy: "/")[0]),
            // Without the album that it is in, Photos opens and stays where it was.
            URLQueryItem(name: "albumname", value: "camera-roll"),
            URLQueryItem(name: "oneUp", value: "1"),
        ]
        return link.url
    }
}
