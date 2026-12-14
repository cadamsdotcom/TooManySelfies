import AVFoundation
import ImageIO
import Photos
import UIKit

/// A continuation that several callers may try to finish (the Photos callback,
/// a timeout, task cancellation). The first one wins; the rest are no-ops.
/// Resuming a checked continuation twice crashes, so this can't be left to chance.
final class ResumeOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var finished = false
    private let fallback: Value

    init(fallback: Value) { self.fallback = fallback }

    func hold(_ continuation: CheckedContinuation<Value, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            continuation.resume(returning: fallback)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    @discardableResult
    func finish(_ value: Value) -> Bool {
        lock.lock()
        let waiting = continuation
        let first = !finished
        continuation = nil
        finished = true
        lock.unlock()
        waiting?.resume(returning: value)
        return first
    }
}

/// Mutable holder shared with a Photos callback.
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

enum AnalysisImage {
    case image(CGImage, CGImagePropertyOrientation)
    case needsICloud
    case failed
}

enum ImageLoader {
    static let manager = PHCachingImageManager()

    /// Long edge of the image handed to Vision.
    static let analysisPixels: CGFloat = 448

    /// Loads one image for display. Allows iCloud so previews still show.
    static func image(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill
    ) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await image(for: asset, targetSize: targetSize, contentMode: contentMode, options: options)
    }

    /// Loads one image with the given options; nil if there's none to be had.
    static func image(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode,
        options: PHImageRequestOptions
    ) async -> UIImage? {
        await request(asset, targetSize: targetSize, contentMode: contentMode, options: options, timeout: 60).image
    }

    /// An image for Vision analysis.
    ///
    /// Tries the device first: even with "Optimize iPhone Storage" on, Photos keeps a
    /// smaller copy of every photo locally, and Vision only needs ~448 px. With network
    /// access off, `.highQualityFormat` returns nothing for an iCloud-only photo, so we use
    /// `.opportunistic` and keep the best copy we were given.
    ///
    /// With `allowNetwork`, photos with no usable local copy are downloaded from iCloud.
    static func analysisImage(
        for asset: PHAsset,
        allowNetwork: Bool,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async -> AnalysisImage {
        let size = CGSize(width: analysisPixels, height: analysisPixels)

        let local = PHImageRequestOptions()
        local.isNetworkAccessAllowed = false
        local.deliveryMode = .opportunistic
        local.resizeMode = .fast
        let first = await request(asset, targetSize: size, contentMode: .aspectFit, options: local, timeout: 20)
        if let usable = usable(first.image) { return usable }
        if Task.isCancelled { return .failed }

        let looksICloud = first.inCloud || first.image == nil
        guard allowNetwork else { return looksICloud ? .needsICloud : .failed }

        let remote = PHImageRequestOptions()
        remote.isNetworkAccessAllowed = true
        remote.deliveryMode = .highQualityFormat
        remote.resizeMode = .fast
        if let progress {
            remote.progressHandler = { value, _, _, _ in progress(value) }
        }
        let second = await request(asset, targetSize: size, contentMode: .aspectFit, options: remote, timeout: 120)
        return usable(second.image) ?? .failed
    }

    /// Rejects tiny placeholders: a fingerprint made from a 100 px thumbnail isn't
    /// comparable with real ones, and once cached it would never be redone.
    private static func usable(_ image: UIImage?) -> AnalysisImage? {
        guard let image, let cg = image.cgImage,
              CGFloat(max(cg.width, cg.height)) >= analysisPixels / 2 else { return nil }
        return .image(cg, CGImagePropertyOrientation(image.imageOrientation))
    }

    /// One Photos image request that always finishes: on the final callback, on a
    /// timeout (some requests never call back), or when the task is cancelled.
    private static func request(
        _ asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode,
        options: PHImageRequestOptions,
        timeout: TimeInterval
    ) async -> (image: UIImage?, inCloud: Bool) {
        let gate = ResumeOnce<(image: UIImage?, inCloud: Bool)>(fallback: (nil, false))
        let best = Box<UIImage?>(nil)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.hold(continuation)
                let requestID = manager.requestImage(
                    for: asset,
                    targetSize: targetSize,
                    contentMode: contentMode,
                    options: options
                ) { image, info in
                    if let image { best.value = image }
                    let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                    let cancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                    let failed = info?[PHImageErrorKey] != nil
                    let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                    guard !degraded || cancelled || failed else { return }
                    // When the full version would need a download we didn't allow, the final
                    // callback has no image: hand back the best copy we were given.
                    gate.finish((image ?? best.value, inCloud))
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if gate.finish((best.value, false)) {
                        manager.cancelImageRequest(requestID)
                    }
                }
            }
        } onCancel: {
            gate.finish((nil, false))
        }
    }

    /// With `allowNetwork` false, returns nil for a video that isn't on the device.
    static func playerItem(for asset: PHAsset, allowNetwork: Bool = true) async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .automatic
        let gate = ResumeOnce<AVPlayerItem?>(fallback: nil)
        return await withCheckedContinuation { continuation in
            gate.hold(continuation)
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                gate.finish(item)
            }
        }
    }

    /// Bytes used by an asset. Positive = measured; negative = an estimate, used when
    /// Photos reports no size (common for iCloud-only originals).
    /// `fileSize` isn't documented API but is widely used; fine for a personal app.
    static func measuredOrEstimatedSize(of asset: PHAsset) -> Int64 {
        let measured = PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { sum, resource in
            sum + ((resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
        if measured > 0 { return measured }
        return -max(1, estimatedSize(of: asset))
    }

    /// Rough size from dimensions (and duration for videos).
    static func estimatedSize(of asset: PHAsset) -> Int64 {
        let megapixels = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
        if asset.mediaType == .video {
            let megabitsPerSecond = min(48, max(2.4, megapixels * 4.2))
            return Int64(megabitsPerSecond * 1_000_000 / 8 * asset.duration)
        }
        return Int64(max(0.8, megapixels * 0.55) * 1_000_000)
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

enum Format {
    static func bytes(_ count: Int64, estimated: Bool = false) -> String {
        // "~" everywhere a size is approximate: estimates here, projections on Home.
        (estimated ? "~" : "") + ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func number(_ n: Int) -> String {
        n.formatted()
    }

    static func plural(_ n: Int, _ word: String) -> String {
        "\(n.formatted()) \(word)\(n == 1 ? "" : "s")"
    }

    /// For words that don't just take an "s": "1 copy", "3 copies".
    static func plural(_ n: Int, _ singular: String, _ plural: String) -> String {
        "\(n.formatted()) \(n == 1 ? singular : plural)"
    }

    static func eta(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "<1 min" }
        if minutes < 90 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Full-resolution photos for the photo pager, kept in memory so a page swiped away and
/// back (SwiftUI rebuilds pages as they scroll) shows the sharp image at once, and so the
/// next photo can be loaded before it's swiped to.
actor DisplayImages {
    static let shared = DisplayImages()

    private final class Entry {
        let image: UIImage
        /// What it was loaded for: good enough for any request no bigger than this.
        let target: CGSize
        init(image: UIImage, target: CGSize) {
            self.image = image
            self.target = target
        }
    }

    /// About 150 MB: 8–10 photos at screen size. NSCache drops them under memory pressure.
    private nonisolated(unsafe) let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()
    private var loading: [String: Task<UIImage?, Never>] = [:]

    /// An edit changes the picture, so it's part of the key.
    private nonisolated static func key(_ asset: PHAsset) -> String {
        "\(asset.localIdentifier)@\(asset.modificationDate?.timeIntervalSince1970 ?? 0)"
    }

    /// The sharp image if it's already here.
    nonisolated func cached(_ asset: PHAsset, targetSize: CGSize) -> UIImage? {
        guard let entry = cache.object(forKey: Self.key(asset) as NSString),
              entry.target.width >= targetSize.width * 0.9,
              entry.target.height >= targetSize.height * 0.9 else { return nil }
        return entry.image
    }

    /// The sharp image, loading it if need be. Two requests for one photo share one load.
    func image(for asset: PHAsset, targetSize: CGSize) async -> UIImage? {
        if let ready = cached(asset, targetSize: targetSize) { return ready }
        let key = Self.key(asset)
        if let running = loading[key] { return await running.value }
        let task = Task<UIImage?, Never> {
            await ImageLoader.image(for: asset, targetSize: targetSize, contentMode: .aspectFit)
        }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image, let cg = image.cgImage {
            cache.setObject(
                Entry(image: image, target: targetSize), forKey: key as NSString,
                cost: cg.bytesPerRow * cg.height
            )
        }
        return image
    }

    /// Starts loading photos about to be swiped to; returns straight away.
    nonisolated func prefetch(_ assets: [PHAsset], targetSize: CGSize) {
        for asset in assets where cached(asset, targetSize: targetSize) == nil {
            Task { _ = await self.image(for: asset, targetSize: targetSize) }
        }
    }
}
