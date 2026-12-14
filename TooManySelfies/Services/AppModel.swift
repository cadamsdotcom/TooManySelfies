import BackgroundTasks
import Observation
import Photos
import SwiftUI
import UIKit
import UserNotifications

@MainActor
@Observable
final class AppModel {
    // MARK: Observed state

    var authStatus: PHAuthorizationStatus
    var path: [Route] = []
    private(set) var state: AppState
    private(set) var groups: [PhotoGroup] = []      // newest first
    /// Sets of copies of one photo, newest first. A set can also sit inside a similar group.
    private(set) var duplicateGroups: [PhotoGroup] = []
    /// Photos marked for deletion: those in a reviewed group that aren't kept.
    /// Worked out from `state` whenever it changes.
    private(set) var toDelete: Set<String> = []
    private(set) var scan = ScanStatus()
    private(set) var isScanning = false
    private(set) var scanJustCompleted = false
    private(set) var indexReady = false
    /// The groups and totals have been worked out at least once. Comes a beat after
    /// `indexReady`: until then the counts read zero, which isn't the same as "nothing found".
    private(set) var summariesReady = false
    private(set) var lastDeletion: DeletionResult?

    // Summaries for Home
    private(set) var reviewGroupCount = 0
    private(set) var keptGroupCount = 0
    /// Undecided groups from before the cutoff: listed, but not offered for review.
    private(set) var beforeCutoffGroupCount = 0
    private(set) var reclaimableBytes: Int64 = 0
    // Duplicates. Every count of duplicates shown is a count of copies, all from
    // `newlyRemoved(by:)`: the copies Remove Duplicates would put on the delete list.
    /// Copies in the For Review sets: Home's headline and size, the badge, Remove N.
    private(set) var duplicatesToRemove = 0
    private(set) var duplicatesToRemoveBytes: Int64 = 0
    /// Copies in the sets from before the cutoff: Home's "from before cutoff", and Remove N
    /// once nothing is For Review.
    private(set) var beforeCutoffDuplicatesToRemove = 0
    /// Sets, not copies: what stepping through them counts ("N for review in total"), as
    /// similar groups are counted.
    private(set) var duplicateSetsForReview = 0
    private(set) var duplicateSetsBeforeCutoff = 0
    private(set) var keptDuplicateSets = 0
    private(set) var largeCount = 0
    private(set) var largeBytes: Int64 = 0
    private(set) var keptLargeCount = 0
    /// Undecided items under the size cutoff: listed, but not offered for review.
    private(set) var smallerItemCount = 0
    private(set) var cartBytes: Int64 = 0
    private(set) var cartEstimatedCount = 0
    private(set) var cartSizesPending = false
    private(set) var largeHasEstimates = false

    // iCloud downloads
    private(set) var iCloudOnlyCount = 0
    /// Possible copies that can't be checked until an original is downloaded.
    private(set) var copiesInICloud = 0
    /// Possible copies being checked: runs beside the analysis, with progress of its own.
    private(set) var copyCheck: DownloadStatus?
    private(set) var download: DownloadStatus?
    /// How many photos the last finished download couldn't fetch. They stay "only in iCloud".
    private(set) var downloadFailedCount = 0

    /// Scores this close count as a tie for Best (the explainer shows them as equal).
    nonisolated static let bestTieTolerance: Float = 0.01

    // MARK: Unobserved storage

    @ObservationIgnored private(set) var index = LibraryIndex.empty
    @ObservationIgnored private var records: [String: PhotoRecord]
    @ObservationIgnored private var sizes: [String: Int64]
    /// Every pair of possible copies checked so far, by `DuplicateFinder.key`.
    @ObservationIgnored private var copies: [String: CopyCheck]
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var scanGeneration = 0
    /// The running scan was started by iOS while the app was off screen.
    @ObservationIgnored private var scanIsBackground = false
    /// The count last put on the app icon, so it's only sent when it changes.
    @ObservationIgnored private var lastBadge: Int?
    /// Counts main-thread regroups, so a background one can tell it has been overtaken.
    @ObservationIgnored private var regroupCount = 0
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var dirty: Set<Persistence.File> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init() {
        authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        state = Persistence.load(AppState.self, file: .state) ?? AppState()
        records = Persistence.load([String: PhotoRecord].self, file: .records) ?? [:]
        sizes = Persistence.load([String: Int64].self, file: .sizes) ?? [:]
        copies = Persistence.load([String: CopyCheck].self, file: .copies) ?? [:]
        toDelete = Self.deletions(in: state)
        setDefaultCutoffIfNeeded()
    }

    /// The first launch's default: review similar photos and duplicates from the last 7 days.
    /// A fixed date, so it doesn't creep forward and hide groups left for later.
    private func setDefaultCutoffIfNeeded() {
        guard state.reviewCutoff == nil else { return }
        updateState { $0.reviewCutoff = Self.defaultReviewCutoff() }
    }

    /// 7 days before today, at the start of the day.
    static func defaultReviewCutoff() -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: -7, to: today) ?? today
    }

    var isAuthorized: Bool { authStatus == .authorized || authStatus == .limited }

    // MARK: - Lifecycle

    func requestAccess() async {
        authStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if isAuthorized { startScan() }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            // A scan iOS started off screen runs slowly and to a deadline: start over at full speed.
            if scanIsBackground { stopScan() }
            if isAuthorized { startScan() }
        case .background:
            // iOS reports "background" when it launches the app for a refresh too.
            if !scanIsBackground { stopScan() }
            stopICloudDownload()
            saveNow(synchronously: true)
            Task { await scheduleBackgroundRefresh() }
        default:
            break
        }
    }

    // MARK: - Lookups

    func asset(_ id: String) -> PHAsset? { index.assets[id] }
    func info(_ id: String) -> AssetInfo? { index.info[id] }
    func record(_ id: String) -> PhotoRecord? { records[id] }
    /// Bytes used by an asset (measured, or estimated when Photos reports none).
    func size(_ id: String) -> Int64 { abs(sizes[id] ?? 0) }
    func isSizeEstimated(_ id: String) -> Bool { (sizes[id] ?? 0) < 0 }
    func groups(_ kind: GroupKind) -> [PhotoGroup] { kind == .duplicates ? duplicateGroups : groups }
    func group(id: String, kind: GroupKind) -> PhotoGroup? { groups(kind).first { $0.id == id } }
    /// The current group with exactly these photos, if there still is one.
    func group(key: Set<String>, kind: GroupKind) -> PhotoGroup? {
        groups(kind).first { $0.memberIDs.count == key.count && $0.key == key }
    }

    func isFavorite(_ id: String) -> Bool { index.assets[id]?.isFavorite == true }
    func isKept(_ id: String) -> Bool { state.kept.contains(id) }

    /// What a group keeps unless you change it. A reviewed group: what was kept. Otherwise
    /// any of its photos already kept elsewhere; failing that, the Best photo plus favorites.
    func defaultKeepers(_ group: PhotoGroup) -> Set<String> {
        let kept = Set(group.memberIDs.filter { state.kept.contains($0) })
        if group.status != .toReview || !kept.isEmpty { return kept }
        return Set(group.memberIDs.filter { $0 == group.suggestedKeeperID || isFavorite($0) })
    }

    func isBlurry(_ id: String, in group: PhotoGroup) -> Bool {
        guard let r = records[id], group.maxSharpness > 0, group.memberIDs.count > 1 else { return false }
        return r.sharpness / group.maxSharpness < 0.35
    }

    /// The library has been read and file sizes measured, so lists and totals are complete.
    /// Stored, and only written when it flips, so views that read it aren't redrawn on
    /// every progress tick of `scan`.
    private(set) var libraryLoaded = false

    private func updateLibraryLoaded() {
        let loaded = indexReady && scan.phase != .indexing && scan.phase != .measuring
        if loaded != libraryLoaded { libraryLoaded = loaded }
    }

    var cartCount: Int { toDelete.count }
    /// True until every cart item's file size is known, so the total isn't shown as a partial sum.
    var cartSizeLoading: Bool { !indexReady || cartSizesPending }
    var cartSizeText: String {
        cartSizeLoading ? "Loading size…" : Format.bytes(cartBytes, estimated: cartEstimatedCount > 0)
    }
    func isInCart(_ id: String) -> Bool { toDelete.contains(id) }

    // MARK: - Scanning

    /// Reads the library and measures sizes, then analyzes photos.
    func startScan() {
        guard isAuthorized, scanTask == nil else { return }
        scanGeneration += 1
        let generation = scanGeneration
        isScanning = true
        updateIdleTimer()
        scanTask = Task { [weak self] in
            await self?.runScan()
            guard let self, self.scanGeneration == generation else { return }
            self.scanTask = nil
            self.isScanning = false
            self.updateIdleTimer()
        }
    }

    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
        scanIsBackground = false
        isScanning = false
        updateIdleTimer()
    }

    func rescanEverything() {
        stopScan()
        stopICloudDownload()
        records = [:]
        copies = [:]
        markDirty(.records)
        markDirty(.copies)
        regroup()
        startScan()
    }

    func clearAllData() {
        stopScan()
        stopICloudDownload()
        records = [:]
        sizes = [:]
        copies = [:]
        // The app icon's count is a choice about the app, not about this library: it stays.
        var fresh = AppState()
        fresh.badgeAsked = state.badgeAsked
        fresh.badgeEnabled = state.badgeEnabled
        fresh.badgeIncludesCart = state.badgeIncludesCart
        state = fresh
        toDelete = []
        lastBadge = nil
        // Back to "nothing read yet". The index is still in memory, so without this the
        // library counted as loaded and the first-read screen was skipped straight to Home.
        scan = ScanStatus(phase: .indexing)
        summariesReady = false
        updateLibraryLoaded()
        Persistence.deleteAll()
        setDefaultCutoffIfNeeded()
        regroup()
        startScan()
    }

    /// Similar groups and duplicate sets older than this day stop being offered for review.
    func setReviewCutoff(_ date: Date) {
        updateState { $0.reviewCutoff = Calendar.current.startOfDay(for: date) }
        refreshSummaries()
    }

    /// Items under this size stop being offered for review as large items.
    func setLargeMinimum(_ bytes: Int64) {
        updateState { $0.largeMinBytes = bytes }
        refreshSummaries()
    }

    func finishIntro() {
        updateState { $0.introDone = true }
    }

    func finishFirstRead() {
        updateState { $0.firstReadDone = true }
    }

    func setSimilarity(percent: Double) {
        updateState { $0.similarityPercent = percent }
        regroup()
    }

    func setTimeWindow(_ seconds: Double) {
        updateState { $0.timeWindow = seconds }
        regroup()
    }

    private func updateIdleTimer() {
        // Always on while there's work: a locked screen would stop it. Backgrounding the app stops it too.
        UIApplication.shared.isIdleTimerDisabled = isScanning || download != nil
    }

    /// `background`: iOS started it with the app off screen, where the GPU is off limits.
    private func runScan(background: Bool = false) async {
        // 1. Index the library (fast: metadata only).
        if !indexReady {
            scan = ScanStatus(phase: .indexing)
            updateLibraryLoaded()
        }
        let newIndex = await Task.detached(priority: .userInitiated) { LibraryIndex.build() }.value
        if Task.isCancelled { return }
        index = newIndex
        indexReady = true
        updateLibraryLoaded()
        await repairRecordsAfterDeletions()
        if Task.isCancelled { return }
        pruneMissing()
        await regroupInBackground()
        if Task.isCancelled { return }
        if !summariesReady {
            summariesReady = true
            updateBadge()
        }

        // 2. Measure file sizes (fast-ish, cached).
        let missing = index.infos.filter { sizes[$0.id] == nil }.map(\.id)
        if !missing.isEmpty {
            scan = ScanStatus(phase: .measuring, done: 0, total: missing.count)
            updateLibraryLoaded()
            for chunk in missing.chunked(into: 300) {
                let assets = chunk.compactMap { index.assets[$0] }
                let measured = await Task.detached(priority: .utility) {
                    assets.map { ($0.localIdentifier, ImageLoader.measuredOrEstimatedSize(of: $0)) }
                }.value
                if Task.isCancelled { return }
                for (id, size) in measured { sizes[id] = size }
                markDirty(.sizes)
                scan.done += chunk.count
            }
            refreshSummaries()
        }

        // 3. Copies and similar photos side by side: copies come from capture times and
        // sizes, so neither waits for the other.
        async let copiesFound: Void = findCopies()
        let analyzedAny = await analyzeBursts(background: background)
        if !Task.isCancelled {
            // Analysis is done even if copies are still being checked; they show their own progress.
            let totalPhotos = index.bursts.reduce(0) { $0 + $1.count }
            scan = ScanStatus(phase: .complete, done: totalPhotos, total: totalPhotos)
            updateLibraryLoaded()
        }
        await copiesFound
        if Task.isCancelled { return }
        guard analyzedAny else { return }
        updateState { $0.lastFullScan = Date() }
        scanJustCompleted = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            self?.scanJustCompleted = false
        }
    }

    /// Analyzes the bursts not analyzed yet, newest first, regrouping as it goes.
    /// True if there were any.
    private func analyzeBursts(background: Bool) async -> Bool {
        let totalPhotos = index.bursts.reduce(0) { $0 + $1.count }
        let snapshot = grouper()
        let pending: [[String]] = await Task.detached(priority: .userInitiated) {
            Array(snapshot.index.bursts.filter { !snapshot.isAnalyzed($0) }.reversed())
        }.value
        if Task.isCancelled { return false }
        let pendingPhotos = pending.reduce(0) { $0 + $1.count }
        guard pendingPhotos > 0 else { return false }
        scan = ScanStatus(phase: .analyzing, done: totalPhotos - pendingPhotos, total: totalPhotos)
        updateLibraryLoaded()
        let start = Date()
        var processed = 0
        var lastRegroup = Date()
        var i = 0
        while i < pending.count {
            var batch: [[String]] = []
            var batchCount = 0
            while i < pending.count, batch.isEmpty || batchCount < 24 {
                batch.append(pending[i])
                batchCount += pending[i].count
                i += 1
            }

            let flat = batch.flatMap { $0 }
            let results = await PhotoAnalyzer.analyzeMany(
                flat.map { index.assets[$0] },
                allowNetwork: false,
                maxConcurrent: background ? 2 : PhotoAnalyzer.maxConcurrent,
                cpuOnly: background
            )
            if Task.isCancelled { return false }

            var outcomes: [[AnalysisOutcome]] = []
            var offset = 0
            for burst in batch {
                outcomes.append(Array(results[offset..<(offset + burst.count)]))
                offset += burst.count
            }
            store(batch, outcomes)

            processed += batchCount
            scan.done += batchCount
            let elapsed = Date().timeIntervalSince(start)
            if processed >= 40 {
                scan.eta = elapsed / Double(processed) * Double(max(0, scan.total - scan.done))
            }
            if Date().timeIntervalSince(lastRegroup) > 2 {
                await regroupInBackground()
                if Task.isCancelled { return false }
                lastRegroup = Date()
            }
        }

        await regroupInBackground()
        if Task.isCancelled { return false }
        return true
    }

    /// How many earlier photos in a burst each photo is compared with.
    static let neighborCount = 10

    /// Saves the analysis of some bursts.
    private func store(_ bursts: [[String]], _ outcomes: [[AnalysisOutcome]]) {
        for (burst, results) in zip(bursts, outcomes) {
            records.merge(makeRecords(burst, results)) { $1 }
        }
        markDirty(.records)
    }

    private func makeRecords(_ burst: [String], _ outcomes: [AnalysisOutcome]) -> [String: PhotoRecord] {
        var result: [String: PhotoRecord] = [:]
        let prints = outcomes.map { $0.analysis?.featurePrint }
        for (i, id) in burst.enumerated() {
            let outcome = outcomes[i]
            let a = outcome.analysis
            var neighbors: [Float] = []
            for k in 0..<min(Self.neighborCount, i) {
                let j = i - 1 - k
                if let mine = prints[i], let theirs = prints[j] {
                    neighbors.append(PhotoAnalyzer.distance(mine, theirs))
                } else {
                    neighbors.append(99)
                }
            }
            var needsICloud = false
            if case .needsICloud = outcome { needsICloud = true }
            result[id] = PhotoRecord(
                previousID: i == 0 ? nil : burst[i - 1],
                neighbors: neighbors,
                faceQuality: a?.faceQuality,
                eyesClosed: a?.eyesClosed ?? false,
                sharpness: a?.sharpness ?? 0,
                aesthetics: a?.aesthetics,
                isUtility: a?.isUtility ?? false,
                needsICloud: needsICloud,
                failed: a == nil && !needsICloud,
                modified: index.info[id]?.modified ?? 0,
                revision: PhotoAnalyzer.recordRevision
            )
        }
        return result
    }

    /// Photos deleted since the last scan leave their neighbors' records pointing at them.
    /// Those are patched here, so the neighbors don't all have to go through Vision again.
    private func repairRecordsAfterDeletions() async {
        let before = records
        let library = index
        let repairs = await Task.detached(priority: .userInitiated) {
            RecordRepair.repairs(records: before, index: library)
        }.value
        guard !Task.isCancelled, !repairs.isEmpty else { return }
        for (id, repaired) in repairs {
            // Skip any record that was rewritten (by a download) while this was working.
            guard let now = records[id], now.previousID == before[id]?.previousID,
                  now.neighbors == before[id]?.neighbors else { continue }
            records[id] = repaired
        }
        markDirty(.records)
    }

    private func pruneMissing() {
        let known = index.info
        if records.keys.contains(where: { known[$0] == nil }) {
            records = records.filter { known[$0.key] != nil }
            markDirty(.records)
        }
        if sizes.keys.contains(where: { known[$0] == nil }) {
            sizes = sizes.filter { known[$0.key] != nil }
            markDirty(.sizes)
        }
        forgetPhotos { known[$0] != nil }
    }

    /// Drops photos that are no longer in the library from what's kept and reviewed.
    /// A reviewed group left with too few photos to be a group is dropped.
    private func forgetPhotos(keeping exists: (String) -> Bool) {
        let gone = state.kept.contains { !exists($0) } || state.reviewed.keys.contains { $0.contains { !exists($0) } }
        guard gone else { return }
        updateState { s in
            s.kept = s.kept.filter(exists)
            var rebuilt: [Set<String>: GroupKind] = [:]
            for (key, kind) in s.reviewed {
                let left = key.filter(exists)
                if left.count >= (kind == .large ? 1 : 2) { rebuilt[left] = kind }
            }
            s.reviewed = rebuilt
        }
    }

    // MARK: - Copies

    /// Checks every pair of possible copies not checked yet, with what's on the device.
    /// Each result is saved as it comes, so a scan cut short loses nothing.
    private func findCopies() async {
        let library = index
        let measured = sizes
        let candidates = await Task.detached(priority: .userInitiated) {
            DuplicateFinder.candidates(index: library, sizes: measured)
        }.value
        if Task.isCancelled { return }
        var wanted: [String: (AssetInfo, AssetInfo)] = [:]
        for pair in candidates { wanted[DuplicateFinder.key(pair.0, pair.1)] = pair }
        // Pairs no longer possible copies (deleted, edited, re-dated) are forgotten.
        if copies.keys.contains(where: { wanted[$0] == nil }) {
            copies = copies.filter { wanted[$0.key] != nil }
            markDirty(.copies)
        }
        let unchecked = wanted.filter { copies[$0.key] == nil }
        if !unchecked.isEmpty {
            copyCheck = DownloadStatus(done: 0, total: unchecked.count)
            defer { copyCheck = nil }
            for (key, pair) in unchecked {
                if let a = index.assets[pair.0.id], let b = index.assets[pair.1.id],
                   let verdict = await DuplicateFinder.check(a, b, allowNetwork: false) {
                    if Task.isCancelled { return }
                    copies[key] = CopyCheck(a: pair.0.id, b: pair.1.id, verdict: verdict)
                    markDirty(.copies)
                }
                if Task.isCancelled { return }
                copyCheck?.done += 1
            }
        }
        duplicateGroups = duplicateSets()
        groupsChanged()
    }

    /// Checked pairs with this verdict that still match the library as it is now.
    private func currentCopies(_ verdict: CopyVerdict) -> [CopyCheck] {
        copies.compactMap { key, check in
            guard check.verdict == verdict,
                  let a = index.info[check.a], let b = index.info[check.b],
                  DuplicateFinder.key(a, b) == key else { return nil }
            return check
        }
    }

    /// Sets of copies: the pairs confirmed identical, joined. Newest first. Best is a
    /// favorite if there is one, otherwise the newest copy: copies are identical, so
    /// there's nothing to score.
    private func duplicateSets() -> [PhotoGroup] {
        var linked: [String: [String]] = [:]
        for check in currentCopies(.identical) {
            linked[check.a, default: []].append(check.b)
            linked[check.b, default: []].append(check.a)
        }
        var seen = Set<String>()
        var result: [PhotoGroup] = []
        for start in linked.keys where !seen.contains(start) {
            var members: [String] = []
            var stack = [start]
            seen.insert(start)
            while let id = stack.popLast() {
                members.append(id)
                for next in linked[id] ?? [] where !seen.contains(next) {
                    seen.insert(next)
                    stack.append(next)
                }
            }
            members.sort { (index.position[$0] ?? 0) < (index.position[$1] ?? 0) }
            result.append(PhotoGroup(
                id: members[0],
                kind: .duplicates,
                memberIDs: members,
                date: index.info[members[0]]?.date ?? .distantPast,
                suggestedKeeperID: members.last(where: isFavorite) ?? members[members.count - 1],
                maxSharpness: 0,
                status: PhotoGroup.status(of: members, kept: state.kept, reviewed: state.reviewed)
            ))
        }
        return result.sorted { $0.date > $1.date }
    }

    // MARK: - Grouping

    /// "70% alike" → feature-print distance 0.30. For reference: ~0.2 is a
    /// near-duplicate, 0.5+ is a different scene.
    static func threshold(forPercent percent: Double) -> Float {
        Float(1 - percent / 100)
    }

    /// Everything similar-photo grouping reads, as a snapshot that can be worked on off
    /// the main thread.
    private func grouper() -> Grouper {
        Grouper(
            index: index, records: records,
            kept: state.kept, reviewed: state.reviewed,
            threshold: Self.threshold(forPercent: state.similarityPercent),
            window: state.timeWindow,
            revision: PhotoAnalyzer.recordRevision
        )
    }

    /// Rebuilds the groups now, on the main thread. For user actions, which need the result
    /// straight away; the scan uses `regroupInBackground`.
    func regroup() {
        regroupCount += 1
        groups = grouper().groups()
        duplicateGroups = duplicateSets()
        groupsChanged()
    }

    /// Rebuilds the groups without holding up the UI: a whole-library pass that the scan
    /// repeats every couple of seconds.
    private func regroupInBackground() async {
        let snapshot = grouper()
        let started = regroupCount
        let result = await Task.detached(priority: .userInitiated) { snapshot.groups() }.value
        // A user action regrouped meanwhile with newer choices: this result is stale.
        guard !Task.isCancelled, regroupCount == started else { return }
        groups = result
        duplicateGroups = duplicateSets()
        groupsChanged()
    }

    private func groupsChanged() {
        iCloudOnlyCount = records.values.reduce(0) { $0 + ($1.needsICloud ? 1 : 0) }
        copiesInICloud = currentCopies(.needsICloud).count
        refreshSummaries()
    }

    /// What a photo's "Best" score is made of. The score itself is computed from
    /// this, so the explanation can't drift from the real ranking.
    func scoreBreakdown(_ id: String, maxSharpness: Float) -> ScoreBreakdown {
        Grouper.breakdown(records[id], maxSharpness: maxSharpness)
    }

    /// Not reviewed yet, and recent enough to be offered for review.
    func needsReview(_ group: PhotoGroup) -> Bool {
        group.status == .toReview && group.date >= (state.reviewCutoff ?? .distantPast)
    }

    /// Next group to review, newest first. Kept groups and ones before the cutoff aren't offered.
    /// Offered when stepping through. `ignoringCutoff`: any group not reviewed yet, as when
    /// Review Many runs on the groups from before the cutoff because nothing newer is left.
    func isOffered(_ group: PhotoGroup, ignoringCutoff: Bool) -> Bool {
        ignoringCutoff ? group.status == .toReview : needsReview(group)
    }

    /// Next group to review, newest first. Kept groups aren't offered, nor (unless
    /// `ignoringCutoff`) ones from before the cutoff.
    func nextGroup(after currentID: String?, kind: GroupKind, ignoringCutoff: Bool = false) -> PhotoGroup? {
        groups(kind).first { isOffered($0, ignoringCutoff: ignoringCutoff) && $0.id != currentID }
    }

    /// Nothing is For Review, but there are groups from before the cutoff to go on to.
    func onlyBeforeCutoffLeft(_ kind: GroupKind) -> Bool {
        nextGroup(after: nil, kind: kind) == nil && nextGroup(after: nil, kind: kind, ignoringCutoff: true) != nil
    }

    func reviewCount(_ kind: GroupKind, ignoringCutoff: Bool = false) -> Int {
        let beforeCutoff = kind == .duplicates ? duplicateSetsBeforeCutoff : beforeCutoffGroupCount
        let forReview = kind == .duplicates ? duplicateSetsForReview : reviewGroupCount
        return forReview + (ignoringCutoff ? beforeCutoff : 0)
    }

    func reviewMonths(_ kind: GroupKind, ignoringCutoff: Bool = false) -> [(start: Date, count: Int)] {
        let calendar = Calendar.current
        var counts: [Date: Int] = [:]
        for g in groups(kind) where isOffered(g, ignoringCutoff: ignoringCutoff) {
            let month = calendar.dateInterval(of: .month, for: g.date)?.start ?? g.date
            counts[month, default: 0] += 1
        }
        return counts.sorted { $0.key > $1.key }.map { (start: $0.key, count: $0.value) }
    }

    func reviewCount(inMonthOf date: Date, kind: GroupKind, ignoringCutoff: Bool = false) -> Int {
        groups(kind).filter {
            isOffered($0, ignoringCutoff: ignoringCutoff)
                && Calendar.current.isDate($0.date, equalTo: date, toGranularity: .month)
        }.count
    }

    func firstReviewGroup(inMonthOf date: Date, kind: GroupKind, ignoringCutoff: Bool = false) -> PhotoGroup? {
        groups(kind).first {
            isOffered($0, ignoringCutoff: ignoringCutoff)
                && Calendar.current.isDate($0.date, equalTo: date, toGranularity: .month)
        }
    }

    // MARK: - Reviewing & the delete list

    /// What a review changed, so it can be put back exactly.
    struct ReviewUndo {
        let key: Set<String>
        /// Which of its photos were kept before.
        let keptBefore: Set<String>
        /// Whether it had been reviewed before (it can be reviewed again).
        let reviewedBefore: GroupKind?
    }

    /// The photos in reviewed groups that aren't kept.
    private static func deletions(in state: AppState) -> Set<String> {
        var result = Set<String>()
        for key in state.reviewed.keys {
            for id in key where !state.kept.contains(id) { result.insert(id) }
        }
        return result
    }

    /// Records a review: these photos were seen together, and `keepers` are the ones kept.
    /// The others stop being kept, here and everywhere else they appear.
    private static func record(_ key: Set<String>, kind: GroupKind, keepers: Set<String>, in s: inout AppState) -> ReviewUndo {
        let undo = ReviewUndo(key: key, keptBefore: key.intersection(s.kept), reviewedBefore: s.reviewed[key])
        s.kept.subtract(key)
        s.kept.formUnion(keepers.intersection(key))
        s.reviewed[key] = kind
        return undo
    }

    /// Saves which photos of a group to keep; the rest go on the delete list. Keeping
    /// every photo files the group under "Kept".
    @discardableResult
    func review(_ group: PhotoGroup, keepers: Set<String>) -> ReviewUndo {
        var undo: ReviewUndo!
        updateState { s in undo = Self.record(group.key, kind: group.kind, keepers: keepers, in: &s) }
        regroup()
        return undo
    }

    /// Puts back what a review changed.
    func undoReview(_ undo: ReviewUndo) {
        updateState { s in
            s.kept.subtract(undo.key)
            s.kept.formUnion(undo.keptBefore)
            s.reviewed[undo.key] = undo.reviewedBefore
        }
        regroup()
    }

    /// Back to review, with what was kept still kept. Its deletions leave the list.
    func unreview(_ key: Set<String>) {
        updateState { s in s.reviewed[key] = nil }
        regroup()
    }

    /// Reviews every duplicate set still to review, keeping each one's default keepers.
    /// The For Review sets; if they have nothing left to remove, the sets from before the
    /// cutoff, all in one go. The same choice as `removableNow`, so it does what the button says.
    func removeAllDuplicates() {
        let sets = duplicatesToRemove > 0
            ? duplicateGroups.filter { needsReview($0) }
            : duplicateGroups.filter { $0.status == .toReview && !needsReview($0) }
        guard !sets.isEmpty else { return }
        let keepers = sets.map { defaultKeepers($0) }
        updateState { s in
            for (set, keep) in zip(sets, keepers) {
                _ = Self.record(set.key, kind: .duplicates, keepers: keep, in: &s)
            }
        }
        regroup()
    }

    /// Keeps every favorite that's on the delete list.
    func keepFavoritesInCart() {
        let favorites = toDelete.filter { isFavorite($0) }
        guard !favorites.isEmpty else { return }
        updateState { s in s.kept.formUnion(favorites) }
        regroup()
    }

    /// Everything on the delete list goes back to review. Nothing is deleted.
    func clearCart() {
        updateState { s in
            s.reviewed = s.reviewed.filter { key, _ in key.isSubset(of: s.kept) }
        }
        regroup()
    }

    /// The reviewed groups that have something to delete, for checkout: groups newest
    /// first like the review order, large items largest first.
    func cartRows() -> [(key: Set<String>, kind: GroupKind)] {
        let rows = state.reviewed.filter { key, _ in !key.isSubset(of: state.kept) }
        var newest: [Set<String>: Int] = [:]
        for key in rows.keys { newest[key] = key.compactMap { index.position[$0] }.min() ?? -1 }
        return rows
            .map { (key: $0.key, kind: $0.value) }
            .sorted { a, b in
                if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
                if a.kind == .large {
                    return (a.key.first.map(size) ?? 0) > (b.key.first.map(size) ?? 0)
                }
                return newest[a.key]! > newest[b.key]!
            }
    }

    /// Photos of a reviewed group that still exist, oldest first.
    func members(of key: Set<String>) -> [String] {
        key.compactMap { id in index.position[id].map { (id, $0) } }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// Items not yet reviewed as large items, largest first. Ones already on the delete
    /// list are left out: there's nothing to decide about them.
    func largeQueue() -> [String] {
        sizes
            .filter {
                abs($0.value) >= state.largeMinBytes && index.info[$0.key] != nil
                    && state.reviewed[[$0.key]] == nil && !toDelete.contains($0.key)
            }
            .sorted { abs($0.value) > abs($1.value) }
            .map(\.key)
    }

    /// Undecided items under the size cutoff, largest first: the rest of the library.
    func belowCutoffLargeItems() -> [String] {
        sizes
            .filter {
                abs($0.value) < state.largeMinBytes && index.info[$0.key] != nil
                    && state.reviewed[[$0.key]] == nil && !toDelete.contains($0.key)
            }
            .sorted { abs($0.value) > abs($1.value) }
            .map(\.key)
    }

    /// Large items the user chose to keep, largest first.
    func keptLargeItems() -> [String] {
        state.reviewed
            .compactMap { key, kind in kind == .large && key.count == 1 ? key.first : nil }
            .filter { index.info[$0] != nil && state.kept.contains($0) }
            .sorted { size($0) > size($1) }
    }

    /// A large item reviewed on its own: kept, or marked for deletion.
    @discardableResult
    func markLarge(_ id: String, delete: Bool) -> ReviewUndo {
        var undo: ReviewUndo!
        updateState { s in undo = Self.record([id], kind: .large, keepers: delete ? [] : [id], in: &s) }
        // Kept or not, it can change the groups it's in.
        regroup()
        return undo
    }

    /// Deletes the given photos (everything on the delete list if nil) in one batch; the
    /// rest stay on the list. iOS asks the user to confirm; deleted items go to Recently Deleted.
    func checkout(_ only: [String]? = nil) async -> CheckoutOutcome {
        let ids = only.map { Array(Set($0).intersection(toDelete)) } ?? Array(toDelete)
        guard !ids.isEmpty else { return .cancelled }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
        } catch {
            if (error as? PHPhotosError)?.code == .userCancelled { return .cancelled }
            return .failed(error.localizedDescription)
        }

        var stillThere = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            .enumerateObjects { asset, _, _ in stillThere.insert(asset.localIdentifier) }
        let deleted = Set(ids.filter { !stillThere.contains($0) })
        guard !deleted.isEmpty else { return .failed("Photos reported no error, but the items are still in your library.") }

        let bytes = deleted.reduce(Int64(0)) { $0 + size($1) }
        lastDeletion = DeletionResult(
            count: deleted.count, bytes: bytes, estimated: deleted.contains { isSizeEstimated($0) }
        )
        forgetPhotos { !deleted.contains($0) }
        // Totals are right straight away; the re-index then drops the deleted photos from groups.
        refreshSummaries()
        stopScan()
        startScan()
        return .deleted
    }

    // MARK: - iCloud downloads

    /// Downloads (a small copy of) photos that have no usable copy on the device,
    /// a few at a time, then analyzes them. Their whole burst is re-analyzed so the
    /// visual distances to their neighbors can be computed.
    func startICloudDownload() {
        guard downloadTask == nil, isAuthorized else { return }
        let bursts = index.bursts.filter { burst in burst.contains { records[$0]?.needsICloud == true } }
        let pendingIDs = Set(bursts.flatMap { $0 }.filter { records[$0]?.needsICloud == true })
        let pendingCopies = currentCopies(.needsICloud)
        guard !pendingIDs.isEmpty || !pendingCopies.isEmpty else { return }

        download = DownloadStatus(done: 0, total: pendingIDs.count + pendingCopies.count, inFlight: 0, failed: 0)
        downloadFailedCount = 0
        updateIdleTimer()
        downloadTask = Task { [weak self] in
            await self?.runDownload(bursts: bursts, pendingIDs: pendingIDs)
            await self?.checkCopiesInICloud(pendingCopies)
            // Stopped: `stopICloudDownload` has already cleared up.
            guard let self, !Task.isCancelled else { return }
            self.downloadFailedCount = self.download?.failed ?? 0
            self.downloadTask = nil
            self.download = nil
            self.updateIdleTimer()
        }
    }

    func stopICloudDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        download = nil
        updateIdleTimer()
    }

    static let downloadsInFlight = 3

    private func runDownload(bursts: [[String]], pendingIDs: Set<String>) async {
        var i = 0
        while i < bursts.count {
            var batch: [[String]] = []
            var batchCount = 0
            while i < bursts.count, batch.isEmpty || batchCount < 12 {
                batch.append(bursts[i])
                batchCount += bursts[i].count
                i += 1
            }
            let flat = batch.flatMap { $0 }
            download?.inFlight = min(Self.downloadsInFlight, flat.filter { pendingIDs.contains($0) }.count)
            let results = await PhotoAnalyzer.analyzeMany(
                flat.map { index.assets[$0] },
                allowNetwork: true,
                maxConcurrent: Self.downloadsInFlight
            ) { [weak self] position, outcome in
                guard pendingIDs.contains(flat[position]) else { return }
                await self?.countDownloaded(failed: outcome.analysis == nil)
            }
            if Task.isCancelled { return }

            var outcomes: [[AnalysisOutcome]] = []
            var offset = 0
            for burst in batch {
                let slice = Array(results[offset..<(offset + burst.count)])
                // A photo that couldn't be fetched stays "only in iCloud", so it's still
                // counted and Download can try it again. Nothing retries it automatically.
                outcomes.append(zip(burst, slice).map { id, outcome -> AnalysisOutcome in
                    pendingIDs.contains(id) && outcome.analysis == nil ? .needsICloud : outcome
                })
                offset += burst.count
            }
            store(batch, outcomes)
            await regroupInBackground()
            if Task.isCancelled { return }
        }
    }

    /// Possible copies that needed an original from iCloud: downloaded and checked now.
    /// One that still can't be fetched stays waiting, for Download to try again.
    private func checkCopiesInICloud(_ pending: [CopyCheck]) async {
        for check in pending {
            if Task.isCancelled { return }
            guard let infoA = index.info[check.a], let infoB = index.info[check.b],
                  let a = index.assets[check.a], let b = index.assets[check.b] else { continue }
            download?.inFlight = 1
            let verdict = await DuplicateFinder.check(a, b, allowNetwork: true)
            if Task.isCancelled { return }
            let settled = verdict != nil && verdict != .needsICloud
            if let verdict, settled {
                copies[DuplicateFinder.key(infoA, infoB)] = CopyCheck(a: check.a, b: check.b, verdict: verdict)
                markDirty(.copies)
            }
            countDownloaded(failed: !settled)
        }
        download?.inFlight = 0
        duplicateGroups = duplicateSets()
        groupsChanged()
    }

    private func countDownloaded(failed: Bool) {
        download?.done += 1
        if failed { download?.failed += 1 }
    }

    // MARK: - Summaries

    func refreshSummaries() {
        let review = groups.filter { needsReview($0) }
        reviewGroupCount = review.count
        keptGroupCount = groups.filter { $0.status == .kept }.count
        beforeCutoffGroupCount = groups.filter { $0.status == .toReview && !needsReview($0) }.count
        reclaimableBytes = review.reduce(Int64(0)) { sum, g in
            let keep = defaultKeepers(g)
            return sum + g.memberIDs.filter { !keep.contains($0) }.reduce(Int64(0)) { $0 + size($1) }
        }

        let duplicateReview = duplicateGroups.filter { needsReview($0) }
        let duplicateOlder = duplicateGroups.filter { $0.status == .toReview && !needsReview($0) }
        duplicateSetsForReview = duplicateReview.count
        duplicateSetsBeforeCutoff = duplicateOlder.count
        keptDuplicateSets = duplicateGroups.filter { $0.status == .kept }.count
        let removable = newlyRemoved(by: duplicateReview)
        duplicatesToRemove = removable.count
        duplicatesToRemoveBytes = removable.reduce(Int64(0)) { $0 + size($1) }
        beforeCutoffDuplicatesToRemove = newlyRemoved(by: duplicateOlder).count

        var count = 0
        var bytes: Int64 = 0
        var estimates = false
        var smaller = 0
        for (id, raw) in sizes {
            guard index.info[id] != nil, !toDelete.contains(id), state.reviewed[[id]] == nil else { continue }
            guard abs(raw) >= state.largeMinBytes else {
                smaller += 1
                continue
            }
            count += 1
            bytes += abs(raw)
            if raw < 0 { estimates = true }
        }
        largeCount = count
        smallerItemCount = smaller
        largeBytes = bytes
        keptLargeCount = keptLargeItems().count
        largeHasEstimates = estimates
        cartBytes = toDelete.reduce(Int64(0)) { $0 + size($1) }
        cartEstimatedCount = toDelete.filter { isSizeEstimated($0) }.count
        cartSizesPending = toDelete.contains { sizes[$0] == nil && index.info[$0] != nil }
        updateBadge()
    }

    /// Copies the default keepers of these sets would newly put on the delete list.
    private func newlyRemoved(by sets: [PhotoGroup]) -> Set<String> {
        var result = Set<String>()
        for g in sets {
            let keep = defaultKeepers(g)
            for id in g.memberIDs where !keep.contains(id) && !toDelete.contains(id) { result.insert(id) }
        }
        return result
    }

    /// What the Remove Duplicates button does now: the For Review sets, or if none, the older ones.
    var removableNow: Int { duplicatesToRemove > 0 ? duplicatesToRemove : beforeCutoffDuplicatesToRemove }

    // MARK: - App icon count

    nonisolated static let refreshTaskID = "com.toomanyselfies.app.k7q3.refresh"

    /// Puts what Home counts on the app icon: groups and large items for review, duplicates
    /// to remove, and, unless switched off, items ready to delete.
    private func updateBadge() {
        // Until then the counts read zero, which isn't the same as "nothing waiting".
        guard summariesReady else { return }
        var count = 0
        if state.badgeEnabled {
            count = reviewGroupCount + largeCount + duplicatesToRemove + (state.badgeIncludesCart ? cartCount : 0)
        }
        guard count != lastBadge else { return }
        lastBadge = count
        // Without permission this does nothing.
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
    }

    /// The count is wanted and iOS allows it. Checked rather than remembered: Badges can
    /// be switched off in iOS Settings at any time.
    func badgeAllowed() async -> Bool {
        guard state.badgeEnabled else { return false }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized && settings.badgeSetting == .enabled
    }

    /// Turning it on asks iOS for permission to badge the icon: no alerts, no sounds.
    /// iOS shows its prompt once; after a "Don't Allow" only iOS Settings can change it.
    func setBadgeEnabled(_ on: Bool) async -> BadgeOutcome {
        guard on else {
            updateState { $0.badgeEnabled = false }
            updateBadge()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
            return .off
        }
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.badge])) ?? false
        let settings = await center.notificationSettings()
        let allowed = granted && settings.badgeSetting == .enabled
        updateState { $0.badgeEnabled = allowed }
        updateBadge()
        return allowed ? .on : .blockedInSettings
    }

    func setBadgeIncludesCart(_ on: Bool) {
        updateState { $0.badgeIncludesCart = on }
        updateBadge()
    }

    /// Onboarding: the count was offered, and taken or skipped.
    func finishBadgeIntro() {
        updateState { $0.badgeAsked = true }
    }

    // MARK: - Background refresh

    /// Asks iOS to wake the app some time later to bring the count up to date. iOS picks
    /// the moment. Pointless without the count, so not asked for then.
    func scheduleBackgroundRefresh() async {
        guard await badgeAllowed() else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// iOS has woken the app off screen: scan what's new and update the count. Does nothing
    /// without the count to show for it — the next launch scans just the same.
    func backgroundRefresh() async {
        guard isAuthorized, state.firstReadDone else { return }
        guard await badgeAllowed(), scanTask == nil else { return }
        scanGeneration += 1
        let generation = scanGeneration
        scanIsBackground = true
        isScanning = true
        let task = Task { [weak self] in
            await self?.runScan(background: true)
            guard let self, self.scanGeneration == generation else { return }
            self.scanTask = nil
            self.scanIsBackground = false
            self.isScanning = false
        }
        scanTask = task
        // iOS allows about half a minute. Stop short of it, so there's time to save.
        let deadline = Task {
            try? await Task.sleep(for: .seconds(20))
            task.cancel()
        }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        deadline.cancel()
        // Cut short or not, count what was found. Unless the app has come on screen
        // meanwhile and taken over with a scan of its own.
        guard scanGeneration == generation else { return }
        refreshSummaries()
        saveNow(synchronously: true)
        await scheduleBackgroundRefresh()
    }

    // MARK: - Status text

    var scanStatusText: String? {
        switch scan.phase {
        case .idle:
            return nil
        case .indexing:
            return "Reading your library…"
        case .measuring:
            return "Measuring file sizes… \(Format.number(scan.done)) of \(Format.number(scan.total))"
        case .analyzing:
            var text = "Looking for similar photos… \(Format.number(scan.done)) of \(Format.number(scan.total))"
            if let eta = scan.eta { text += " · ~\(Format.eta(eta))" }
            return text
        case .complete:
            // "found" counts every group, including ones already decided or kept.
            return scanJustCompleted
                ? "✓ Scan complete · \(Format.plural(groups.count, "group")) found · \(Format.number(reviewGroupCount)) for review"
                : nil
        }
    }

    // MARK: - Persistence

    private func updateState(_ change: (inout AppState) -> Void) {
        change(&state)
        toDelete = Self.deletions(in: state)
        markDirty(.state)
    }

    private func markDirty(_ file: Persistence.File) {
        dirty.insert(file)
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.saveNow()
        }
    }

    func saveNow(synchronously: Bool = false) {
        saveTask?.cancel()
        saveTask = nil
        let files = dirty
        dirty.removeAll()
        guard !files.isEmpty else { return }
        let state = self.state
        let records = self.records
        let sizes = self.sizes
        let copies = self.copies
        let write = {
            for file in files {
                switch file {
                case .state: Persistence.save(state, file: .state)
                case .records: Persistence.save(records, file: .records)
                case .sizes: Persistence.save(sizes, file: .sizes)
                case .copies: Persistence.save(copies, file: .copies)
                }
            }
        }
        if synchronously {
            write()
        } else {
            Task.detached(priority: .utility) { write() }
        }
    }
}

/// Builds the similar-photo groups from a snapshot of the library, scan records and the
/// user's choices. A value with no ties to the model, so it can run off the main thread.
struct Grouper: @unchecked Sendable {
    let index: LibraryIndex
    let records: [String: PhotoRecord]
    let kept: Set<String>
    let reviewed: [Set<String>: GroupKind]
    /// Feature-print distance at or under which two photos look alike.
    let threshold: Float
    /// Max seconds between two shots for them to be grouped.
    let window: Double
    let revision: Int

    func isAnalyzed(_ burst: [String]) -> Bool {
        for (i, id) in burst.enumerated() {
            guard let r = records[id] else { return false }
            if r.previousID != (i == 0 ? nil : burst[i - 1]) { return false }
            if r.revision != revision { return false }
            if let info = index.info[id], info.modified != r.modified { return false }
        }
        return true
    }

    /// Groups = photos that look alike AND were taken close together, merged
    /// transitively (union-find), so alternating angles (A, B, A, B) stay together.
    /// Burst-mode shots (same `burstIdentifier`) always group. Newest first.
    func groups() -> [PhotoGroup] {
        var result: [PhotoGroup] = []
        for burst in index.bursts where isAnalyzed(burst) {
            let n = burst.count
            var parent = Array(0..<n)
            func find(_ x: Int) -> Int {
                var root = x
                while parent[root] != root { root = parent[root] }
                var node = x
                while parent[node] != root {
                    let next = parent[node]
                    parent[node] = root
                    node = next
                }
                return root
            }
            func union(_ a: Int, _ b: Int) {
                let ra = find(a), rb = find(b)
                if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
            }

            let infos = burst.map { index.info[$0] }
            for i in 1..<n {
                guard let record = records[burst[i]], let date = infos[i]?.date else { continue }
                for (k, distance) in record.neighbors.enumerated() {
                    let j = i - 1 - k
                    guard j >= 0, let other = infos[j]?.date else { break }
                    if date.timeIntervalSince(other) > window { break }
                    if distance <= threshold { union(i, j) }
                }
                if let burstID = infos[i]?.burstIdentifier {
                    for j in 0..<i where infos[j]?.burstIdentifier == burstID { union(i, j) }
                }
            }

            var components: [Int: [String]] = [:]
            for i in 0..<n { components[find(i), default: []].append(burst[i]) }
            for root in components.keys.sorted() {
                if let ids = components[root], ids.count > 1 { result.append(makeGroup(ids)) }
            }
        }
        result.sort { $0.date > $1.date }
        return result
    }

    private func makeGroup(_ ids: [String]) -> PhotoGroup {
        let maxSharp = ids.compactMap { records[$0]?.sharpness }.max() ?? 0
        // Of the photos tied for the top score (within `bestTieTolerance`), a favorite is
        // Best, then the most recent. `ids` is oldest first.
        let scores = ids.map { Self.breakdown(records[$0], maxSharpness: maxSharp).total }
        let top = scores.max() ?? 0
        let tied = ids.indices.filter { scores[$0] >= top - AppModel.bestTieTolerance }
        let bestIndex = tied.last { index.assets[ids[$0]]?.isFavorite == true } ?? tied.last
        let best = bestIndex.map { ids[$0] } ?? ids[0]
        return PhotoGroup(
            id: ids[0],
            kind: .similar,
            memberIDs: ids,
            date: index.info[ids[0]]?.date ?? .distantPast,
            suggestedKeeperID: best,
            maxSharpness: maxSharp,
            status: PhotoGroup.status(of: ids, kept: kept, reviewed: reviewed)
        )
    }

    static func breakdown(_ record: PhotoRecord?, maxSharpness: Float) -> ScoreBreakdown {
        guard let r = record else { return ScoreBreakdown(analyzed: false) }
        return ScoreBreakdown(
            look: r.aesthetics,
            faceQuality: r.faceQuality,
            eyesClosed: r.eyesClosed,
            relativeSharpness: maxSharpness > 0 ? r.sharpness / maxSharpness : nil,
            unavailable: r.failed || r.needsICloud
        )
    }
}

/// Keeps scan results usable when photos are deleted.
///
/// A record holds the id of the photo before it in its burst and the visual distances to
/// the few photos before that. Delete one of those and the record no longer lines up, which
/// would send the whole burst back through Vision. But the distances to the photos that
/// are left are still right, so the deleted photo's entry is dropped instead.
enum RecordRepair {
    /// New versions of the records that need changing; empty when nothing was deleted.
    /// A record that can't be patched with certainty is left alone and gets re-analyzed.
    static func repairs(records: [String: PhotoRecord], index: LibraryIndex) -> [String: PhotoRecord] {
        let known = index.info
        guard records.keys.contains(where: { known[$0] == nil }) else { return [:] }

        var repairs: [String: PhotoRecord] = [:]
        for burst in index.bursts {
            for (i, id) in burst.enumerated() {
                guard let record = records[id] else { continue }
                // The photos it was compared with, nearest first, as they were when analyzed.
                var compared: [String] = []
                var cursor = record.previousID
                while compared.count < record.neighbors.count, let earlier = cursor {
                    compared.append(earlier)
                    cursor = records[earlier]?.previousID
                }
                guard compared.count == record.neighbors.count,
                      compared.contains(where: { known[$0] == nil }) else { continue }

                var survivors: [String] = []
                var distances: [Float] = []
                for (k, earlier) in compared.enumerated() where known[earlier] != nil {
                    survivors.append(earlier)
                    distances.append(record.neighbors[k])
                }
                // Deleting can also split a burst, so only as far back as it now goes; and
                // the survivors must be exactly the photos now before this one.
                let count = min(survivors.count, i)
                guard i == 0 || count > 0,
                      (0..<count).allSatisfy({ survivors[$0] == burst[i - 1 - $0] }) else { continue }

                var repaired = record
                repaired.previousID = i == 0 ? nil : burst[i - 1]
                repaired.neighbors = Array(distances.prefix(count))
                repairs[id] = repaired
            }
        }
        return repairs
    }
}
