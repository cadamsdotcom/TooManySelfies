import CryptoKit
import Foundation
import ImageIO
import Photos
import UIKit

/// What checking one pair of possible copies found.
enum CopyVerdict: String, Codable {
    case identical, different
    /// An original the check needs is only in iCloud. Home's Download finishes it.
    case needsICloud
}

/// One checked pair, saved so it's only ever checked once.
struct CopyCheck: Codable {
    let a: String
    let b: String
    var verdict: CopyVerdict
}

/// Finds copies of photos and videos, in cheap steps that each rule out most of what's left
/// before the next, more expensive one:
///
/// 1. Taken within a second of each other, the same kind and size (videos: the same length
///    and the same measured file size). From the library index: costs nothing.
/// 2. Photos: Photos' own small previews match. Videos skip this.
/// 3. Photos: identical pixel for pixel at full resolution. Videos: identical bytes.
///
/// Copies made with Photos' Duplicate keep their capture date, so step 1 finds them. Copies
/// re-saved, resized or re-encoded aren't identical, so they aren't found.
enum DuplicateFinder {
    /// Max seconds between two items' capture dates for them to be possible copies.
    static let window: TimeInterval = 1
    /// Side of the previews compared in step 2.
    static let previewSide = 64
    /// Mean difference (0...1) of two previews at or under which the pair goes on to step 3:
    /// about 2.5 of 255 levels. Previews are rendered from Photos' compressed caches, so
    /// true copies can differ slightly here; step 3 makes the final call.
    static let previewThreshold: Float = 0.01

    /// Identifies a pair as it is now: an edit to either item means checking it again.
    static func key(_ a: AssetInfo, _ b: AssetInfo) -> String {
        "\(a.id)@\(a.modified)|\(b.id)@\(b.modified)"
    }

    /// Step 1: pairs that might be copies, earlier item first.
    static func candidates(index: LibraryIndex, sizes: [String: Int64]) -> [(AssetInfo, AssetInfo)] {
        let infos = index.infos.filter { $0.date != .distantPast }
        var pairs: [(AssetInfo, AssetInfo)] = []
        for i in infos.indices {
            let a = infos[i]
            var j = i + 1
            while j < infos.count, infos[j].date.timeIntervalSince(a.date) <= window {
                let b = infos[j]
                j += 1
                guard a.isVideo == b.isVideo,
                      a.pixelWidth == b.pixelWidth, a.pixelHeight == b.pixelHeight else { continue }
                if a.isVideo {
                    // Estimated sizes (stored negative) can match by chance: only measured ones count.
                    guard a.duration == b.duration,
                          let sizeA = sizes[a.id], let sizeB = sizes[b.id], sizeA > 0, sizeA == sizeB
                    else { continue }
                }
                pairs.append((a, b))
            }
        }
        return pairs
    }

    /// Steps 2 and 3 for one pair. Without `allowNetwork`, only what's on the device is used.
    /// nil: it couldn't be settled this time (a load failed or timed out), so it's tried again.
    static func check(_ a: PHAsset, _ b: PHAsset, allowNetwork: Bool) async -> CopyVerdict? {
        if a.mediaType == .video {
            return await identicalFiles(a, b, allowNetwork: allowNetwork)
        }
        guard a.mediaSubtypes.contains(.photoLive) == b.mediaSubtypes.contains(.photoLive) else { return .different }
        // A preview that can't be had says nothing either way: leave it to the full check.
        if let previewA = await preview(a), let previewB = await preview(b),
           difference(previewA, previewB) > previewThreshold {
            return .different
        }
        if Task.isCancelled { return nil }
        return await identicalPixels(a, b, allowNetwork: allowNetwork)
    }

    // MARK: - Step 2: previews

    /// Photos' preview at exactly `previewSide`², as RGBA bytes. On-device only.
    private static func preview(_ asset: PHAsset) async -> [UInt8]? {
        let side = CGFloat(previewSide)
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        guard let image = await ImageLoader.image(
            for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options
        ), let cg = image.cgImage else { return nil }
        // Both are the same size (step 1), so drawn into the square they line up exactly.
        let n = previewSide
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return drew ? pixels : nil
    }

    /// Mean absolute difference of two previews' colour channels: 0 (identical) ... 1.
    private static func difference(_ x: [UInt8], _ y: [UInt8]) -> Float {
        guard x.count == y.count, !x.isEmpty else { return 1 }
        var sum = 0
        var channels = 0
        for i in x.indices where i % 4 != 3 {
            sum += abs(Int(x[i]) - Int(y[i]))
            channels += 1
        }
        return Float(sum) / Float(channels * 255)
    }

    // MARK: - Step 3: photos, pixel for pixel

    /// The same pixel for pixel, as they are now (with any edits), at full resolution.
    /// Identical files are settled without decoding; otherwise both are decoded and compared.
    /// Different formats (HEIC and JPEG) don't decode the same, so they aren't identical.
    private static func identicalPixels(_ a: PHAsset, _ b: PHAsset, allowNetwork: Bool) async -> CopyVerdict? {
        let loadedA = await fullSizeData(a, allowNetwork: allowNetwork)
        guard case .data(let first, let orientationA) = loadedA else { return loadedA.verdictIfMissing }
        let loadedB = await fullSizeData(b, allowNetwork: allowNetwork)
        guard case .data(let other, let orientationB) = loadedB else { return loadedB.verdictIfMissing }
        guard orientationA == orientationB else { return .different }
        if first == other { return .identical }
        let same = await Task.detached(priority: .utility) { samePixels(first, other) }.value
        return same ? .identical : .different
    }

    private enum Loaded {
        case data(Data, CGImagePropertyOrientation)
        case inICloud
        case failed

        /// Only in iCloud: wait for Download. Failed: try again next time.
        var verdictIfMissing: CopyVerdict? { if case .inICloud = self { return .needsICloud } else { return nil } }
    }

    /// The photo's file as it is now (edits applied).
    private static func fullSizeData(_ asset: PHAsset, allowNetwork: Bool) async -> Loaded {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .highQualityFormat
        options.version = .current
        let gate = ResumeOnce<Loaded>(fallback: .failed)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.hold(continuation)
                let requestID = PHImageManager.default().requestImageDataAndOrientation(
                    for: asset, options: options
                ) { data, _, orientation, info in
                    if let data {
                        gate.finish(.data(data, orientation))
                    } else {
                        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                        gate.finish(inCloud ? .inICloud : .failed)
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + (allowNetwork ? 300 : 30)) {
                    if gate.finish(.failed) { PHImageManager.default().cancelImageRequest(requestID) }
                }
            }
        } onCancel: {
            gate.finish(.failed)
        }
    }

    /// Decodes both and compares the decoded bytes. Same size and layout, or not the same.
    private static func samePixels(_ x: Data, _ y: Data) -> Bool {
        autoreleasepool {
            let decode = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let sourceX = CGImageSourceCreateWithData(x as CFData, nil),
                  let sourceY = CGImageSourceCreateWithData(y as CFData, nil),
                  let imageX = CGImageSourceCreateImageAtIndex(sourceX, 0, decode),
                  let imageY = CGImageSourceCreateImageAtIndex(sourceY, 0, decode),
                  imageX.width == imageY.width, imageX.height == imageY.height,
                  imageX.bitsPerComponent == imageY.bitsPerComponent,
                  imageX.bitsPerPixel == imageY.bitsPerPixel,
                  imageX.bytesPerRow == imageY.bytesPerRow,
                  imageX.bitmapInfo == imageY.bitmapInfo,
                  let pixelsX = imageX.dataProvider?.data,
                  let pixelsY = imageY.dataProvider?.data
            else { return false }
            return CFEqual(pixelsX, pixelsY)
        }
    }

    // MARK: - Step 3: videos, byte for byte

    /// Every file Photos keeps for the two items (the video, and any edit) is byte-identical.
    /// Files are read in chunks into a SHA-256 digest, so memory stays small however large
    /// the video.
    private static func identicalFiles(_ a: PHAsset, _ b: PHAsset, allowNetwork: Bool) async -> CopyVerdict? {
        let resourcesA = PHAssetResource.assetResources(for: a)
        let resourcesB = PHAssetResource.assetResources(for: b)
        guard resourcesA.map(\.type.rawValue).sorted() == resourcesB.map(\.type.rawValue).sorted() else {
            return .different
        }
        for x in resourcesA {
            guard let y = resourcesB.first(where: { $0.type == x.type }) else { return .different }
            // Measured sizes, where Photos gives them: a free first check.
            if let sizeX = x.value(forKey: "fileSize") as? NSNumber,
               let sizeY = y.value(forKey: "fileSize") as? NSNumber, sizeX != sizeY {
                return .different
            }
            let digestX = await digest(x, allowNetwork: allowNetwork)
            guard case .digest(let first) = digestX else { return digestX.verdictIfMissing }
            let digestY = await digest(y, allowNetwork: allowNetwork)
            guard case .digest(let second) = digestY else { return digestY.verdictIfMissing }
            if first != second { return .different }
        }
        return .identical
    }

    private enum Hashed {
        case digest(SHA256.Digest)
        case inICloud
        case failed

        /// Only in iCloud: wait for Download. Failed: try again next time.
        var verdictIfMissing: CopyVerdict? { if case .inICloud = self { return .needsICloud } else { return nil } }
    }

    private static func digest(_ resource: PHAssetResource, allowNetwork: Bool) async -> Hashed {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        let hasher = Box(SHA256())
        let gate = ResumeOnce<Hashed>(fallback: .failed)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                gate.hold(continuation)
                let requestID = PHAssetResourceManager.default().requestData(
                    for: resource, options: options,
                    dataReceivedHandler: { chunk in hasher.value.update(data: chunk) },
                    completionHandler: { error in
                        if let error {
                            // Not allowed to download, and not on the device.
                            let local = (error as NSError).domain == PHPhotosErrorDomain
                                && (error as NSError).code == PHPhotosError.Code.networkAccessRequired.rawValue
                            gate.finish(local ? .inICloud : .failed)
                        } else {
                            gate.finish(.digest(hasher.value.finalize()))
                        }
                    }
                )
                if !allowNetwork {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 120) {
                        if gate.finish(.failed) { PHAssetResourceManager.default().cancelDataRequest(requestID) }
                    }
                }
            }
        } onCancel: {
            gate.finish(.failed)
        }
    }
}
