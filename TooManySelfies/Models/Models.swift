import Foundation

/// What the scanner learned about one photo that sits in a "burst"
/// (photos taken within a minute of each other).
struct PhotoRecord: Codable {
    /// The photo just before this one in its burst when it was analyzed.
    /// If the burst changes (photos added/removed), the burst is re-analyzed.
    var previousID: String?
    /// Visual distances (0 = identical ... ~1.4) to the previous photos in the burst:
    /// `neighbors[0]` is the photo just before, `neighbors[1]` the one before that, etc.
    var neighbors: [Float]
    /// Mean Vision face-capture quality (0...1); nil when no faces were found.
    var faceQuality: Float?
    var eyesClosed: Bool
    /// Laplacian variance of a 1024 px grayscale copy: higher = sharper.
    var sharpness: Float
    /// Vision aesthetics score (-1...1).
    var aesthetics: Float?
    var isUtility: Bool
    /// No usable copy on the device: the photo lives only in iCloud.
    var needsICloud: Bool = false
    /// Couldn't be analyzed for another reason.
    var failed: Bool = false
    /// The asset's modification date when analyzed: an edit invalidates the record.
    var modified: TimeInterval
    /// `PhotoAnalyzer.recordRevision` when analyzed: an iOS update can change the feature
    /// print, and a change to the analysis can change the scores. Either means redoing it.
    var revision: Int
}

/// The parts of a photo's score when picking the "Best" of a group. Highest total wins.
struct ScoreBreakdown {
    static let faceWeight: Float = 1.5
    static let eyesClosedPenalty: Float = 1
    static let sharpnessWeight: Float = 0.6
    static let unavailablePenalty: Float = 5
    static let unanalyzedScore: Float = -10

    var analyzed = true
    /// Vision aesthetics score (-1...1), when available.
    var look: Float?
    /// Mean face-capture quality (0...1); nil when no faces were found.
    var faceQuality: Float?
    var eyesClosed = false
    /// Sharpness as a fraction of the group's sharpest photo (0...1).
    var relativeSharpness: Float?
    /// Couldn't be analyzed properly (only in iCloud, or failed).
    var unavailable = false

    var lookPoints: Float { look ?? 0 }
    var facePoints: Float { (faceQuality ?? 0) * Self.faceWeight }
    var eyesPoints: Float { eyesClosed ? -Self.eyesClosedPenalty : 0 }
    var sharpnessPoints: Float { (relativeSharpness ?? 0) * Self.sharpnessWeight }
    var unavailablePoints: Float { unavailable ? -Self.unavailablePenalty : 0 }
    var total: Float {
        analyzed ? lookPoints + facePoints + eyesPoints + sharpnessPoints + unavailablePoints : Self.unanalyzedScore
    }
}

/// Worked out from `AppState.reviewed` and `AppState.kept` each time; never stored.
enum GroupStatus {
    case toReview
    /// Reviewed, with every photo kept: nothing to delete.
    case kept
    /// Reviewed, with photos marked for deletion.
    case done
}

/// Which list a group belongs to. Large items are reviewed one at a time, as groups of one.
enum GroupKind: String, Codable {
    case similar, duplicates, large
}

/// A group of similar photos, or of duplicates, derived from the library + scan records.
struct PhotoGroup: Identifiable, Equatable {
    /// The oldest member's id. A duplicate set and the similar group around it can share it.
    let id: String
    let kind: GroupKind
    /// Oldest first.
    let memberIDs: [String]
    let date: Date
    let suggestedKeeperID: String
    let maxSharpness: Float
    let status: GroupStatus

    /// Its photos, as `AppState.reviewed` records them.
    var key: Set<String> { Set(memberIDs) }

    /// Reviewed only if exactly these photos were shown together; then Kept if every one
    /// of them is kept.
    static func status(of ids: [String], kept: Set<String>, reviewed: [Set<String>: GroupKind]) -> GroupStatus {
        guard reviewed[Set(ids)] != nil else { return .toReview }
        return ids.allSatisfy(kept.contains) ? .kept : .done
    }
}

/// Everything small the app persists (decisions, cart, settings).
struct AppState: Codable {
    /// Photos the user chose to keep, wherever they chose it. A kept photo is never deleted.
    var kept: Set<String> = []
    /// Every group the user has reviewed, keyed by exactly the photos it showed. Its photos
    /// that aren't kept are the ones to delete. A group whose photos have changed since
    /// (a new photo, a different threshold) has a different key, so it's back to review.
    var reviewed: [Set<String>: GroupKind] = [:]
    /// How alike photos must look to be grouped, as a percentage (55...95).
    var similarityPercent: Double = 70
    /// Max seconds between two shots for them to be grouped.
    var timeWindow: Double = 10
    var lastFullScan: Date?
    /// Similar groups and duplicate sets older than this aren't offered for review.
    /// Set on first launch.
    var similarCutoff: Date?
    /// Items smaller than this aren't offered for review as large items.
    /// Decimal units, the way sizes are shown, so the setting reads "1 GB".
    var largeMinBytes: Int64 = 1_000_000_000
    /// Onboarding: the introduction has been read and the settings accepted.
    var introDone: Bool = false
    /// Onboarding: the library has been read and measured once.
    var firstReadDone: Bool = false
    /// Onboarding: the app icon's count has been offered, and taken or skipped.
    var badgeAsked: Bool = false
    /// The app icon shows how much is waiting. Needs iOS's permission as well.
    var badgeEnabled: Bool = false
    /// The count on the app icon includes items ready to delete.
    var badgeIncludesCart: Bool = true
}

struct ScanStatus: Equatable {
    enum Phase: Equatable { case idle, indexing, measuring, analyzing, complete }
    var phase: Phase = .idle
    var done = 0
    var total = 0
    var eta: TimeInterval?

    var fraction: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
}

struct DownloadStatus: Equatable {
    var done = 0
    var total = 0
    var inFlight = 0
    var failed = 0
    var fraction: Double { total == 0 ? 0 : min(1, Double(done) / Double(total)) }
}

struct DeletionResult: Equatable {
    var count: Int
    var bytes: Int64
    /// Some of the sizes are estimates.
    var estimated = false
}

/// What came of asking for the count on the app icon.
enum BadgeOutcome {
    case on, off
    /// iOS won't allow it, and won't ask again: only iOS Settings can change that.
    case blockedInSettings
}

enum CheckoutOutcome {
    case deleted
    /// The user said no at the iOS prompt.
    case cancelled
    case failed(String)
}

enum Route: Hashable {
    /// Lists shown before reviewing.
    case similarList, duplicatesList, largeList
    /// Step-by-step review, starting at the given group or item (nil: the first one).
    case similar(start: String?), duplicates(start: String?), large(start: String?)
    case checkout, done
}

extension AppState {
    /// Tolerant decoding: settings added in later versions fall back to defaults
    /// instead of throwing away every decision and the cart.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppState()
        kept = try c.decodeIfPresent(Set<String>.self, forKey: .kept) ?? d.kept
        reviewed = try c.decodeIfPresent([Set<String>: GroupKind].self, forKey: .reviewed) ?? d.reviewed
        similarityPercent = try c.decodeIfPresent(Double.self, forKey: .similarityPercent) ?? d.similarityPercent
        timeWindow = try c.decodeIfPresent(Double.self, forKey: .timeWindow) ?? d.timeWindow
        lastFullScan = try c.decodeIfPresent(Date.self, forKey: .lastFullScan)
        similarCutoff = try c.decodeIfPresent(Date.self, forKey: .similarCutoff)
        largeMinBytes = try c.decodeIfPresent(Int64.self, forKey: .largeMinBytes) ?? d.largeMinBytes
        introDone = try c.decodeIfPresent(Bool.self, forKey: .introDone) ?? d.introDone
        firstReadDone = try c.decodeIfPresent(Bool.self, forKey: .firstReadDone) ?? d.firstReadDone
        badgeAsked = try c.decodeIfPresent(Bool.self, forKey: .badgeAsked) ?? d.badgeAsked
        badgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .badgeEnabled) ?? d.badgeEnabled
        badgeIncludesCart = try c.decodeIfPresent(Bool.self, forKey: .badgeIncludesCart) ?? d.badgeIncludesCart
    }
}

extension Route {
    /// Step-by-step review of one kind of group, starting at `start` (nil: the first one).
    static func review(_ kind: GroupKind, start: String?) -> Route {
        switch kind {
        case .similar: .similar(start: start)
        case .duplicates: .duplicates(start: start)
        case .large: .large(start: start)
        }
    }
}
