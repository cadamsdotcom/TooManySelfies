import SwiftUI

/// Steps through similar-photo groups, or duplicate sets, one at a time.
struct SimilarReviewView: View {
    var kind: GroupKind = .similar
    /// Opened by tapping a group in a list: review it, then go back.
    /// nil (Review Many): step through every group to review, newest first.
    var startID: String? = nil
    @Environment(AppModel.self) private var model
    @State private var currentID: String?
    /// Groups reviewed (or jumped away from) here, latest last, with what each review changed.
    @State private var history: [(id: String, undo: AppModel.ReviewUndo?)] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: String?
    @State private var keepers: Set<String> = []
    @State private var started = false
    /// Review Many found nothing For Review, so it runs on through the groups from before
    /// the cutoff as though there were none.
    @State private var ignoringCutoff = false
    @State private var place: String?
    /// Bumped on each long-press, for its haptic.
    @State private var longPresses = 0
    /// Bumped on each tap that flips a photo between keep and delete, for its haptic:
    /// the only other sign is the small pill.
    @State private var toggles = 0
    @State private var showScore = false
    /// The current page is zoomed in: paging is off so a drag pans the photo.
    @State private var zoomed = false
    /// The pager's own scroll position, synced with `selection` both ways.
    /// (Two scroll views bound to one value don't reliably follow each other.)
    @State private var pageID: String?
    @State private var pagerUserScrolling = false

    private var group: PhotoGroup? { currentID.flatMap { model.group(id: $0, kind: kind) } }

    var body: some View {
        Group {
            if let group {
                content(group)
            } else {
                caughtUp
            }
        }
        .navigationTitle(group.map { $0.date.formatted(.dateTime.month(.wide).year()) } ?? kind.listTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ScanRing()
                // Only once there's a decision to undo, and not on the all-done screen.
                if !history.isEmpty, group != nil {
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }
                }
                // Only when stepping through: a group opened on its own goes back when decided.
                if startID == nil { monthMenu }
            }
            CartToolbarItem()
        }
        .onAppear {
            guard !started else { return }
            started = true
            if startID == nil, model.onlyBeforeCutoffLeft(kind) { ignoringCutoff = true }
            load(startID.flatMap { model.group(id: $0, kind: kind) } ?? next(after: nil))
        }
        .onChange(of: model.groups(kind)) {
            // New groups found by the scan while we were "caught up".
            if group == nil, let next = next(after: nil) { load(next) }
        }
    }

    // MARK: Group screen

    @ViewBuilder
    private func content(_ group: PhotoGroup) -> some View {
        let members = group.memberIDs
        let dates = members.map { model.info($0)?.date ?? group.date }
        let favorites = Set(members.filter { model.isFavorite($0) })
        let current = selection.flatMap { members.contains($0) ? $0 : nil } ?? group.suggestedKeeperID

        VStack(spacing: 0) {
            header(group)

            let pages = members.filter { model.asset($0) != nil }
            if !pages.isEmpty {
                // Paging pager: swipe for the next photo, with a bounce at the ends.
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(pages.enumerated()), id: \.element) { position, id in
                            if let asset = model.asset(id), asset.mediaType == .video {
                                // A video copy: tap plays it. Keep or delete with the pill
                                // below, the thumbnails, or a long press there.
                                VideoPreview(asset: asset, isCurrent: id == current)
                                    // Clear of the Keep/Delete pill over the bottom of the pager.
                                    .padding(.bottom, 56)
                                    .containerRelativeFrame([.horizontal, .vertical])
                            } else if let asset = model.asset(id) {
                                ZoomablePhoto(
                                    asset: asset,
                                    onTap: { toggle(id) },
                                    onLongPress: { keepOnly(id) },
                                    isCurrent: id == current,
                                    onZoomChange: { if id == current { zoomed = $0 } },
                                    accessibilityText: photoDescription(id, group, favorites: favorites)
                                        + ". Double-tap to \(keepers.contains(id) ? "delete" : "keep") it.",
                                    longPressActionName: "Keep only this",
                                    neighbors: [position - 1, position + 1]
                                        .filter { pages.indices.contains($0) }
                                        .compactMap { model.asset(pages[$0]) }
                                )
                                .containerRelativeFrame([.horizontal, .vertical])
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $pageID)
                .scrollIndicators(.hidden)
                .scrollDisabled(zoomed)
                .id(group.id)
                .onChange(of: current) { zoomed = false }
                // Selection changed from outside the pager (scrub bar, timeline, thumbnail
                // tap): jump straight there, with no paging animation.
                .onChange(of: current, initial: true) {
                    guard pageID != current else { return }
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) { pageID = current }
                }
                // Only user scrolls feed back, not the animation from syncing to `selection`.
                .onScrollPhaseChange { _, phase in
                    pagerUserScrolling = phase == .interacting || phase == .decelerating
                }
                .onChange(of: pageID) {
                    if pagerUserScrolling, let pageID, pageID != selection { selection = pageID }
                }
                .sensoryFeedback(.impact, trigger: longPresses)
                .sensoryFeedback(.selection, trigger: toggles)
                // The badges swallow taps rather than letting them through to the photo.
                .overlay(alignment: .topLeading) { badges(current, group).blocksTaps() }
                // The pill takes the same tap and hold as the photo. VoiceOver reads it,
                // and offers both actions, as part of the photo.
                .overlay(alignment: .bottom) {
                    keepPill(current)
                        .modifier(PhotoTaps(
                            onTap: { toggle(current) },
                            onLongPress: { keepOnly(current) }
                        ))
                        .accessibilityHidden(true)
                }
                    .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }

            Text("Swipe to browse · Tap to keep/delete · Hold to keep only this")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 6)

            GroupTimeline(
                ids: members,
                dates: dates,
                selection: $selection,
                keepers: keepers,
                favorites: favorites,
                place: place,
                timeZone: { CaptureTime.shared.zone(for: model.asset($0)) }
            )
            .padding(.top, 8)
            .task(id: group.id) {
                place = nil
                let assets = members.compactMap { model.asset($0) }
                place = await PlaceNames.shared.name(for: assets)
                await CaptureTime.shared.load(assets)
            }

            ThumbStrip(
                ids: members,
                dates: dates,
                selection: $selection,
                keepers: keepers,
                favorites: favorites,
                suggested: group.suggestedKeeperID,
                describe: { photoDescription($0, group, favorites: favorites) }
            )
            .id(group.id)
            .padding(.bottom, 8)

            bottomBar(group)
        }
    }

    private func header(_ group: PhotoGroup) -> some View {
        let kept = keepers.intersection(group.memberIDs).count
        return VStack(spacing: 2) {
            ReviewProgressText(group: group, ignoringCutoff: ignoringCutoff)
            Text("Keeping \(kept) of \(group.memberIDs.count)")
                .fontWeight(.semibold)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .padding(.vertical, 6)
    }

    /// "Photo 3 of 9, keeping, Best, favorite": one photo's state, for VoiceOver.
    private func photoDescription(_ id: String, _ group: PhotoGroup, favorites: Set<String>) -> String {
        var parts: [String] = []
        if let i = group.memberIDs.firstIndex(of: id) {
            parts.append("Photo \(i + 1) of \(group.memberIDs.count)")
        }
        parts.append(keepers.contains(id) ? "keeping" : "deleting")
        if id == group.suggestedKeeperID { parts.append("Best") }
        if favorites.contains(id) { parts.append("favorite") }
        return parts.joined(separator: ", ")
    }

    /// Scrolls sideways only when the badges don't fit (narrow phone, several warnings).
    private func badges(_ id: String, _ group: PhotoGroup) -> some View {
        ViewThatFits(in: .horizontal) {
            badgeRow(id, group)
            ScrollView(.horizontal, showsIndicators: false) { badgeRow(id, group) }
        }
    }

    private func badgeRow(_ id: String, _ group: PhotoGroup) -> some View {
        HStack(spacing: 6) {
            if let i = group.memberIDs.firstIndex(of: id) {
                Badge(text: "\(i + 1)/\(group.memberIDs.count)", systemImage: "photo")
                    .monospacedDigit()
                    .accessibilityLabel("Photo \(i + 1) of \(group.memberIDs.count)")
            }
            // Tap to see what the "Best" pick is based on.
            Button {
                showScore = true
            } label: {
                Group {
                    if id == group.suggestedKeeperID {
                        Badge(text: "Best", systemImage: "star.fill", color: .yellow)
                    } else {
                        Badge(text: "Why not Best?", systemImage: "info.circle")
                    }
                }
                .tallerHitArea(10)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Explains how Best is picked")
            .popover(isPresented: $showScore) {
                BestExplainer(group: group, id: id)
                    .presentationCompactAdaptation(.popover)
            }
            if model.isFavorite(id) {
                Badge(text: "Favorite", systemImage: "heart.fill", color: .pink)
            }
            if model.record(id)?.eyesClosed == true {
                Badge(text: "Eyes closed?", systemImage: "eye.slash", color: .orange)
            }
            if model.isBlurry(id, in: group) {
                Badge(text: "Blurry", systemImage: "camera.filters", color: .orange)
            }
        }
        .padding(10)
    }

    private func keepPill(_ id: String) -> some View {
        let keep = keepers.contains(id)
        return Label(keep ? "Keep" : "Delete", systemImage: keep ? "checkmark" : "xmark")
            .font(.subheadline.bold())
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(keep ? Color.green : Color.red, in: Capsule())
            .foregroundStyle(.white)
            .padding(12)
            .animation(.snappy(duration: 0.15), value: keep)
    }

    private func bottomBar(_ group: PhotoGroup) -> some View {
        let members = Set(group.memberIDs)
        let keepCount = keepers.intersection(members).count
        let allKept = keepCount == members.count
        // A group opened by tapping it in a list goes back there, so "Done".
        let then = startID != nil ? "Done" : "Next"
        // Nothing is deleted here: the rest are marked for the Review & Delete list.
        return HStack(spacing: 12) {
            Button {
                apply(group, keeping: members)
            } label: {
                Text("Keep All").frame(maxWidth: allKept ? .infinity : nil)
            }
            .buttonStyle(.action(.quiet))
            // With every photo kept the two buttons would do the same thing, so the
            // second one slides away and Keep All takes the whole bar.
            if !allKept {
                Button {
                    apply(group, keeping: keepers.intersection(members))
                } label: {
                    Text(keepCount == 0 ? "Keep None & \(then)" : "Keep \(keepCount) & \(then)")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.action(.destructive))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: allKept)
    }

    // MARK: Menus

    /// Months that still have groups to review. Hidden when there are none.
    @ViewBuilder
    private var monthMenu: some View {
        let months = model.reviewMonths(kind, ignoringCutoff: ignoringCutoff)
        if !months.isEmpty {
            Menu {
                ForEach(months, id: \.start) { month in
                    Button("\(month.start.formatted(.dateTime.month(.wide).year())) · \(month.count)") {
                        if let current = currentID { history.append((id: current, undo: nil)) }
                        load(model.firstReviewGroup(inMonthOf: month.start, kind: kind, ignoringCutoff: ignoringCutoff))
                    }
                }
            } label: {
                Image(systemName: "calendar")
            }
            .accessibilityLabel("Jump to Month")
        }
    }

    // MARK: Caught up

    private var caughtUp: some View {
        AllDone(detail: model.isScanning ? "More groups will appear as the scan continues." : nil) {
            if model.cartCount > 0 {
                NavigationLink(value: Route.checkout) {
                    Text("Review & Delete \(Format.plural(model.cartCount, "item"))")
                }
                .buttonStyle(.action(.destructive))
            }
        }
    }

    // MARK: Actions

    private func load(_ group: PhotoGroup?) {
        currentID = group?.id
        guard let group else { return }
        keepers = model.defaultKeepers(group)
        selection = group.suggestedKeeperID
    }

    private func next(after id: String?) -> PhotoGroup? {
        model.nextGroup(after: id, kind: kind, ignoringCutoff: ignoringCutoff)
    }

    private func toggle(_ id: String) {
        toggles += 1
        if keepers.contains(id) { keepers.remove(id) } else { keepers.insert(id) }
    }

    private func keepOnly(_ id: String) {
        longPresses += 1
        keepers = [id]
    }

    private func apply(_ group: PhotoGroup, keeping kept: Set<String>) {
        // Opened by tapping it in a list (Similar Photos or checkout): save and go back.
        let revisiting = startID != nil
        history.append((id: group.id, undo: model.review(group, keepers: kept)))
        if revisiting {
            _ = model.path.popLast()
            return
        }
        load(next(after: group.id))
    }

    /// Back to the last group reviewed here, with what was kept before put back (as Undo
    /// does for large items).
    private func undo() {
        guard let last = history.popLast() else { return }
        if let undo = last.undo {
            model.undoReview(undo)
            load(model.group(id: last.id, kind: kind) ?? model.group(key: undo.key, kind: kind))
        } else {
            load(model.group(id: last.id, kind: kind))
        }
    }
}

/// Explains the "Best" pick: this photo's score, part by part, next to the Best
/// photo's (or, for the Best photo, next to the runner-up's).
private struct BestExplainer: View {
    @Environment(AppModel.self) private var model
    let group: PhotoGroup
    let id: String

    var body: some View {
        if group.kind == .duplicates {
            copies
        } else {
            scored
        }
    }

    /// Copies are identical, so there's nothing to score.
    private var copies: some View {
        let isBest = id == group.suggestedKeeperID
        let favorite = model.isFavorite(group.suggestedKeeperID)
        return VStack(alignment: .leading, spacing: 10) {
            Text(isBest ? "Why this one is Best" : "Why this one isn't Best")
                .font(.headline)
            Text(favorite
                 ? (isBest ? "Every copy is identical, and this one is a favorite." : "Every copy is identical, and Best is a favorite.")
                 : (isBest ? "Every copy is identical, and this is the newest." : "Every copy is identical, and Best is the newest."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Copies are identical pixel for pixel (videos: byte for byte), so they aren't scored. A favorite is Best; otherwise the newest copy is. Favorites are kept by default.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 330)
    }

    @ViewBuilder
    private var scored: some View {
        let scores = Dictionary(uniqueKeysWithValues: group.memberIDs.map {
            ($0, model.scoreBreakdown($0, maxSharpness: group.maxSharpness))
        })
        let ranked = group.memberIDs.sorted { (scores[$0]?.total ?? 0) > (scores[$1]?.total ?? 0) }
        let isBest = id == group.suggestedKeeperID
        let otherID = isBest ? ranked.first { $0 != id } : group.suggestedKeeperID
        let this = scores[id] ?? ScoreBreakdown(analyzed: false)
        let other = otherID.flatMap { scores[$0] }
        let rank = (ranked.firstIndex(of: id) ?? 0) + 1

        VStack(alignment: .leading, spacing: 10) {
            Text(isBest ? "Why this one is Best" : "Why this one isn't Best")
                .font(.headline)
            Text(summary(this: this, other: other, isBest: isBest, tiedWith: scores.filter {
                $0.key != id && abs($0.value.total - this.total) <= AppModel.bestTieTolerance
            }.count, bestIsFavorite: model.isFavorite(group.suggestedKeeperID)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if this.analyzed {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        Text("This").gridColumnAlignment(.trailing)
                        Text(isBest ? "Next" : "Best").gridColumnAlignment(.trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Divider()
                    row("Faces", faceDetail(this), this.facePoints, other?.facePoints)
                    row("Eyes", eyesDetail(this), this.eyesPoints, other?.eyesPoints)
                    row("Sharpness", sharpnessDetail(this), this.sharpnessPoints, other?.sharpnessPoints)
                    row("Overall look", lookDetail(this), this.lookPoints, other?.lookPoints)
                    if this.unavailable || other?.unavailable == true {
                        row("Not analyzed", this.unavailable ? "Only in iCloud, or failed" : "—",
                            this.unavailablePoints, other?.unavailablePoints)
                    }
                    Divider()
                    GridRow {
                        Text("Total").fontWeight(.semibold)
                        points(this.total).fontWeight(.semibold)
                        points(other?.total).fontWeight(.semibold)
                    }
                }
            }

            Text("Rank \(rank) of \(group.memberIDs.count). Points add up and the highest total is Best. Faces count most, then sharpness; closed eyes lose a point. Favorites are kept by default, and win ties for Best.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 330)
    }

    private func row(_ name: String, _ detail: String, _ mine: Float, _ theirs: Float?) -> some View {
        GridRow {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline)
                Text(detail).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            points(mine)
            points(theirs).foregroundStyle(.secondary)
        }
    }

    private func points(_ value: Float?) -> some View {
        let text: String
        if let value {
            text = abs(value) < 0.005 ? "0" : String(format: "%+.2f", value).replacingOccurrences(of: "-", with: "−")
        } else {
            text = "—"
        }
        return Text(text).font(.subheadline).monospacedDigit()
    }

    private func faceDetail(_ s: ScoreBreakdown) -> String {
        guard let q = s.faceQuality else { return "No faces found" }
        return "\(Int((q * 100).rounded()))% face quality: focus, light, pose"
    }

    private func eyesDetail(_ s: ScoreBreakdown) -> String {
        if s.eyesClosed { return "Look closed" }
        return s.faceQuality == nil ? "No faces found" : "Open"
    }

    private func sharpnessDetail(_ s: ScoreBreakdown) -> String {
        guard let r = s.relativeSharpness else { return "Not measured" }
        if r >= 0.995 { return "Sharpest in the group" }
        return "\(Int((r * 100).rounded()))% as sharp as the sharpest"
    }

    private func lookDetail(_ s: ScoreBreakdown) -> String {
        guard s.look != nil else { return "Not available on this iOS" }
        return "Apple's rating of composition and exposure"
    }

    /// One sentence on the biggest difference between the winner and the loser.
    /// `tiedWith`: how many other photos score the same as this one (within the tie tolerance).
    private func summary(
        this: ScoreBreakdown, other: ScoreBreakdown?, isBest: Bool, tiedWith: Int, bestIsFavorite: Bool
    ) -> String {
        guard this.analyzed else { return "This photo hasn't been analyzed yet, so it can't be Best." }
        guard let other else { return "It's the only photo that could be scored." }
        let winner = isBest ? this : other
        let loser = isBest ? other : this
        if abs(winner.total - loser.total) <= AppModel.bestTieTolerance {
            // Ties go to a favorite, then to the most recent photo.
            if bestIsFavorite {
                guard isBest else { return "It's tied with Best. Best is a favorite, so it's picked." }
                return "Picked as Best: it's tied with \(Format.plural(tiedWith, "other photo")), and it's a favorite."
            }
            // Otherwise Best's ties are all earlier photos.
            guard isBest else { return "It's tied with Best. The latest is picked as Best." }
            return tiedWith > 1
                ? "Picked as Best: it's tied with \(tiedWith) earlier photos, and it's the latest."
                : "Picked as Best: it's tied with an earlier photo, and it's the later one."
        }
        let reasons: [(String, Float)] = [
            ("better-captured faces", winner.facePoints - loser.facePoints),
            ("eyes being open", winner.eyesPoints - loser.eyesPoints),
            ("sharpness", winner.sharpnessPoints - loser.sharpnessPoints),
            ("overall look", winner.lookPoints - loser.lookPoints),
            ("being fully analyzed", winner.unavailablePoints - loser.unavailablePoints),
        ]
        let main = reasons.max { $0.1 < $1.1 }!.0
        return isBest
            ? "It beats the next best mainly on \(main)."
            : "Best beats it mainly on \(main)."
    }
}

/// "3 left this month · 120 for review in total". Its own view so that toggling
/// keepers doesn't recount the month's groups.
private struct ReviewProgressText: View {
    @Environment(AppModel.self) private var model
    let group: PhotoGroup
    var ignoringCutoff = false

    var body: some View {
        if group.status == .kept {
            Text("Kept earlier")
        } else {
            Text("\(model.reviewCount(inMonthOf: group.date, kind: group.kind, ignoringCutoff: ignoringCutoff)) left this month · \(model.reviewCount(group.kind, ignoringCutoff: ignoringCutoff)) for review in total")
        }
    }
}

private extension View {
    /// Taps here go nowhere, instead of through to the photo underneath.
    func blocksTaps() -> some View {
        contentShape(Rectangle()).onTapGesture {}
    }
}

extension GroupKind {
    var listTitle: String {
        switch self {
        case .similar: "Similar Photos"
        case .duplicates: "Duplicates"
        case .large: "Large Items"
        }
    }
}

/// Every similar-photo group (or duplicate set), by month, before stepping through them
/// one at a time.
struct SimilarListView: View {
    var kind: GroupKind = .similar
    @Environment(AppModel.self) private var model
    @State private var confirmRemove = false
    /// Scroll position for the month scrubber. Read only by the scrubber, so scrolling
    /// doesn't redraw the list.
    @State private var scrub = ScrubState()

    var body: some View {
        let all = model.groups(kind)
        let review = all.filter { model.needsReview($0) }
        let older = all.filter { $0.status == .toReview && !model.needsReview($0) }
        let kept = all.filter { $0.status == .kept }
        // One run of months, newest first. The cutoff can fall inside a month, which then
        // appears on both sides of the "Before cutoff" marker.
        let reviewMonths = byMonth(review)
        let olderMonths = byMonth(older)
        let months = reviewMonths + olderMonths
        let cutoff = model.state.reviewCutoff
        ScrollViewReader { proxy in
            List {
                if !kept.isEmpty {
                    CollapsibleSection(title: "Kept", count: kept.count) {
                        ForEach(kept) { group in
                            row(group)
                                .swipeActions {
                                    Button("Review Again") { model.unreview(group.key) }
                                        .tint(.orange)
                                }
                        }
                    }
                }
                if !review.isEmpty {
                    ListMarker(title: "For Review", count: review.count)
                }
                ForEach(reviewMonths, id: \.start) { month in
                    Section(month.start.formatted(.dateTime.month(.wide).year())) {
                        ForEach(month.groups) { row($0) }
                    }
                }
                if !older.isEmpty {
                    ListMarker(
                        title: "Before cutoff",
                        count: older.count,
                        detail: cutoff.map { "Older than \($0.formatted(date: .abbreviated, time: .omitted))." }
                    )
                }
                ForEach(olderMonths, id: \.start) { month in
                    Section(month.start.formatted(.dateTime.month(.wide).year())) {
                        ForEach(month.groups) { row($0) }
                    }
                }
            }
            .listStyle(.plain)
            // With several months the scrubber stands in for the scroll indicator.
            .scrollIndicators(months.count > 1 ? .hidden : .automatic)
            // A list still coasting from a flick ignores a jump. Turning scrolling off
            // stops the coast; the scrubber does this once a drag on it changes month.
            .scrollDisabled(scrub.jumping)
            .onScrollGeometryChange(for: Double.self) { geometry in
                let range = geometry.contentSize.height + geometry.contentInsets.top
                    + geometry.contentInsets.bottom - geometry.containerSize.height
                guard range > 1 else { return -1 }
                let fraction = (geometry.contentOffset.y + geometry.contentInsets.top) / range
                return (min(1, max(0, fraction)) * 200).rounded() / 200
            } action: { _, fraction in
                scrub.fraction = fraction < 0 ? nil : fraction
            }
            .onScrollPhaseChange { _, phase in
                scrub.scrollPhaseChanged(moving: phase != .idle)
            }
            .overlay {
                if months.count > 1 {
                    MonthScrubber(
                        months: months.compactMap { month in
                            month.groups.first.map {
                                MonthScrubber.Month(start: month.start, firstID: $0.id, count: month.groups.count)
                            }
                        },
                        state: scrub,
                        jump: { id in
                            if scrub.jumping {
                                proxy.scrollTo(id, anchor: .top)
                            } else {
                                scrub.jumping = true
                                // After the list has taken in that scrolling is off.
                                DispatchQueue.main.async { proxy.scrollTo(id, anchor: .top) }
                            }
                        }
                    )
                }
            }
            .overlay {
                if months.isEmpty && kept.isEmpty {
                    ContentUnavailableView(
                        "Nothing for review",
                        systemImage: "square.on.square",
                        description: Text(emptyText)
                    )
                }
            }
            // Pinned below the list, so it stays put while scrolling.
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    NavigationLink(value: Route.review(kind, start: nil)) {
                        Text("Review Many").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.action)
                    // With nothing For Review, it runs on the groups from before the cutoff.
                    .disabled(review.isEmpty && older.isEmpty)
                    if kind == .duplicates {
                        // Keeps one copy of each set (or its favorites); nothing is deleted
                        // until checkout.
                        Button {
                            confirmRemove = true
                        } label: {
                            // Wraps rather than shrinking out of sight: "Remove 1,123 Duplicates".
                            Text("Remove \(Format.plural(model.removableNow, "Duplicate"))")
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.action(.destructive))
                        .disabled(model.removableNow == 0)
                    }
                }
                // Both buttons as tall as the taller, when one wraps.
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .background(.bar)
            }
            .confirmationDialog(
                "Remove \(Format.plural(model.removableNow, "duplicate"))?",
                isPresented: $confirmRemove,
                titleVisibility: .visible
            ) {
                Button("Remove Duplicates", role: .destructive) { model.removeAllDuplicates() }
            } message: {
                Text((model.duplicatesToRemove == 0 ? "These are from before the cutoff. " : "")
                     + "One copy of each photo is kept: a favorite if there is one, otherwise the newest. The other copies go on the Review & Delete list. Nothing is deleted yet.")
            }
            .navigationTitle(kind.listTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ScanRing()
                    // The same button as in the review; here it scrolls to the month.
                    if months.count > 1 {
                        Menu {
                            ForEach(Array(months.enumerated()), id: \.offset) { _, month in
                                Button("\(month.start.formatted(.dateTime.month(.wide).year())) · \(month.groups.count)") {
                                    if let first = month.groups.first { proxy.scrollTo(first.id, anchor: .top) }
                                }
                            }
                        } label: {
                            Image(systemName: "calendar")
                        }
                        .accessibilityLabel("Jump to Month")
                    }
                }
                CartToolbarItem()
            }
        }
    }

    private var emptyText: String {
        if model.isScanning {
            return kind == .duplicates ? "Duplicates will appear as the scan finds them." : "Groups will appear as the scan finds them."
        }
        return kind == .duplicates ? "No duplicates found." : "No similar photos found."
    }

    /// Groups split by month, keeping their order (newest first).
    private func byMonth(_ groups: [PhotoGroup]) -> [(start: Date, groups: [PhotoGroup])] {
        let calendar = Calendar.current
        var result: [(start: Date, groups: [PhotoGroup])] = []
        for group in groups {
            let month = calendar.dateInterval(of: .month, for: group.date)?.start ?? group.date
            if result.last?.start == month {
                result[result.count - 1].groups.append(group)
            } else {
                result.append((start: month, groups: [group]))
            }
        }
        return result
    }

    private func row(_ group: PhotoGroup) -> some View {
        let shown = Array(group.memberIDs.prefix(3))
        let extra = group.memberIDs.count - shown.count
        let keep = model.defaultKeepers(group)
        let bytes = group.memberIDs
            .filter { !keep.contains($0) }
            .reduce(Int64(0)) { $0 + model.size($1) }
        return NavigationLink(value: Route.review(kind, start: group.id)) {
            rowContent(group, shown: shown, extra: extra, bytes: bytes)
        }
        .task(id: group.id) {
            if let first = model.asset(group.memberIDs[0]) { await CaptureTime.shared.load([first]) }
        }
    }

    private func rowContent(_ group: PhotoGroup, shown: [String], extra: Int, bytes: Int64) -> some View {
        Group {
            HStack(spacing: 12) {
                HStack(spacing: 2) {
                    ForEach(shown, id: \.self) { id in
                        AssetThumbnail(asset: model.asset(id), size: 48)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if extra > 0 {
                        Text("+\(extra)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 4)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(3)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.date.formatted(
                        date: .abbreviated, time: .shortened, in: CaptureTime.shared.zone(for: model.asset(group.memberIDs[0]))
                    ))
                        .font(.subheadline)
                    Text(group.status == .kept
                         ? Format.plural(group.memberIDs.count, "photo")
                         : "\(Format.plural(group.memberIDs.count, "photo")) · ~\(Format.bytes(bytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}

/// Where the Similar Photos list is scrolled to, and whether its scrubber is showing.
@MainActor
@Observable
final class ScrubState {
    /// How far down the list is, 0...1; nil when everything fits on screen.
    var fraction: Double?
    var visible = false
    var dragging = false
    /// A drag on the scrubber has changed month: the list's own scrolling is off until
    /// the drag ends.
    var jumping = false
    @ObservationIgnored private var hide: Task<Void, Never>?

    func scrollPhaseChanged(moving: Bool) {
        if moving {
            hide?.cancel()
            visible = true
        } else {
            hideSoon()
        }
    }

    func cancelHide() { hide?.cancel() }

    /// Stays a moment after the list stops, so there's time to grab it.
    func hideSoon() {
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, !self.dragging else { return }
            self.visible = false
        }
    }
}

/// A handle on the list's right edge that appears while scrolling and shows how far down
/// the list is. Grab it and a bubble names the month; drag to jump from month to month.
private struct MonthScrubber: View {
    struct Month: Equatable {
        let start: Date
        /// The month's first group: where the list scrolls to.
        let firstID: String
        let count: Int
    }

    let months: [Month]
    let state: ScrubState
    let jump: (String) -> Void

    @State private var dragFraction: Double = 0
    /// Where the handle was when it was grabbed.
    @State private var grabFraction: Double = 0
    /// The month under the handle while dragging.
    @State private var month: Date?
    private let handleHeight: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.height - handleHeight)
            let fraction = state.dragging ? dragFraction : (state.fraction ?? 0)
            HStack(spacing: 8) {
                if state.dragging, let month {
                    Text(month.formatted(.dateTime.month(.wide).year()))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .allowsHitTesting(false)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: handleHeight)
                    .background(.regularMaterial, in: Capsule())
                    // Room for a thumb to its left; the right is the screen edge.
                    .padding(.leading, 16)
                    .contentShape(Rectangle())
                    .gesture(drag(travel: travel))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 4)
            .offset(y: fraction * travel)
            .opacity(state.visible && state.fraction != nil ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: state.visible)
            .allowsHitTesting(state.visible && state.fraction != nil)
        }
        .coordinateSpace(.named("monthScrubber"))
        .padding(.vertical, 8)
        .sensoryFeedback(.selection, trigger: month)
        // VoiceOver has the calendar button for this.
        .accessibilityHidden(true)
    }

    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("monthScrubber"))
            .onChanged { value in
                if !state.dragging {
                    // Grabbing changes nothing by itself: a list still coasting keeps going,
                    // and the bubble names the month the handle is already at.
                    state.cancelHide()
                    grabFraction = state.fraction ?? 0
                    dragFraction = grabFraction
                    month = month(at: grabFraction)?.start
                    state.dragging = true
                    return
                }
                dragFraction = min(1, max(0, grabFraction + value.translation.height / travel))
                // One jump per month, not per point of movement: the list can keep up.
                if let target = month(at: dragFraction), target.start != month {
                    month = target.start
                    jump(target.firstID)
                }
            }
            .onEnded { _ in
                state.dragging = false
                state.jumping = false
                month = nil
                state.hideSoon()
            }
    }

    /// The month that far down the list, going by how many groups each month has.
    private func month(at fraction: Double) -> Month? {
        let total = months.reduce(0) { $0 + $1.count }
        let target = fraction * Double(total)
        var passed = 0
        for month in months {
            passed += month.count
            if Double(passed) > target { return month }
        }
        return months.last
    }
}

/// Thumb-slide along the bottom: drag across it and the big photo follows.
struct ThumbStrip: View {
    let ids: [String]
    let dates: [Date]
    @Binding var selection: String?
    let keepers: Set<String>
    let favorites: Set<String>
    let suggested: String
    /// What VoiceOver reads for a photo.
    var describe: (String) -> String = { _ in "Photo" }

    @Environment(AppModel.self) private var model
    // Sized for the default text size and grown with it, up to the cap on the strip.
    @ScaledMetric(relativeTo: .caption2) private var itemWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .caption2) private var thumbHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 9
    /// The strip's own scroll position, synced with `selection` both ways.
    @State private var centeredID: String?
    @State private var userScrolling = false

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                            VStack(spacing: 6) {
                                Text(offsetLabel(index))
                                    .font(.system(size: labelSize, weight: id == selection ? .bold : .regular))
                                    .accessibilityHidden(true)
                                    .monospacedDigit()
                                    .foregroundStyle(id == selection ? .primary : .secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .frame(width: itemWidth)
                                thumb(id)
                            }
                            .id(id)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(height: geo.size.height)
                }
                .contentMargins(.horizontal, max(0, (geo.size.width - itemWidth) / 2), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $centeredID, anchor: .center)
                .onAppear {
                    guard let selection else { return }
                    DispatchQueue.main.async { proxy.scrollTo(selection, anchor: .center) }
                }
                .onChange(of: selection, initial: true) {
                    if centeredID != selection { withAnimation(.snappy) { centeredID = selection } }
                }
                // Only user scrolls feed back, not the animation from syncing to `selection`.
                .onScrollPhaseChange { _, phase in
                    userScrolling = phase == .interacting || phase == .decelerating
                }
                .onChange(of: centeredID) {
                    if userScrolling, let centeredID, centeredID != selection { selection = centeredID }
                }
            }
        }
        .frame(height: thumbHeight + labelSize + 21)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Time from the selected photo to this one: "−0.42", "0", "+1.3".
    private func offsetLabel(_ index: Int) -> String {
        guard let selection, let selected = ids.firstIndex(of: selection) else { return "" }
        if index == selected { return "0" }
        return TimeOffset.short(dates[index].timeIntervalSince(dates[selected]))
    }

    private func thumb(_ id: String) -> some View {
        let isSelected = id == selection
        let keep = keepers.contains(id)
        // Loaded at the longer side, or landscape photos come out soft.
        return AssetThumbnail(asset: model.asset(id), size: thumbHeight)
            .frame(width: itemWidth, height: thumbHeight)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(keep ? 1 : 0.45)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isSelected ? Color.primary : (keep ? Color.green : Color.clear), lineWidth: 2)
            }
            .overlay(alignment: .topTrailing) {
                if !keep {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white, .red)
                        .padding(2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if favorites.contains(id) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white)
                        .shadow(radius: 1)
                        .padding(3)
                        .accessibilityLabel("Favorite")
                }
            }
            .overlay(alignment: .bottomLeading) {
                if id == suggested {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.yellow)
                        .shadow(radius: 1)
                        .padding(3)
                }
            }
            .scaleEffect(isSelected ? 1.15 : 1)
            .animation(.snappy(duration: 0.15), value: isSelected)
            .onTapGesture {
                withAnimation(.snappy) { selection = id }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(describe(id))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = id }
    }
}

/// A timeline of the group: one dot per photo, placed by when it was taken.
/// Above it: where (city, country), the day, and the selected photo's exact time.
/// The ends show the first and last photo's offset from the selected one;
/// the middle shows the selected photo's time. Drag along it to scrub.
struct GroupTimeline: View {
    let ids: [String]
    let dates: [Date]
    @Binding var selection: String?
    let keepers: Set<String>
    var favorites: Set<String> = []
    var place: String?
    /// The zone to show a photo's time in: where it was taken.
    var timeZone: (String) -> TimeZone = { _ in .current }

    private let inset: CGFloat = 8

    var body: some View {
        let start = dates.first ?? Date()
        let end = dates.last ?? start
        let span = max(end.timeIntervalSince(start), 0.001)
        let selectedIndex = selection.flatMap { ids.firstIndex(of: $0) } ?? 0
        let selectedDate = dates.indices.contains(selectedIndex) ? dates[selectedIndex] : start
        let selectedIsFavorite = ids.indices.contains(selectedIndex) && favorites.contains(ids[selectedIndex])
        let zone = ids.indices.contains(selectedIndex) ? timeZone(ids[selectedIndex]) : .current

        // Least to most specific, top to bottom: place, date, time, timeline.
        VStack(spacing: 2) {
            // Space is always reserved, so the layout doesn't jump when the name arrives.
            Label(place ?? " ", systemImage: "mappin.and.ellipse")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .opacity(place == nil ? 0 : 1)
                .animation(.easeOut(duration: 0.2), value: place)

            Text(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide).year(), in: zone))
                .font(.caption.weight(.semibold))

            HStack {
                Text(TimeOffset.long(start.timeIntervalSince(selectedDate)))
                Spacer()
                Text(selectedDate.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(2)), in: zone))
                    .foregroundStyle(.primary)
                Spacer()
                Text(TimeOffset.long(end.timeIntervalSince(selectedDate)))
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            GeometryReader { geo in
                let width = max(1, geo.size.width - inset * 2)
                let midY = geo.size.height / 2
                ZStack {
                    Capsule()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: width, height: 2)
                        .position(x: geo.size.width / 2, y: midY)
                    ForEach(ids.indices, id: \.self) { i in
                        let isSelected = i == selectedIndex
                        let x = inset + CGFloat(dates[i].timeIntervalSince(start) / span) * width
                        let color = keepers.contains(ids[i]) ? Color.green : Color.red.opacity(0.7)
                        Group {
                            if favorites.contains(ids[i]) {
                                // Favorites are hearts instead of dots, still colored keep/delete.
                                Image(systemName: "heart.fill")
                                    .font(.system(size: isSelected ? 14 : 10))
                                    .foregroundStyle(color)
                                    .shadow(color: isSelected ? .primary : .clear, radius: 0.5)
                            } else {
                                Circle()
                                    .fill(color)
                                    .frame(width: isSelected ? 12 : 7, height: isSelected ? 12 : 7)
                                    .overlay {
                                        if isSelected { Circle().stroke(Color.primary, lineWidth: 2) }
                                    }
                            }
                        }
                        .position(x: x, y: midY)
                        .zIndex(isSelected || favorites.contains(ids[i]) ? 1 : 0)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                // Easier to land a finger on than the 18pt line it draws.
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = Double(min(max((value.location.x - inset) / width, 0), 1))
                            let t = fraction * span
                            let nearest = ids.indices.min {
                                abs(dates[$0].timeIntervalSince(start) - t) < abs(dates[$1].timeIntervalSince(start) - t)
                            } ?? 0
                            if selection != ids[nearest] { selection = ids[nearest] }
                        }
                )
                .padding(.vertical, -8)
            }
            .frame(height: 18)

        }
        .padding(.horizontal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline\(place.map { ", \($0)" } ?? "")")
        .accessibilityValue("Photo \(selectedIndex + 1) of \(ids.count)\(selectedIsFavorite ? ", favorite" : "")")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : -1
            let target = selectedIndex + step
            if ids.indices.contains(target) { selection = ids[target] }
        }
    }
}

enum TimeOffset {
    /// Compact, for labels above thumbnails: "−0.42", "+1.3", "+12", "+1m".
    static func short(_ seconds: TimeInterval) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let a = abs(seconds)
        if a < 0.005 { return "0" }
        if a < 1 { return sign + String(format: "%.2f", a) }
        if a < 10 { return sign + String(format: "%.1f", a) }
        if a < 60 { return sign + String(format: "%.0f", a) }
        return sign + "\(Int(a) / 60)m"
    }

    /// With units, for the timeline ends: "−0.84s", "+12s", "+1m 05s".
    static func long(_ seconds: TimeInterval) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let a = abs(seconds)
        if a < 0.005 { return "0s" }
        if a < 10 { return sign + String(format: "%.2fs", a) }
        if a < 60 { return sign + String(format: "%.0fs", a) }
        return sign + String(format: "%dm %02ds", Int(a) / 60, Int(a) % 60)
    }
}
