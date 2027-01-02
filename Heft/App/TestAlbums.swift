#if DEBUG
import Foundation
import Photos

/// Makes albums for the UI tests, which cannot make them from outside the app. Not in release builds.
enum TestAlbums {
    /// A simulator has no iCloud, so ordinary albums can take the place of shared ones.
    static var standInForShared: Bool { UserDefaults.standard.bool(forKey: "AlbumsStandInForShared") }
    /// Then iOS seems to refuse every change to the album with this title.
    static let locked = "Single"

    static func makeIfAsked() {
        guard UserDefaults.standard.bool(forKey: "MakeTestAlbums"),
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        guard !(0..<existing.count).contains(where: { existing.object(at: $0).localizedTitle == "Trip" }) else { return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets: PHFetchResult<PHAsset> = PHAsset.fetchAssets(with: .image, options: options)
        let albums: [(String, Range<Int>)] = [("Trip", 10..<16), ("Party", 14..<20), ("Single", 30..<31),
                                              ("Empty", 0..<0), ("Also Empty", 0..<0)]
        PHPhotoLibrary.shared().performChanges({
            for (title, members) in albums {
                let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                album.addAssets(members.map { assets.object(at: $0) } as NSArray)
            }
        }, completionHandler: nil)
    }
}
#endif
