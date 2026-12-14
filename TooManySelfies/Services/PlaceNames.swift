import CoreLocation
import Photos

/// "Lisbon, Portugal" for a photo's location, via Apple's reverse geocoder. The same answer
/// gives the location's time zone, kept for `CaptureTime`.
///
/// The Photos app's own place names aren't available to apps, so we look up the
/// coordinates instead. Apple rate-limits geocoding, so lookups are made one at a
/// time, only for the group on screen, and cached per ~1 km cell.
@MainActor
final class PlaceNames {
    static let shared = PlaceNames()

    private var cache: [String: String] = [:]
    private var timeZones: [String: TimeZone] = [:]
    private var noResult: Set<String> = []
    private let geocoder = CLGeocoder()

    /// The place for the first photo (of `assets`) that has a location.
    func name(for assets: [PHAsset]) async -> String? {
        guard let location = assets.lazy.compactMap(\.location).first else { return nil }
        return await name(for: location)
    }

    /// The time zone of a location already looked up; nil if it hasn't been.
    func cachedTimeZone(for location: CLLocation) -> TimeZone? {
        timeZones[Self.key(location)]
    }

    private static func key(_ location: CLLocation) -> String {
        String(format: "%.2f,%.2f", location.coordinate.latitude, location.coordinate.longitude)
    }

    func name(for location: CLLocation) async -> String? {
        let key = Self.key(location)
        if let cached = cache[key] { return cached }
        if noResult.contains(key) { return nil }

        // CLGeocoder handles one request at a time: the newest group wins.
        if geocoder.isGeocoding { geocoder.cancelGeocode() }
        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(location)
            guard let placemark = placemarks.first else {
                noResult.insert(key)
                return nil
            }
            if let zone = placemark.timeZone { timeZones[key] = zone }
            let city = placemark.locality ?? placemark.subAdministrativeArea ?? placemark.administrativeArea
            let name = [city, placemark.country].compactMap { $0 }.joined(separator: ", ")
            guard !name.isEmpty else {
                noResult.insert(key)
                return nil
            }
            cache[key] = name
            return name
        } catch {
            // Offline, throttled or cancelled: try again next time.
            return nil
        }
    }
}
