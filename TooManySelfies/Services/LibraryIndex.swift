import Foundation
import Photos

struct AssetInfo {
    let id: String
    let date: Date
    let modified: TimeInterval
    let isVideo: Bool
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
    let burstIdentifier: String?
    /// In an iCloud Shared Library: deleting it removes it for every participant.
    let isShared: Bool
}

/// A snapshot of the photo library: every photo/video, plus "bursts" —
/// runs of photos where each was taken within `burstGap` seconds of the previous one.
/// Only photos in bursts can be "similar", so only they get analyzed. The tighter
/// "time between shots" setting is applied later, when grouping.
struct LibraryIndex: @unchecked Sendable {
    var infos: [AssetInfo] = []          // oldest first
    var info: [String: AssetInfo] = [:]
    var position: [String: Int] = [:]    // index into `infos`: chronological, with a stable tie-break
    var assets: [String: PHAsset] = [:]
    var bursts: [[String]] = []          // oldest first, each burst oldest first

    static let burstGap: TimeInterval = 60
    static let empty = LibraryIndex()

    static func build() -> LibraryIndex {
        let options = PHFetchOptions()
        // Without this, a library-wide fetch silently returns only `typeUserLibrary`
        // assets and leaves out everything in an iCloud Shared Library.
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.predicate = NSPredicate(
            format: "mediaType == %d || mediaType == %d",
            PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
        )
        let result = PHAsset.fetchAssets(with: options)

        var index = LibraryIndex()
        index.infos.reserveCapacity(result.count)
        index.info.reserveCapacity(result.count)
        index.assets.reserveCapacity(result.count)
        index.position.reserveCapacity(result.count)

        result.enumerateObjects { asset, _, _ in
            let info = AssetInfo(
                id: asset.localIdentifier,
                date: asset.creationDate ?? .distantPast,
                modified: (asset.modificationDate ?? asset.creationDate ?? .distantPast).timeIntervalSince1970,
                isVideo: asset.mediaType == .video,
                duration: asset.duration,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                burstIdentifier: asset.burstIdentifier,
                isShared: asset.sourceType.contains(.typeCloudShared)
            )
            index.position[info.id] = index.infos.count
            index.infos.append(info)
            index.info[info.id] = info
            index.assets[info.id] = asset
        }

        var current: [String] = []
        var lastDate: Date?
        for info in index.infos where !info.isVideo && info.date != .distantPast {
            if let lastDate, info.date.timeIntervalSince(lastDate) <= burstGap {
                current.append(info.id)
            } else {
                if current.count > 1 { index.bursts.append(current) }
                current = [info.id]
            }
            lastDate = info.date
        }
        if current.count > 1 { index.bursts.append(current) }

        return index
    }
}
