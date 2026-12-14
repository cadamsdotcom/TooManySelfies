import CoreGraphics
import Photos
import CoreML
import Vision

struct PhotoAnalysis {
    var featurePrint: [Float]   // L2-normalized
    var faceQuality: Float?
    var eyesClosed: Bool
    var sharpness: Float
    var aesthetics: Float?
    var isUtility: Bool
    /// A tiny upright grayscale copy, for telling copies of a photo apart from look-alikes.
    var pixels: [UInt8]?
}

enum AnalysisOutcome {
    case analyzed(PhotoAnalysis)
    case needsICloud
    case failed

    var analysis: PhotoAnalysis? {
        if case .analyzed(let a) = self { return a }
        return nil
    }
}

/// Vision's `perform` blocks its caller while it waits on internal work. Called
/// straight from Swift concurrency, a few analyses can park every cooperative
/// thread inside Vision and the scan stalls with no error. So Vision runs here,
/// on a queue of its own.
private let visionQueue = DispatchQueue(label: "toomanyselfies.vision", qos: .userInitiated, attributes: .concurrent)

/// On-device analysis with Apple's Vision framework.
enum PhotoAnalyzer {
    /// Vision saturates the Neural Engine with few concurrent requests.
    static let maxConcurrent = 4

    /// Feature prints from different revisions aren't comparable.
    static let featurePrintRevision = VNGenerateImageFeaturePrintRequest().revision

    /// Analyzes many photos, a few at a time. Result order matches input order.
    /// `onEach` is called as each photo finishes (for progress).
    static func analyzeMany(
        _ assets: [PHAsset?],
        allowNetwork: Bool = false,
        maxConcurrent: Int = PhotoAnalyzer.maxConcurrent,
        cpuOnly: Bool = false,
        onEach: (@Sendable (Int, AnalysisOutcome) async -> Void)? = nil
    ) async -> [AnalysisOutcome] {
        await withTaskGroup(of: (Int, AnalysisOutcome).self) { group in
            var results = [AnalysisOutcome](repeating: .failed, count: assets.count)
            var next = 0

            while next < min(maxConcurrent, assets.count) {
                let i = next
                let asset = assets[i]
                group.addTask {
                    guard let asset, !Task.isCancelled else { return (i, .failed) }
                    return (i, await analyze(asset, allowNetwork: allowNetwork, cpuOnly: cpuOnly))
                }
                next += 1
            }
            while let finished = await group.next() {
                results[finished.0] = finished.1
                if let onEach { await onEach(finished.0, finished.1) }
                if next < assets.count {
                    let i = next
                    let asset = assets[i]
                    group.addTask {
                        guard let asset, !Task.isCancelled else { return (i, .failed) }
                        return (i, await analyze(asset, allowNetwork: allowNetwork, cpuOnly: cpuOnly))
                    }
                    next += 1
                }
            }
            return results
        }
    }

    /// `cpuOnly`: for when the app is off screen, where iOS doesn't allow work on the GPU.
    static func analyze(_ asset: PHAsset, allowNetwork: Bool, cpuOnly: Bool = false) async -> AnalysisOutcome {
        let loaded = await ImageLoader.analysisImage(for: asset, allowNetwork: allowNetwork)
        guard case .image(let cgImage, let orientation) = loaded else {
            if case .needsICloud = loaded { return .needsICloud }
            return .failed
        }
        let visionResult: PhotoAnalysis? = await withCheckedContinuation { (continuation: CheckedContinuation<PhotoAnalysis?, Never>) in
            visionQueue.async {
                continuation.resume(returning: runVision(cgImage, orientation, cpuOnly: cpuOnly))
            }
        }
        guard var analysis = visionResult else { return .failed }

        do {
            var request = CalculateImageAestheticsScoresRequest()
            if cpuOnly, let cpu = MLComputeDevice.allComputeDevices.first(where: isCPU) {
                request.setComputeDevice(cpu, for: .main)
                request.setComputeDevice(cpu, for: .postProcessing)
            }
            let observation = try await request.perform(on: cgImage, orientation: orientation)
            analysis.aesthetics = observation.overallScore
            analysis.isUtility = observation.isUtility
        } catch {
            // Not fatal: aesthetics just won't contribute to the score.
        }
        return .analyzed(analysis)
    }

    /// The synchronous Vision work. Runs on `visionQueue`.
    private static func runVision(
        _ cgImage: CGImage, _ orientation: CGImagePropertyOrientation, cpuOnly: Bool
    ) -> PhotoAnalysis? {
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        let qualityRequest = VNDetectFaceCaptureQualityRequest()
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        if cpuOnly {
            for request in [featureRequest, qualityRequest, landmarksRequest] as [VNRequest] {
                guard let stages = try? request.supportedComputeStageDevices else { continue }
                for (stage, devices) in stages {
                    if let cpu = devices.first(where: isCPU) { request.setComputeDevice(cpu, for: stage) }
                }
            }
        }
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([featureRequest, qualityRequest, landmarksRequest])
        } catch {
            return nil
        }

        guard
            let featureObservation = featureRequest.results?.first,
            let vector = floats(from: featureObservation)
        else { return nil }

        let qualities = (qualityRequest.results ?? []).compactMap(\.faceCaptureQuality)
        let faceQuality: Float? = qualities.isEmpty ? nil : qualities.reduce(0, +) / Float(qualities.count)

        // Image size in "upright" pixels, for converting landmark coordinates.
        let sideways: [CGImagePropertyOrientation] = [.left, .leftMirrored, .right, .rightMirrored]
        let uprightSize = sideways.contains(orientation)
            ? CGSize(width: cgImage.height, height: cgImage.width)
            : CGSize(width: cgImage.width, height: cgImage.height)
        let closed = eyesClosed(in: landmarksRequest.results ?? [], imageSize: uprightSize)

        return PhotoAnalysis(
            featurePrint: vector,
            faceQuality: faceQuality,
            eyesClosed: closed,
            sharpness: sharpness(of: cgImage),
            aesthetics: nil,
            isUtility: false,
            pixels: thumbnail(of: cgImage, orientation: orientation)
        )
    }

    private static func isCPU(_ device: MLComputeDevice) -> Bool {
        if case .cpu = device { return true }
        return false
    }

    // MARK: - Feature prints

    static func floats(from observation: VNFeaturePrintObservation) -> [Float]? {
        let count = observation.elementCount
        let data = observation.data
        var vector: [Float]
        switch observation.elementType {
        case .float:
            vector = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count)) }
        case .double:
            vector = data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(count).map { Float($0) } }
        default:
            return nil
        }
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard norm > 0 else { return nil }
        for i in vector.indices { vector[i] /= norm }
        return vector
    }

    /// Euclidean distance between two normalized vectors: 0 (identical) ... 2.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 99 }
        var sum: Float = 0
        for i in a.indices {
            let d = a[i] - b[i]
            sum += d * d
        }
        return sum.squareRoot()
    }

    // MARK: - Eyes

    /// Heuristic: a reasonably large face whose eyes are both much flatter than wide.
    static func eyesClosed(in faces: [VNFaceObservation], imageSize: CGSize) -> Bool {
        for face in faces where face.boundingBox.height > 0.08 {
            guard let left = face.landmarks?.leftEye, let right = face.landmarks?.rightEye else { continue }
            let faceW = face.boundingBox.width * imageSize.width
            let faceH = face.boundingBox.height * imageSize.height
            let l = openness(left.normalizedPoints, faceW: faceW, faceH: faceH)
            let r = openness(right.normalizedPoints, faceW: faceW, faceH: faceH)
            if l < 0.16 && r < 0.16 { return true }
        }
        return false
    }

    /// Eye height / eye width, in pixels.
    static func openness(_ points: [CGPoint], faceW: CGFloat, faceH: CGFloat) -> CGFloat {
        guard points.count >= 4 else { return 1 }
        let xs = points.map { $0.x * faceW }
        let ys = points.map { $0.y * faceH }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return 1 }
        let width = maxX - minX
        guard width > 0 else { return 1 }
        return (maxY - minY) / width
    }

    // MARK: - Sharpness

    /// Variance of the Laplacian on a ≤256px grayscale copy. Higher = sharper.
    static func sharpness(of image: CGImage) -> Float {
        let maxSide = 256.0
        let scale = min(1, maxSide / Double(max(image.width, image.height)))
        let w = max(3, Int(Double(image.width) * scale))
        let h = max(3, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: w * h)

        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return 0 }

        var sum: Double = 0
        var sumSquares: Double = 0
        var n: Double = 0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let center = 4 * Int(pixels[i])
                let lap = center - Int(pixels[i - 1]) - Int(pixels[i + 1]) - Int(pixels[i - w]) - Int(pixels[i + w])
                let v = Double(lap)
                sum += v
                sumSquares += v * v
                n += 1
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n
        return Float(sumSquares / n - mean * mean)
    }

    // MARK: - Pixels

    /// Side of the grayscale copy compared to find duplicates.
    static let thumbnailSide = 32

    /// A `thumbnailSide`² grayscale copy, turned upright. Squashed to a square, so copies
    /// at different resolutions still line up pixel for pixel.
    static func thumbnail(of image: CGImage, orientation: CGImagePropertyOrientation) -> [UInt8]? {
        let n = thumbnailSide
        var stored = [UInt8](repeating: 0, count: n * n)
        let drew = stored.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: n,
                height: n,
                bitsPerComponent: 8,
                bytesPerRow: n,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drew else { return nil }

        // Turn the stored rows upright. Each case follows the EXIF meaning of the
        // orientation: which side of the picture the stored first row and column are.
        var upright = stored
        for r in 0..<n {
            for c in 0..<n {
                let (row, col): (Int, Int)
                switch orientation {
                case .up: (row, col) = (r, c)
                case .upMirrored: (row, col) = (r, n - 1 - c)
                case .down: (row, col) = (n - 1 - r, n - 1 - c)
                case .downMirrored: (row, col) = (n - 1 - r, c)
                case .leftMirrored: (row, col) = (c, r)
                case .right: (row, col) = (n - 1 - c, r)
                case .rightMirrored: (row, col) = (n - 1 - c, n - 1 - r)
                case .left: (row, col) = (c, n - 1 - r)
                @unknown default: (row, col) = (r, c)
                }
                upright[r * n + c] = stored[row * n + col]
            }
        }
        return upright
    }

    /// Mean absolute difference of two thumbnails: 0 (identical) ... 1.
    static func pixelDifference(_ a: [UInt8], _ b: [UInt8]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 99 }
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i]) - Int(b[i])) }
        return Float(sum) / Float(a.count * 255)
    }
}
