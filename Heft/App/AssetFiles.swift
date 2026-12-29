import Foundation
import ObjectiveC
import Photos

/// The files behind an asset.
enum AssetFiles {
    /// Bytes across all of the asset's files. Nil when none report a size. Never downloads.
    static func bytes(of asset: PHAsset) -> Int64? {
        let sizes: [Int64] = PHAssetResource.assetResources(for: asset).compactMap { fileBytes($0) }
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }

    /// `dataSize` is public from iOS 27. Older systems only have the undocumented `fileSize`.
    /// Both go through KVC, so the app also builds with an SDK that has neither.
    static func fileBytes(_ file: PHAssetResource) -> Int64? {
        for key in readableKeys(of: file) {
            if let size = file.value(forKey: key) as? NSNumber, size.int64Value > 0 { return size.int64Value }
        }
        return nil
    }

    /// The file to hand to other apps: the edited version when there is one, else the original.
    static func current(of asset: PHAsset) -> (file: PHAssetResource, name: String)? {
        let files: [PHAssetResource] = PHAssetResource.assetResources(for: asset)
        let types: (edited: PHAssetResourceType, original: PHAssetResourceType) =
            asset.mediaType == .video ? (.fullSizeVideo, .video) : (.fullSizePhoto, .photo)
        let edited = files.first { $0.type == types.edited }
        let original = files.first { $0.type == types.original }
        guard let file = edited ?? original ?? files.first else { return nil }
        // Photos calls every edited file "FullSizeRender", so borrow the original's name.
        let stem = ((original ?? file).originalFilename as NSString).deletingPathExtension
        let kind = (file.originalFilename as NSString).pathExtension
        return (file, kind.isEmpty ? stem : stem + "." + kind)
    }

    private static let lock = NSLock()
    private static var keysByClass: [ObjectIdentifier: [String]] = [:]

    /// An undefined key raises an Objective-C exception that Swift cannot catch, so this looks for
    /// everything KVC would accept before any read. The answer is kept per class.
    private static func readableKeys(of file: PHAssetResource) -> [String] {
        let owner: AnyClass = type(of: file)
        lock.lock()
        defer { lock.unlock() }
        if let known = keysByClass[ObjectIdentifier(owner)] { return known }
        let keys = ["dataSize", "fileSize"].filter { (key: String) -> Bool in
            let capital = key.prefix(1).uppercased() + key.dropFirst()
            let getters: [String] = ["get" + capital, key, "is" + capital, "_" + key]
            let ivars: [String] = ["_" + key, "_is" + capital, key, "is" + capital]
            return getters.contains { file.responds(to: NSSelectorFromString($0)) }
                || (type(of: file).accessInstanceVariablesDirectly
                    && ivars.contains { class_getInstanceVariable(owner, $0) != nil })
        }
        keysByClass[ObjectIdentifier(owner)] = keys
        return keys
    }
}

/// The dictionary Photos sends beside each result.
struct ResultInfo {
    let isDegraded: Bool
    let isInCloud: Bool
    let isCancelled: Bool
    let error: Error?

    init(_ info: [AnyHashable: Any]?) {
        func flag(_ key: String) -> Bool { (info?[key] as? NSNumber)?.boolValue ?? false }
        isDegraded = flag(PHImageResultIsDegradedKey)
        isInCloud = flag(PHImageResultIsInCloudKey)
        isCancelled = flag(PHImageCancelledKey)
        error = info?[PHImageErrorKey] as? Error
    }
}

/// A reason a person can act on. Photos' own messages are mostly bare error codes.
func reason(for error: Error?) -> String {
    guard let error = error else { return "Photos could not open this item." }
    let raw = error as NSError
    if raw.domain == NSURLErrorDomain { return "No connection to iCloud." }
    if let code = (error as? PHPhotosError)?.code {
        switch code {
        case .networkAccessRequired, .networkError: return "No connection to iCloud."
        case .notEnoughSpace: return "There is not enough free space."
        default: break
        }
    }
    if raw.domain.contains("Cloud") || raw.domain.hasPrefix("CK") { return "iCloud could not send this item." }
    return raw.localizedDescription
}
