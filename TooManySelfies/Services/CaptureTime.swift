import AVFoundation
import ImageIO
import Observation
import Photos

/// The time zone a photo or video was taken in, so times read as they do in Photos: the
/// local time where it was taken, not the time on this iPhone now.
///
/// PhotoKit gives the moment, not the zone, so it's worked out per item, for items on
/// screen, from the first of:
/// 1. the offset recorded in the file (EXIF for photos, the QuickTime creation date for
///    videos), read from the header of the original when it's on the device;
/// 2. the time zone of the item's location, from the place-name lookup (`PlaceNames`),
///    for items only in iCloud or files without an offset;
/// 3. this iPhone's time zone.
@MainActor
@Observable
final class CaptureTime {
    static let shared = CaptureTime()

    /// Zones read from files, by asset id.
    private var fromFile: [String: TimeZone] = [:]
    @ObservationIgnored private var tried: Set<String> = []

    /// The zone to show this item's time in. Falls back as it can until `load` has run.
    func zone(for asset: PHAsset?) -> TimeZone {
        guard let asset else { return .current }
        if let zone = fromFile[asset.localIdentifier] { return zone }
        if let location = asset.location, let zone = PlaceNames.shared.cachedTimeZone(for: location) { return zone }
        return .current
    }

    /// Reads the recorded offset of each item not tried yet, one at a time.
    func load(_ assets: [PHAsset]) async {
        for asset in assets where !tried.contains(asset.localIdentifier) {
            tried.insert(asset.localIdentifier)
            if let zone = await Self.recordedZone(asset) { fromFile[asset.localIdentifier] = zone }
            if Task.isCancelled { return }
        }
    }

    // MARK: - From the file

    nonisolated private static func recordedZone(_ asset: PHAsset) async -> TimeZone? {
        asset.mediaType == .video ? await videoZone(asset) : await photoZone(asset)
    }

    /// EXIF's "offset time" of the original, read from the file's header. On-device only.
    nonisolated private static func photoZone(_ asset: PHAsset) async -> TimeZone? {
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = false
        let gate = ResumeOnce<URL?>(fallback: nil)
        let url: URL? = await withCheckedContinuation { continuation in
            gate.hold(continuation)
            let requestID = asset.requestContentEditingInput(with: options) { input, _ in
                gate.finish(input?.fullSizeImageURL)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if gate.finish(nil) { asset.cancelContentEditingInputRequest(requestID) }
            }
        }
        guard let url,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] else { return nil }
        let offset = (exif[kCGImagePropertyExifOffsetTimeOriginal] ?? exif[kCGImagePropertyExifOffsetTime]) as? String
        return offset.flatMap(zone(fromOffset:))
    }

    /// The QuickTime creation date ("2024-08-29T06:05:59-0700") carries its offset. On-device only.
    nonisolated private static func videoZone(_ asset: PHAsset) async -> TimeZone? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.version = .original
        let gate = ResumeOnce<AVAsset?>(fallback: nil)
        let video: AVAsset? = await withCheckedContinuation { continuation in
            gate.hold(continuation)
            let requestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, _ in
                gate.finish(video)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if gate.finish(nil) { PHImageManager.default().cancelImageRequest(requestID) }
            }
        }
        guard let video,
              let item = try? await video.load(.creationDate),
              let text = try? await item.load(.stringValue) else { return nil }
        return zone(fromOffset: text)
    }

    /// "+09:00", "-0700", a date ending in either, or "Z". Nil if there's no offset in it.
    nonisolated static func zone(fromOffset text: String) -> TimeZone? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("Z") { return TimeZone(secondsFromGMT: 0) }
        guard let match = trimmed.firstMatch(of: #/([+-])(\d{2}):?(\d{2})$/#),
              let hours = Int(match.2), let minutes = Int(match.3) else { return nil }
        let seconds = (hours * 3600 + minutes * 60) * (match.1 == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}

extension Date {
    /// Formatted in the given time zone rather than this iPhone's.
    func formatted(_ style: Date.FormatStyle, in zone: TimeZone) -> String {
        var style = style
        style.timeZone = zone
        return formatted(style)
    }

    func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle, in zone: TimeZone) -> String {
        formatted(Date.FormatStyle(date: date, time: time, timeZone: zone))
    }
}
