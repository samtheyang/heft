import Foundation
import Photos

extension MediaCategory {
    /// The first case that fits, in the order the cases are declared.
    init(of asset: PHAsset, isSelfie: Bool) {
        let traits = asset.mediaSubtypes
        let category = Self.allCases.first { category in
            switch category {
            case .screenshot: return traits.contains(.photoScreenshot)
            case .screenRecording: return traits.contains(.screenRecording)
            case .slowMotion: return traits.contains(.videoHighFrameRate)
            case .timelapse: return traits.contains(.videoTimelapse)
            case .cinematic: return traits.contains(.videoCinematic)
            case .panorama: return traits.contains(.photoPanorama)
            case .animated: return asset.playbackStyle == .imageAnimated
            case .burst: return asset.representsBurst
            case .selfie: return isSelfie
            case .portrait: return traits.contains(.photoDepthEffect)
            case .livePhoto: return traits.contains(.photoLive)
            case .video: return asset.mediaType == .video
            case .photo: return true
            }
        }
        self = category ?? .photo
    }

    /// Ids of every selfie. iOS says so only by putting them in an album, never on the asset.
    static func selfies() -> Set<String> {
        var ids = Set<String>()
        PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSelfPortraits, options: nil)
            .enumerateObjects { album, _, _ in
                PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { asset, _, _ in
                    ids.insert(asset.nativeID)
                }
            }
        return ids
    }
}

private extension PHAssetMediaSubtype {
    /// `videoScreenRecording`, which works since iOS 13 but has a name only in the iOS 26 SDK.
    /// Its value lets the app build with older ones.
    static let screenRecording = PHAssetMediaSubtype(rawValue: 1 << 19)
}

extension PHObject {
    /// Ids are compared and hashed a lot. A native string does both much faster than a bridged one.
    var nativeID: String {
        var id: String = localIdentifier
        id.makeContiguousUTF8()
        return id
    }
}
