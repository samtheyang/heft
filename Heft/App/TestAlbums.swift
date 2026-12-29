#if DEBUG
import Foundation
import os
import Photos

/// Makes albums for the UI tests, which cannot make them from outside the app. Not in release builds.
enum TestAlbums {
    static func makeIfAsked() {
        guard UserDefaults.standard.bool(forKey: "MakeTestAlbums"),
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
              PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).count == 0 else { return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets: PHFetchResult<PHAsset> = PHAsset.fetchAssets(with: .image, options: options)
        let albums: [(String, Range<Int>)] = [("Trip", 10..<16), ("Party", 14..<20), ("Secret", 30..<31),
                                              ("Empty", 0..<0), ("Also Empty", 0..<0)]
        PHPhotoLibrary.shared().performChanges({
            for (title, members) in albums {
                let album = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                album.addAssets(members.map { assets.object(at: $0) } as NSArray)
            }
        }, completionHandler: { _, _ in
            // "Secret" then holds one hidden photo, which looks like nothing to an app.
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest(for: assets.object(at: 30)).isHidden = true
            }, completionHandler: { success, error in
                Logger(subsystem: "app.heft.photos", category: "tests")
                    .notice("Hiding: \(success, privacy: .public) \(String(describing: error), privacy: .public)")
            })
        })
    }
}
#endif
